import AVFoundation
import SwiftUI
import UIKit

struct ZoomStop: Identifiable, Equatable {
    let factor: CGFloat
    let label: String
    var id: CGFloat { factor }
}

final class CameraModel: NSObject, ObservableObject {
    let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "com.meidabai.watermarkcamera.session")
    private var device: AVCaptureDevice?
    private var input: AVCaptureDeviceInput?
    private var photoContinuation: CheckedContinuation<UIImage, Error>?
    private var baseZoomFactor: CGFloat = 1

    @Published var authorization: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @Published var position: AVCaptureDevice.Position = .back
    @Published var zoomStops: [ZoomStop] = [ZoomStop(factor: 1, label: "1×")]
    @Published var currentZoomFactor: CGFloat = 1
    @Published var errorMessage: String?
    @Published var isRunning = false

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            authorization = .authorized
            queue.async { self.configureAndRun(position: self.position) }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    self.authorization = granted ? .authorized : .denied
                    if granted {
                        self.queue.async { self.configureAndRun(position: self.position) }
                    }
                }
            }
        default:
            authorization = AVCaptureDevice.authorizationStatus(for: .video)
        }
    }

    func stop() {
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async { self.isRunning = false }
        }
    }

    func flipCamera() {
        let next: AVCaptureDevice.Position = position == .back ? .front : .back
        position = next
        queue.async { self.configureAndRun(position: next) }
    }

    func setZoom(factor: CGFloat) {
        queue.async {
            guard let device = self.device else { return }
            let clamped = min(max(factor, device.minAvailableVideoZoomFactor),
                              min(device.maxAvailableVideoZoomFactor, self.baseZoomFactor * 10))
            do {
                try device.lockForConfiguration()
                device.videoZoomFactor = clamped
                device.unlockForConfiguration()
                DispatchQueue.main.async { self.currentZoomFactor = clamped }
            } catch {
                DispatchQueue.main.async { self.errorMessage = "变焦失败：\(error.localizedDescription)" }
            }
        }
    }

    func pinchZoom(scale: CGFloat, startingAt startFactor: CGFloat) {
        setZoom(factor: startFactor * scale)
    }

    func focus(at point: CGPoint) {
        queue.async {
            guard let device = self.device else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = point
                    device.focusMode = .autoFocus
                }
                if device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = point
                    device.exposureMode = .autoExpose
                }
                device.unlockForConfiguration()
            } catch { /* focus is best-effort */ }
        }
    }

    func capture(flash: FlashModeSetting, orientationMode: OrientationMode) async throws -> UIImage {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard self.photoContinuation == nil else {
                    continuation.resume(throwing: CameraError.busy)
                    return
                }
                guard self.session.isRunning,
                      let connection = self.photoOutput.connection(with: .video),
                      connection.isActive else {
                    continuation.resume(throwing: CameraError.notReady)
                    return
                }
                connection.videoOrientation = self.photoOrientation(mode: orientationMode)
                if connection.isVideoMirroringSupported {
                    connection.isVideoMirrored = self.position == .front
                }
                let settings = AVCapturePhotoSettings()
                if self.device?.hasFlash == true {
                    switch flash {
                    case .off: settings.flashMode = .off
                    case .auto: settings.flashMode = .auto
                    case .on: settings.flashMode = .on
                    }
                }
                self.photoContinuation = continuation
                self.photoOutput.capturePhoto(with: settings, delegate: self)
            }
        }
    }

    private func photoOrientation(mode: OrientationMode) -> AVCaptureVideoOrientation {
        switch mode {
        case .portrait:
            return .portrait
        case .landscape:
            return UIDevice.current.orientation == .landscapeRight ? .landscapeLeft : .landscapeRight
        case .auto:
            switch UIDevice.current.orientation {
            case .landscapeLeft: return .landscapeRight
            case .landscapeRight: return .landscapeLeft
            case .portraitUpsideDown: return .portraitUpsideDown
            default: return .portrait
            }
        }
    }

    // MARK: - Session configuration (session queue only)

    private func configureAndRun(position: AVCaptureDevice.Position) {
        guard let camera = Self.bestCamera(position: position) else {
            DispatchQueue.main.async { self.errorMessage = "找不到\(position == .back ? "后置" : "前置")摄像头" }
            return
        }
        session.beginConfiguration()
        session.sessionPreset = .photo
        if let input { session.removeInput(input) }
        do {
            let newInput = try AVCaptureDeviceInput(device: camera)
            guard session.canAddInput(newInput) else { throw CameraError.notReady }
            session.addInput(newInput)
            input = newInput
            device = camera
        } catch {
            session.commitConfiguration()
            DispatchQueue.main.async { self.errorMessage = "打开摄像头失败：\(error.localizedDescription)" }
            return
        }
        if !session.outputs.contains(photoOutput), session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
        }
        session.commitConfiguration()

        let stops = Self.zoomStops(for: camera, position: position)
        // The 1× (main) lens sits at this factor on a virtual multi-camera.
        let mainFactor = stops.first(where: { $0.label == "1×" })?.factor ?? 1
        baseZoomFactor = mainFactor
        // Wide angle is a hard requirement: default to the widest stop on the back camera.
        let initial = position == .back ? (stops.first?.factor ?? mainFactor) : mainFactor
        DispatchQueue.main.async {
            self.zoomStops = stops
            self.errorMessage = nil
        }
        setZoom(factor: initial)
        if !session.isRunning { session.startRunning() }
        DispatchQueue.main.async { self.isRunning = self.session.isRunning }
    }

    private static func bestCamera(position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        let types: [AVCaptureDevice.DeviceType] = position == .back
            ? [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera,
               .builtInUltraWideCamera, .builtInWideAngleCamera]
            : [.builtInTrueDepthCamera, .builtInWideAngleCamera]
        return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: position)
            .devices.first
    }

    private static func zoomStops(for device: AVCaptureDevice, position: AVCaptureDevice.Position) -> [ZoomStop] {
        guard position == .back else { return [ZoomStop(factor: 1, label: "1×")] }
        let hasUltraWide = device.constituentDevices.contains { $0.deviceType == .builtInUltraWideCamera }
            || device.deviceType == .builtInUltraWideCamera
        let switchOvers = device.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat(truncating: $0) }

        if hasUltraWide, let firstSwitch = switchOvers.first, firstSwitch > 1 {
            // videoZoomFactor 1 = ultra wide (0.5×); first switch-over = main lens (1×).
            var stops = [ZoomStop(factor: device.minAvailableVideoZoomFactor, label: "0.5×"),
                         ZoomStop(factor: firstSwitch, label: "1×")]
            for factor in switchOvers.dropFirst() {
                let labelValue = factor / firstSwitch
                stops.append(ZoomStop(factor: factor, label: Self.label(for: labelValue)))
            }
            // A 2× crop stop when there is no telephoto lens.
            if switchOvers.count == 1 {
                stops.append(ZoomStop(factor: firstSwitch * 2, label: "2×"))
            }
            return stops
        }
        if device.deviceType == .builtInUltraWideCamera {
            return [ZoomStop(factor: 1, label: "0.5×")]
        }
        // Single main lens (older iPhone): no true ultra wide, do not fake one.
        return [ZoomStop(factor: 1, label: "1×"), ZoomStop(factor: 2, label: "2×")]
    }

    /// 镜头诊断（设置页照安卓有这一段，内容换成 iPhone 的镜头信息）
    static func lensDiagnostics() -> String {
        var lines: [String] = []
        let types: [AVCaptureDevice.DeviceType] = [.builtInTripleCamera, .builtInDualWideCamera,
            .builtInDualCamera, .builtInUltraWideCamera, .builtInTelephotoCamera,
            .builtInWideAngleCamera, .builtInTrueDepthCamera]
        for position in [AVCaptureDevice.Position.back, .front] {
            let devices = AVCaptureDevice.DiscoverySession(
                deviceTypes: types, mediaType: .video, position: position).devices
            for d in devices {
                let facing = position == .back ? "后置" : "前置"
                var line = "相机 \(d.uniqueID)  \(facing)  \(d.localizedName)"
                line += "  变焦 \(String(format: "%.2f", d.minAvailableVideoZoomFactor))~\(String(format: "%.2f", d.maxAvailableVideoZoomFactor))"
                lines.append(line)
                let constituents = d.constituentDevices
                lines.append("  物理镜头数: \(constituents.count)")
                for c in constituents {
                    lines.append("    物理 \(c.uniqueID)  \(c.localizedName)")
                }
                let switchOvers = d.virtualDeviceSwitchOverVideoZoomFactors
                    .map { String(format: "%.2f", CGFloat(truncating: $0)) }
                if !switchOvers.isEmpty {
                    lines.append("  镜头切换点: \(switchOvers.joined(separator: "/"))")
                }
            }
        }
        if lines.isEmpty { return "枚举失败：找不到摄像头" }
        let hasUltra = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInUltraWideCamera], mediaType: .video, position: .back)
            .devices.first != nil
            || AVCaptureDevice.DiscoverySession(
                deviceTypes: [.builtInTripleCamera, .builtInDualWideCamera],
                mediaType: .video, position: .back).devices.contains {
                    $0.constituentDevices.contains { $0.deviceType == .builtInUltraWideCamera }
                }
        lines.append("结论: " + (hasUltra ? "有超广角，0.5× 可切" : "这台 iPhone 没有超广角，只有 1×/2×"))
        return lines.joined(separator: "\n")
    }

    private static func label(for value: CGFloat) -> String {
        value == value.rounded() ? "\(Int(value))×" : String(format: "%.1f×", value)
    }
}

enum CameraError: LocalizedError {
    case busy, notReady
    var errorDescription: String? {
        switch self {
        case .busy: return "正在拍照，请稍等"
        case .notReady: return "摄像头还没准备好"
        }
    }
}

extension CameraModel: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let continuation = photoContinuation
        photoContinuation = nil
        if let error {
            continuation?.resume(throwing: error)
            return
        }
        guard let data = photo.fileDataRepresentation(), let image = UIImage(data: data) else {
            continuation?.resume(throwing: CameraError.notReady)
            return
        }
        continuation?.resume(returning: image.normalizedOrientation())
    }
}

// MARK: - Preview

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    var onTapFocus: (CGPoint) -> Void

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        view.onTap = { [weak view] location in
            guard let view else { return }
            let point = view.previewLayer.captureDevicePointConverted(fromLayerPoint: location)
            onTapFocus(point)
        }
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        if uiView.previewLayer.session !== session {
            uiView.previewLayer.session = session
        }
        uiView.previewLayer.connection?.videoOrientation = .portrait
    }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        var onTap: ((CGPoint) -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .black
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTap(_:))))
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
            onTap?(gesture.location(in: self))
        }
    }
}
