import CoreLocation
import Photos
import UIKit

final class LocationWeather: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private var lastWeatherFetch = Date.distantPast

    @Published var placeName = ""
    @Published var weatherText = ""
    @Published var authorization: CLAuthorizationStatus = .notDetermined

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        authorization = manager.authorizationStatus
    }

    func start() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            manager.startUpdatingLocation()
        default:
            break
        }
    }

    func stop() { manager.stopUpdatingLocation() }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
        if authorization == .authorizedWhenInUse || authorization == .authorizedAlways {
            manager.startUpdatingLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        geocoder.cancelGeocode()
        geocoder.reverseGeocodeLocation(location) { [weak self] placemarks, _ in
            guard let placemark = placemarks?.first else { return }
            let parts = [placemark.locality, placemark.subLocality, placemark.name]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
            var seen = Set<String>()
            let unique = parts.filter { seen.insert($0).inserted }
            DispatchQueue.main.async { self?.placeName = unique.joined(separator: " ") }
        }
        fetchWeather(location)
    }

    private func fetchWeather(_ location: CLLocation) {
        guard Date().timeIntervalSince(lastWeatherFetch) > 600 || weatherText.isEmpty else { return }
        lastWeatherFetch = Date()
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(location.coordinate.latitude)),
            URLQueryItem(name: "longitude", value: String(location.coordinate.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code"),
            URLQueryItem(name: "timezone", value: "auto")
        ]
        guard let url = components.url else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data,
                  let response = try? JSONDecoder().decode(WeatherResponse.self, from: data) else { return }
            let text = "\(Self.weatherName(response.current.weatherCode)) \(Int(response.current.temperature.rounded()))°C"
            DispatchQueue.main.async { self?.weatherText = text }
        }.resume()
    }

    private struct WeatherResponse: Decodable {
        struct Current: Decodable {
            let temperature: Double
            let weatherCode: Int
            enum CodingKeys: String, CodingKey {
                case temperature = "temperature_2m"
                case weatherCode = "weather_code"
            }
        }
        let current: Current
    }

    private static func weatherName(_ code: Int) -> String {
        switch code {
        case 0: return "晴"
        case 1, 2: return "多云"
        case 3: return "阴"
        case 45, 48: return "雾"
        case 51, 53, 55, 56, 57: return "毛毛雨"
        case 61, 63, 65, 66, 67, 80, 81, 82: return "雨"
        case 71, 73, 75, 77, 85, 86: return "雪"
        case 95, 96, 99: return "雷阵雨"
        default: return "天气"
        }
    }
}

enum PhotoSaver {
    @discardableResult
    static func save(_ image: UIImage, albumTitle: String = "今日水印相机") async throws -> String? {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            throw NSError(domain: "WatermarkCamera", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "没有相册权限，请到设置里允许"])
        }
        let album = try await fetchOrCreateAlbum(title: albumTitle)
        var assetID: String?
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetChangeRequest.creationRequestForAsset(from: image)
            if let placeholder = request.placeholderForCreatedAsset {
                assetID = placeholder.localIdentifier
                if let albumChange = PHAssetCollectionChangeRequest(for: album) {
                    albumChange.addAssets([placeholder] as NSArray)
                }
            }
        }
        return assetID
    }

    /// 历史删除：应用内和系统相册里的都删（系统会弹窗让用户确认）
    static func deleteFromLibrary(assetID: String?) async {
        guard let assetID, !assetID.isEmpty else { return }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
        guard assets.count > 0 else { return }
        try? await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(assets)
        }
    }

    private static func fetchOrCreateAlbum(title: String) async throws -> PHAssetCollection {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", title)
        if let existing = PHAssetCollection.fetchAssetCollections(
            with: .album, subtype: .any, options: options).firstObject {
            return existing
        }
        var placeholderID: String?
        try await PHPhotoLibrary.shared().performChanges {
            placeholderID = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(
                withTitle: title).placeholderForCreatedAssetCollection.localIdentifier
        }
        guard let placeholderID,
              let album = PHAssetCollection.fetchAssetCollections(
                withLocalIdentifiers: [placeholderID], options: nil).firstObject else {
            throw NSError(domain: "WatermarkCamera", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "创建相册失败"])
        }
        return album
    }
}

struct HistoryItem: Identifiable {
    let id: String
    let url: URL
    let date: Date
    var title: String = "水印照片"
    var assetID: String?
    var image: UIImage? { UIImage(contentsOfFile: url.path) }
}

final class HistoryStore: ObservableObject {
    @Published var items: [HistoryItem] = []
    private let directory: URL
    private var indexURL: URL { directory.appendingPathComponent("history.json") }

    private struct Record: Codable {
        var file: String
        var title: String
        var time: Double
        var assetID: String?
    }

    init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        directory = documents.appendingPathComponent("WatermarkHistory", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        reload()
    }

    @discardableResult
    func add(_ image: UIImage, title: String = "水印照片", date: Date = Date()) -> String? {
        guard let data = image.jpegData(compressionQuality: 0.92) else { return nil }
        let name = "\(Int(date.timeIntervalSince1970 * 1000)).jpg"
        try? data.write(to: directory.appendingPathComponent(name))
        var records = loadRecords()
        records.append(Record(file: name, title: title, time: date.timeIntervalSince1970, assetID: nil))
        saveRecords(records)
        reload()
        return name
    }

    func setAssetID(_ assetID: String?, forFile file: String?) {
        guard let file, let assetID else { return }
        var records = loadRecords()
        if let i = records.firstIndex(where: { $0.file == file }) {
            records[i].assetID = assetID
            saveRecords(records)
            reload()
        }
    }

    func delete(_ item: HistoryItem) {
        try? FileManager.default.removeItem(at: item.url)
        saveRecords(loadRecords().filter { $0.file != item.id })
        reload()
    }

    func reload() {
        let records = loadRecords()
        var byFile: [String: Record] = [:]
        for r in records { byFile[r.file] = r }
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.creationDateKey])) ?? []
        items = urls
            .filter { $0.pathExtension.lowercased() == "jpg" }
            .map { url in
                let record = byFile[url.lastPathComponent]
                let date = record.map { Date(timeIntervalSince1970: $0.time) }
                    ?? (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
                return HistoryItem(id: url.lastPathComponent, url: url, date: date,
                                   title: record?.title ?? "水印照片", assetID: record?.assetID)
            }
            .sorted { $0.date > $1.date }
    }

    private func loadRecords() -> [Record] {
        guard let data = try? Data(contentsOf: indexURL),
              let records = try? JSONDecoder().decode([Record].self, from: data) else { return [] }
        return records
    }

    private func saveRecords(_ records: [Record]) {
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: indexURL)
        }
    }
}
