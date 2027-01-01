import AVFoundation
import PhotosUI
import SwiftUI
import UIKit

/// 主界面照安卓 MainActivity：白底、取景框占大头、顶部镜头药丸居中+设置右上、
/// 底部左缩略图/中大快门/右「翻转」文字钮。界面锁竖屏，横拿只转预览和水印。
struct ContentView: View {
    @StateObject private var settings = AppSettings()
    @StateObject private var camera = CameraModel()
    @StateObject private var locationWeather = LocationWeather()
    @StateObject private var history = HistoryStore()

    @State private var showingSettings = false
    @State private var showingHistory = false
    @State private var showingLatest = false
    @State private var isCapturing = false
    @State private var toast: String?
    @State private var pinchStartFactor: CGFloat?
    @State private var now = Date()
    /// 设备方向（界面不转，只判怎么拿，照安卓方向传感器）
    @State private var deviceRotation = 0
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var bg: Color { Color(red: 247/255, green: 247/255, blue: 245/255) }
    private var ink: Color { Color(red: 17/255, green: 17/255, blue: 17/255) }

    var body: some View {
        ZStack {
            bg.ignoresSafeArea()
            VStack(spacing: 0) {
                previewArea
                bottomBar
            }
            if let toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 15))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.78))
                        .clipShape(Capsule())
                        .padding(.bottom, 120)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .onAppear {
            camera.start()
            locationWeather.start()
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
            updateDeviceRotation()
        }
        .onDisappear {
            camera.stop()
            locationWeather.stop()
        }
        .onReceive(timer) { now = $0 }
        .onReceive(NotificationCenter.default.publisher(
            for: UIDevice.orientationDidChangeNotification)) { _ in
            updateDeviceRotation()
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView(settings: settings) { imported, message in
                Task { await saveFinished(imported, toast: message, title: settings.location.isEmpty ? "水印照片" : settings.location) }
            }
        }
        .sheet(isPresented: $showingHistory) {
            HistoryView(history: history)
        }
        .sheet(isPresented: $showingLatest) {
            if let latest = history.items.first, let image = latest.image {
                NavigationStack {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .background(Color.black)
                        .navigationTitle("最近一张")
                        .navigationBarTitleDisplayMode(.inline)
                }
            }
        }
    }

    private func showToast(_ text: String) {
        withAnimation { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            withAnimation { if toast == text { toast = nil } }
        }
    }

    // MARK: - 方向（照安卓 effectiveDisplayRotation）

    private func updateDeviceRotation() {
        switch UIDevice.current.orientation {
        case .portrait: deviceRotation = 0
        case .landscapeLeft: deviceRotation = 270
        case .landscapeRight: deviceRotation = 90
        case .portraitUpsideDown: deviceRotation = 180
        default: break
        }
    }

    private var effectiveRotation: Int {
        switch settings.orientationMode {
        case .portrait: return 0
        case .landscape:
            return (deviceRotation == 90 || deviceRotation == 270) ? deviceRotation : 90
        case .auto: return deviceRotation
        }
    }

    private var photoLandscape: Bool { effectiveRotation == 90 || effectiveRotation == 270 }

    // MARK: - 底部控制条（照安卓：缩略图80 / 快门92 / 翻转80×52）

    private var bottomBar: some View {
        HStack(spacing: 0) {
            Button {
                if history.items.isEmpty { showingHistory = true } else { showingLatest = true }
            } label: {
                ZStack {
                    if let latest = history.items.first, let image = latest.image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 60, height: 60)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    } else {
                        RoundedRectangle(cornerRadius: 14)
                            .fill(Color(red: 238/255, green: 238/255, blue: 238/255))
                            .overlay(RoundedRectangle(cornerRadius: 14)
                                .stroke(Color(red: 210/255, green: 210/255, blue: 210/255), lineWidth: 1))
                            .frame(width: 60, height: 60)
                        Text("相册")
                            .font(.system(size: 14))
                            .foregroundStyle(Color.gray)
                    }
                }
                .frame(width: 80, height: 64)
            }
            .simultaneousGesture(LongPressGesture().onEnded { _ in showingHistory = true })
            .accessibilityLabel("最近一张照片，点看大图，长按进相册")

            Spacer()
            Button {
                Task { await capture() }
            } label: {
                ZStack {
                    Circle().stroke(ink, lineWidth: 5).frame(width: 92, height: 92)
                    Circle()
                        .fill(isCapturing ? Color.gray : Color.white)
                        .overlay(Circle().stroke(Color(red: 220/255, green: 220/255, blue: 220/255), lineWidth: 1))
                        .frame(width: 74, height: 74)
                }
            }
            .disabled(isCapturing || camera.authorization != .authorized)
            Spacer()
            Button("翻转") { camera.flipCamera() }
                .font(.system(size: 16))
                .foregroundStyle(ink)
                .frame(width: 80, height: 52)
                .background(Color(red: 238/255, green: 238/255, blue: 238/255))
                .clipShape(Capsule())
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 22)
        .background(bg)
    }

    // MARK: - 取景框

    private var previewArea: some View {
        GeometryReader { geometry in
            let screenAspect = UIScreen.main.bounds.width / UIScreen.main.bounds.height
            let aspect = settings.ratioMode.aspect(screenAspect: screenAspect)
            let width = min(geometry.size.width, geometry.size.height * aspect)
            let height = width / aspect
            ZStack {
                if camera.authorization == .authorized {
                    CameraPreview(session: camera.session) { point in
                        camera.focus(at: point)
                    }
                    .frame(width: photoLandscape ? height : width,
                           height: photoLandscape ? width : height)
                    .rotationEffect(.degrees(Double(effectiveRotation)))
                    .frame(width: width, height: height)
                    .clipped()
                } else {
                    Color.black
                    VStack(spacing: 12) {
                        Text(camera.authorization == .denied ? "需要相机权限才能拍照" : "正在打开相机…")
                            .foregroundStyle(Color.white)
                            .font(.system(size: 17, weight: .semibold))
                        if camera.authorization == .denied {
                            Button("去设置里允许") {
                                if let url = URL(string: UIApplication.openSettingsURLString) {
                                    UIApplication.shared.open(url)
                                }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                }
                watermarkOverlay(frameWidth: width, frameHeight: height)
                topBar
                if let error = camera.errorMessage {
                    Text(error)
                        .font(.system(size: 14))
                        .foregroundStyle(Color.white)
                        .padding(10)
                        .background(Color.black.opacity(0.65))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .padding(12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
            .frame(width: width, height: height)
            .clipped()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .gesture(
                MagnificationGesture()
                    .onChanged { value in
                        if pinchStartFactor == nil { pinchStartFactor = camera.currentZoomFactor }
                        camera.pinchZoom(scale: value, startingAt: pinchStartFactor ?? camera.currentZoomFactor)
                    }
                    .onEnded { _ in pinchStartFactor = nil }
            )
        }
    }

    /// 顶部一行：镜头药丸居中、设置在右上角（照安卓，前置不显示药丸）
    private var topBar: some View {
        ZStack {
            if camera.position == .back {
                HStack(spacing: 0) {
                    ForEach(camera.zoomStops) { stop in
                        Button(stop.label) { camera.setZoom(factor: stop.factor) }
                            .font(.system(size: 15, weight: isSelected(stop) ? .bold : .regular))
                            .foregroundStyle(isSelected(stop) ? Color.white : ink)
                            .padding(.horizontal, 12)
                            .frame(height: 44)
                            .background(isSelected(stop) ? ink : Color(red: 238/255, green: 238/255, blue: 238/255))
                            .clipShape(Capsule())
                    }
                }
                .padding(4)
                .background(Color.white.opacity(235.0 / 255))
                .clipShape(Capsule())
                .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                .padding(.horizontal, 76)
            }
            HStack {
                Spacer()
                Button("设置") { showingSettings = true }
                    .font(.system(size: 15))
                    .foregroundStyle(ink)
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(Color.white.opacity(235.0 / 255))
                    .clipShape(Capsule())
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func isSelected(_ stop: ZoomStop) -> Bool {
        abs(camera.currentZoomFactor - stop.factor) < 0.05
    }

    /// 水印预览与成片共用 WatermarkRenderer；横拿时自己转、自己换角（照安卓）
    @ViewBuilder
    private func watermarkOverlay(frameWidth: CGFloat, frameHeight: CGFloat) -> some View {
        let data = currentData()
        // 横屏照片：水印按横屏画幅算大小
        let photoSize = photoLandscape
            ? CGSize(width: frameHeight, height: frameWidth)
            : CGSize(width: frameWidth, height: frameHeight)
        let block = WatermarkRenderer.blockSize(frameSize: photoSize, data: data, settings: settings)
        let image = WatermarkRenderer.previewImage(frameSize: photoSize, data: data, settings: settings)
        let margin: CGFloat = settings.style == .today ? 6 : 12
        Image(uiImage: image)
            .resizable()
            .frame(width: block.width + 16, height: block.height + 16)
            .rotationEffect(.degrees(Double(effectiveRotation)))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: watermarkAlignment)
            .padding(margin)
            .allowsHitTesting(false)
    }

    private var watermarkAlignment: Alignment {
        let right = settings.position == .bottomRight
        switch effectiveRotation {
        case 90: return right ? .bottomLeading : .topLeading
        case 270: return right ? .topTrailing : .bottomTrailing
        case 180: return right ? .topLeading : .topTrailing
        default: return right ? .bottomTrailing : .bottomLeading
        }
    }

    // MARK: - 拍照保存

    private func currentData() -> WatermarkData {
        var data = WatermarkData()
        data.date = now
        data.weather = settings.weatherManual.isEmpty ? locationWeather.weatherText : settings.weatherManual
        if !locationWeather.placeName.isEmpty {
            data.location = locationWeather.placeName
        } else if !settings.location.isEmpty {
            data.location = settings.location
            data.locationManual = true
        }
        data.company = settings.company
        data.note = settings.note
        return data
    }

    private func capture() async {
        guard !isCapturing else { return }
        isCapturing = true
        defer { isCapturing = false }
        do {
            var image = try await camera.capture(flash: settings.flashMode,
                                                 orientationMode: settings.orientationMode)
            let isLandscape = image.size.width > image.size.height
            let screenAspect = UIScreen.main.bounds.width / UIScreen.main.bounds.height
            let portraitAspect = settings.ratioMode.aspect(screenAspect: screenAspect)
            let aspect = isLandscape ? 1 / portraitAspect : portraitAspect
            image = image.cropped(aspect: aspect)
            var data = currentData()
            data.date = Date()
            let finished = WatermarkRenderer.render(image: image, data: data, settings: settings)
            await saveFinished(finished, toast: "已保存到相册",
                               title: data.location.isEmpty ? "水印照片" : data.location)
        } catch {
            showToast("拍照失败，再试一次")
        }
    }

    private func saveFinished(_ image: UIImage, toast: String, title: String) async {
        let file = history.add(image, title: title)
        do {
            let assetID = try await PhotoSaver.save(image)
            history.setAssetID(assetID, forFile: file)
            showToast(toast)
        } catch {
            showToast("保存失败")
        }
    }
}

// MARK: - 设置（照安卓 SettingsActivity：一页滚动、单选圆钮、底部蓝色保存）

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    var onImportFinished: (UIImage, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var pickerItem: PhotosPickerItem?
    @State private var importing = false
    @State private var toast: String?
    @State private var showingCustomColor = false

    // 本地副本：点「保存」才写入（安卓同理，离开页面也会保存）
    @State private var ratioMode: RatioMode
    @State private var orientationMode: OrientationMode
    @State private var flashMode: FlashModeSetting
    @State private var silentShutter: Bool
    @State private var location: String
    @State private var company: String
    @State private var note: String
    @State private var weatherManual: String
    @State private var style: WatermarkStyle
    @State private var position: WatermarkPosition
    @State private var fontWeight: FontWeightSetting
    @State private var fontScale: Double
    @State private var textColorHex: String

    init(settings: AppSettings, onImportFinished: @escaping (UIImage, String) -> Void) {
        self.settings = settings
        self.onImportFinished = onImportFinished
        _ratioMode = State(initialValue: settings.ratioMode)
        _orientationMode = State(initialValue: settings.orientationMode)
        _flashMode = State(initialValue: settings.flashMode)
        _silentShutter = State(initialValue: settings.silentShutter)
        _location = State(initialValue: settings.location)
        _company = State(initialValue: settings.company)
        _note = State(initialValue: settings.note)
        _weatherManual = State(initialValue: settings.weatherManual)
        _style = State(initialValue: settings.style)
        _position = State(initialValue: settings.position)
        _fontWeight = State(initialValue: settings.fontWeight)
        _fontScale = State(initialValue: settings.fontScale)
        _textColorHex = State(initialValue: settings.textColorHex)
    }

    private var bg: Color { Color(red: 247/255, green: 247/255, blue: 245/255) }
    private var ink: Color { Color(red: 17/255, green: 17/255, blue: 17/255) }
    private var blue: Color { Color(red: 22/255, green: 119/255, blue: 1) }

    private let swatches: [(String, String)] = [
        ("自动", ""), ("白", "#FFFFFF"), ("黑", "#111111"), ("黄", "#FFC107"),
        ("红", "#E53935"), ("蓝", "#1677FF"), ("绿", "#00A854"),
        ("橙", "#FF7A00"), ("紫", "#9C27B0")
    ]

    var body: some View {
        ZStack {
            bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("设置").font(.system(size: 28, weight: .bold)).foregroundStyle(ink)
                    Spacer().frame(height: 8)
                    Text("免费 · 无广告 · 无注册。时间取手机真实时间，不能修改。")
                        .font(.system(size: 15)).foregroundStyle(Color.gray)
                    Spacer().frame(height: 24)

                    sectionTitle("照片比例")
                    radioRow(RatioMode.allCases.map { ($0.title, $0) }, selection: $ratioMode)
                    Spacer().frame(height: 16)

                    sectionTitle("照片方向（界面不转，水印自动换位置）")
                    radioRow(OrientationMode.allCases.map { ($0.title, $0) }, selection: $orientationMode)
                    Spacer().frame(height: 16)

                    sectionTitle("闪光灯")
                    radioRow(FlashModeSetting.allCases.map { ($0.title, $0) }, selection: $flashMode)
                    Spacer().frame(height: 16)

                    sectionTitle("拍照声音")
                    Toggle("无声拍照", isOn: $silentShutter)
                        .font(.system(size: 17))
                        .padding(.vertical, 6)
                    Text("默认有拍照声音（手机系统真实快门声）。想安静就打开无声拍照。苹果版声音由 iPhone 系统决定，这个开关可能不起作用。")
                        .font(.system(size: 14)).foregroundStyle(Color.gray)
                    Spacer().frame(height: 24)

                    sectionTitle("水印文字")
                    Spacer().frame(height: 8)
                    field("默认地点（定位不到时用）", text: $location, hint: "例如：公司门口")
                    field("公司 / 姓名", text: $company, hint: "例如：张三 · XX公司")
                    field("自定义备注", text: $note, hint: "可不填")
                    field("天气（手动填写，留空自动获取）", text: $weatherManual, hint: "例如：晴 25°C")

                    sectionTitle("水印样式")
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(WatermarkStyle.settingsOrder) { item in
                            radioButton(item.title, selected: style == item) { style = item }
                        }
                    }
                    Spacer().frame(height: 16)

                    sectionTitle("水印位置")
                    radioRow(WatermarkPosition.allCases.map { ($0.title, $0) }, selection: $position)
                    Spacer().frame(height: 16)

                    sectionTitle("水印字体粗细")
                    radioRow(FontWeightSetting.allCases.map { ($0.title, $0) }, selection: $fontWeight)
                    Spacer().frame(height: 16)

                    sectionTitle("水印颜色：\(colorName)\(textColorHex.isEmpty ? "（跟样式）" : "")")
                    Spacer().frame(height: 8)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(swatches, id: \.0) { name, hex in
                                swatchButton(name: name, hex: hex)
                            }
                            if !swatches.contains(where: { $0.1 == textColorHex }) {
                                swatchButton(name: "当前", hex: textColorHex)
                            }
                        }
                        .padding(3)
                    }
                    Spacer().frame(height: 8)
                    Button("自定义颜色…") { showingCustomColor = true }
                        .font(.system(size: 16)).foregroundStyle(ink)
                        .padding(.horizontal, 14)
                        .frame(height: 48)
                        .background(Color.white)
                        .clipShape(Capsule())
                    Spacer().frame(height: 16)

                    sectionTitle("水印大小：\(Int((fontScale * 100).rounded()))%")
                    Slider(value: $fontScale, in: 0.5...1.6, step: 0.01)
                    Spacer().frame(height: 28)

                    sectionTitle("导入照片加水印")
                    Spacer().frame(height: 6)
                    Text("广角若被系统限制，可先用系统相机广角拍，再导入这里加水印。")
                        .font(.system(size: 14)).foregroundStyle(Color.gray)
                    Spacer().frame(height: 8)
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Text(importing ? "正在加水印…" : "选一张照片加水印")
                            .font(.system(size: 16)).foregroundStyle(ink)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(Color.white)
                            .clipShape(Capsule())
                    }
                    .disabled(importing)
                    Spacer().frame(height: 28)

                    sectionTitle("镜头诊断")
                    Spacer().frame(height: 6)
                    Text("广角用不了时，把下面这段截图发我。")
                        .font(.system(size: 14)).foregroundStyle(Color.gray)
                    Spacer().frame(height: 8)
                    Text(CameraModel.lensDiagnostics())
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(Color(red: 51/255, green: 51/255, blue: 51/255))
                        .textSelection(.enabled)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    Spacer().frame(height: 24)

                    Button("保存") {
                        save()
                        showToast("已保存")
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { dismiss() }
                    }
                    .font(.system(size: 19)).foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .background(blue)
                    .clipShape(Capsule())
                }
                .padding(.horizontal, 24)
                .padding(.top, 28)
                .padding(.bottom, 40)
            }
            if let toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 15)).foregroundStyle(Color.white)
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .background(Color.black.opacity(0.78))
                        .clipShape(Capsule())
                        .padding(.bottom, 60)
                }
                .allowsHitTesting(false)
            }
        }
        .onDisappear { save() }
        .sheet(isPresented: $showingCustomColor) {
            CustomColorView(initialHex: textColorHex.isEmpty ? "#1677FF" : textColorHex) { hex in
                textColorHex = hex
            }
        }
        .onChange(of: pickerItem) { item in
            guard let item else { return }
            importing = true
            save()
            Task {
                defer { importing = false; pickerItem = nil }
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let image = UIImage(data: data) else {
                    showToast("导入失败，换一张试试")
                    return
                }
                var watermark = WatermarkData()
                watermark.location = settings.location
                watermark.locationManual = !settings.location.isEmpty
                watermark.weather = settings.weatherManual
                watermark.company = settings.company
                watermark.note = settings.note
                let finished = WatermarkRenderer.render(image: image, data: watermark, settings: settings)
                onImportFinished(finished, "已加水印，存到相册「今日水印相机」")
                dismiss()
            }
        }
    }

    private var colorName: String {
        swatches.first(where: { $0.1 == textColorHex })?.0 ?? "自定义"
    }

    private func showToast(_ text: String) {
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if toast == text { toast = nil }
        }
    }

    private func save() {
        settings.ratioMode = ratioMode
        settings.orientationMode = orientationMode
        settings.flashMode = flashMode
        settings.silentShutter = silentShutter
        settings.location = location.trimmingCharacters(in: .whitespaces)
        settings.company = company.trimmingCharacters(in: .whitespaces)
        settings.note = note.trimmingCharacters(in: .whitespaces)
        settings.weatherManual = weatherManual.trimmingCharacters(in: .whitespaces)
        settings.style = style
        settings.position = position
        settings.fontWeight = fontWeight
        settings.fontScale = fontScale
        settings.textColorHex = textColorHex
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.system(size: 18, weight: .bold)).foregroundStyle(ink)
    }

    private func field(_ label: String, text: Binding<String>, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionTitle(label)
            Spacer().frame(height: 6)
            TextField(hint, text: text)
                .font(.system(size: 18))
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 14))
            Spacer().frame(height: 20)
        }
    }

    private func radioButton(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ZStack {
                    Circle().stroke(selected ? blue : Color.gray, lineWidth: 2)
                        .frame(width: 20, height: 20)
                    if selected {
                        Circle().fill(blue).frame(width: 10, height: 10)
                    }
                }
                Text(title).font(.system(size: 17)).foregroundStyle(ink)
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }

    private func radioRow<T: Equatable>(_ options: [(String, T)], selection: Binding<T>) -> some View {
        HStack(spacing: 18) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                radioButton(option.0, selected: selection.wrappedValue == option.1) {
                    selection.wrappedValue = option.1
                }
            }
            Spacer()
        }
    }

    private func swatchButton(name: String, hex: String) -> some View {
        let selected = textColorHex == hex
        let bgColor: Color = hex.isEmpty
            ? Color(red: 238/255, green: 238/255, blue: 238/255)
            : Color(uiColor: UIColor(hex: hex) ?? .white)
        let dark = !hex.isEmpty && WatermarkRenderer.luminance(UIColor(hex: hex) ?? .white) < 0.55
        return Button(name) { textColorHex = hex }
            .font(.system(size: 14))
            .foregroundStyle(dark ? Color.white : ink)
            .padding(.horizontal, 10)
            .frame(height: 44)
            .background(bgColor)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(
                selected ? blue : Color(red: 200/255, green: 200/255, blue: 200/255),
                lineWidth: selected ? 3 : 1))
    }
}

/// 自定义取色：红/绿/蓝三条滑杆 + 实时预览（照安卓）
struct CustomColorView: View {
    var onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var red: Double
    @State private var green: Double
    @State private var blueValue: Double

    init(initialHex: String, onPick: @escaping (String) -> Void) {
        self.onPick = onPick
        let color = UIColor(hex: initialHex) ?? UIColor(red: 22/255, green: 119/255, blue: 1, alpha: 1)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        _red = State(initialValue: Double(r * 255))
        _green = State(initialValue: Double(g * 255))
        _blueValue = State(initialValue: Double(b * 255))
    }

    private var picked: Color {
        Color(red: red / 255, green: green / 255, blue: blueValue / 255)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("自定义水印颜色").font(.system(size: 20, weight: .bold))
            Spacer().frame(height: 16)
            Text("10:39 | 2026-12-30\n星期三  小雨 9°C · 地点示例")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(picked)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(red: 120/255, green: 120/255, blue: 120/255))
                .clipShape(RoundedRectangle(cornerRadius: 14))
            Spacer().frame(height: 14)
            sliderRow("红", value: $red)
            sliderRow("绿", value: $green)
            sliderRow("蓝", value: $blueValue)
            Spacer().frame(height: 20)
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .font(.system(size: 17))
                Spacer().frame(width: 32)
                Button("用这个颜色") {
                    onPick(String(format: "#%02X%02X%02X", Int(red), Int(green), Int(blueValue)))
                    dismiss()
                }
                .font(.system(size: 17, weight: .semibold))
            }
        }
        .padding(24)
        .presentationDetents([.medium])
    }

    private func sliderRow(_ name: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.system(size: 16, weight: .bold))
            Slider(value: value, in: 0...255, step: 1)
        }
    }
}

// MARK: - 历史照片（照安卓 HistoryActivity：卡片列表 + 查看/分享/删除）

struct HistoryView: View {
    @ObservedObject var history: HistoryStore
    @Environment(\.dismiss) private var dismiss
    @State private var viewing: HistoryItem?
    @State private var deleting: HistoryItem?
    @State private var toast: String?

    private var bg: Color { Color(red: 247/255, green: 247/255, blue: 245/255) }
    private var ink: Color { Color(red: 17/255, green: 17/255, blue: 17/255) }

    var body: some View {
        ZStack {
            bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("历史照片").font(.system(size: 28, weight: .bold)).foregroundStyle(ink)
                    Text("照片同时保存在系统相册「今日水印相机」相册里。")
                        .font(.system(size: 15)).foregroundStyle(Color.gray)
                        .padding(.top, 6)
                        .padding(.bottom, 20)
                    if history.items.isEmpty {
                        Text("还没有照片，回去拍一张吧。")
                            .font(.system(size: 18)).foregroundStyle(Color.gray)
                    } else {
                        ForEach(history.items) { item in
                            card(item)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 28)
                .padding(.bottom, 40)
            }
            if let toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 15)).foregroundStyle(Color.white)
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .background(Color.black.opacity(0.78))
                        .clipShape(Capsule())
                        .padding(.bottom, 60)
                }
                .allowsHitTesting(false)
            }
        }
        .sheet(item: $viewing) { item in
            if let image = item.image {
                NavigationStack {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .background(Color.black)
                        .navigationTitle(item.title)
                        .navigationBarTitleDisplayMode(.inline)
                }
            }
        }
        .alert("删除这张照片？", isPresented: Binding(
            get: { deleting != nil },
            set: { if !$0 { deleting = nil } }
        )) {
            Button("取消", role: .cancel) { deleting = nil }
            Button("删除", role: .destructive) {
                if let item = deleting {
                    history.delete(item)
                    Task { await PhotoSaver.deleteFromLibrary(assetID: item.assetID) }
                }
                deleting = nil
            }
        } message: {
            Text("应用内和系统相册里的都会删掉。")
        }
    }

    private func card(_ item: HistoryItem) -> some View {
        HStack(alignment: .center, spacing: 0) {
            if let image = item.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 76, height: 76)
                    .clipped()
            } else {
                Color(red: 238/255, green: 238/255, blue: 238/255)
                    .frame(width: 76, height: 76)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.system(size: 18, weight: .bold)).foregroundStyle(ink)
                    .lineLimit(1)
                Text(Self.dateFormatter.string(from: item.date))
                    .font(.system(size: 14)).foregroundStyle(Color.gray)
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            Spacer()
            VStack(spacing: 6) {
                Button("查看") {
                    if item.image != nil { viewing = item } else { showToast("相册里找不到这张了") }
                }
                .font(.system(size: 15)).foregroundStyle(ink)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Color(red: 240/255, green: 240/255, blue: 240/255))
                .clipShape(Capsule())
                if let image = item.image {
                    ShareLink(item: Image(uiImage: image),
                              preview: SharePreview(item.title, image: Image(uiImage: image))) {
                        Text("分享")
                            .font(.system(size: 15)).foregroundStyle(Color.white)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(Color(red: 22/255, green: 119/255, blue: 1))
                            .clipShape(Capsule())
                    }
                }
                Button("删除") { deleting = item }
                    .font(.system(size: 15))
                    .foregroundStyle(Color(red: 200/255, green: 40/255, blue: 40/255))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Color(red: 1, green: 240/255, blue: 240/255))
                    .clipShape(Capsule())
            }
        }
        .padding(14)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .padding(.bottom, 14)
    }

    private func showToast(_ text: String) {
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if toast == text { toast = nil }
        }
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()
}
