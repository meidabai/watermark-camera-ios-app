import CryptoKit
import SwiftUI
import UIKit

enum RatioMode: Int, CaseIterable, Identifiable {
    case full = 0, fourThree = 1, sixteenNine = 2, square = 3
    var id: Int { rawValue }
    var title: String { ["全屏", "4:3", "16:9", "1:1"][rawValue] }
    /// width / height in portrait
    func aspect(screenAspect: CGFloat) -> CGFloat {
        switch self {
        case .full: return screenAspect
        case .fourThree: return 3.0 / 4.0
        case .sixteenNine: return 9.0 / 16.0
        case .square: return 1
        }
    }
}

enum OrientationMode: Int, CaseIterable, Identifiable {
    case auto = 0, landscape = 1, portrait = 2
    var id: Int { rawValue }
    var title: String { ["自动", "横屏照片", "竖屏照片"][rawValue] }
}

enum FlashModeSetting: Int, CaseIterable, Identifiable {
    case off = 0, auto = 1, on = 2
    var id: Int { rawValue }
    var title: String { ["关", "自动", "开"][rawValue] }
}

enum WatermarkStyle: Int, CaseIterable, Identifiable {
    case whiteCard = 0, transparent = 1, darkCard = 2, today = 3
    /// 设置页顺序照安卓：今日样式排第一
    static var settingsOrder: [WatermarkStyle] { [.today, .whiteCard, .transparent, .darkCard] }
    var id: Int { rawValue }
    var title: String {
        ["简洁白卡", "透明文字", "深色卡片", "今日样式（大时间+黄竖线，默认）"][rawValue]
    }
}

enum WatermarkPosition: Int, CaseIterable, Identifiable {
    case bottomLeft = 0, bottomRight = 1
    var id: Int { rawValue }
    var title: String { ["左下角", "右下角"][rawValue] }
}

enum FontWeightSetting: Int, CaseIterable, Identifiable {
    case regular = 0, bold = 1, heavy = 2
    var id: Int { rawValue }
    var title: String { ["标准", "加粗", "特粗"][rawValue] }
    var uiWeight: UIFont.Weight { [.regular, .bold, .heavy][rawValue] }
    var swiftUIWeight: Font.Weight { [.regular, .bold, .heavy][rawValue] }
}

final class AppSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var ratioMode: RatioMode { didSet { defaults.set(ratioMode.rawValue, forKey: "ratioMode") } }
    @Published var orientationMode: OrientationMode { didSet { defaults.set(orientationMode.rawValue, forKey: "orientationMode") } }
    @Published var flashMode: FlashModeSetting { didSet { defaults.set(flashMode.rawValue, forKey: "flashMode") } }
    @Published var style: WatermarkStyle { didSet { defaults.set(style.rawValue, forKey: "style") } }
    @Published var position: WatermarkPosition { didSet { defaults.set(position.rawValue, forKey: "position") } }
    @Published var fontWeight: FontWeightSetting { didSet { defaults.set(fontWeight.rawValue, forKey: "fontWeight") } }
    @Published var fontScale: Double { didSet { defaults.set(fontScale, forKey: "fontScale") } }
    @Published var location: String { didSet { defaults.set(location, forKey: "location") } }
    @Published var company: String { didSet { defaults.set(company, forKey: "company") } }
    @Published var note: String { didSet { defaults.set(note, forKey: "note") } }
    @Published var weatherManual: String { didSet { defaults.set(weatherManual, forKey: "weatherManual") } }
    /// Empty = automatic colour for the style.
    @Published var textColorHex: String { didSet { defaults.set(textColorHex, forKey: "textColorHex") } }
    /// 无声拍照（安卓同款开关；苹果版声音由 iPhone 系统决定，开关可能不起作用）
    @Published var silentShutter: Bool { didSet { defaults.set(silentShutter, forKey: "silentShutter") } }

    init() {
        ratioMode = RatioMode(rawValue: defaults.object(forKey: "ratioMode") as? Int ?? 1) ?? .fourThree
        orientationMode = OrientationMode(rawValue: defaults.integer(forKey: "orientationMode")) ?? .auto
        flashMode = FlashModeSetting(rawValue: defaults.integer(forKey: "flashMode")) ?? .off
        style = WatermarkStyle(rawValue: defaults.object(forKey: "style") as? Int ?? 3) ?? .today
        position = WatermarkPosition(rawValue: defaults.integer(forKey: "position")) ?? .bottomLeft
        fontWeight = FontWeightSetting(rawValue: defaults.object(forKey: "fontWeight") as? Int ?? 1) ?? .bold
        let scale = defaults.double(forKey: "fontScale")
        fontScale = scale == 0 ? 1.0 : min(max(scale, 0.5), 1.6)
        location = defaults.string(forKey: "location") ?? ""
        company = defaults.string(forKey: "company") ?? ""
        note = defaults.string(forKey: "note") ?? ""
        weatherManual = defaults.string(forKey: "weatherManual") ?? ""
        textColorHex = defaults.string(forKey: "textColorHex") ?? ""
        silentShutter = defaults.bool(forKey: "silentShutter")
    }

    var customColor: UIColor? {
        textColorHex.isEmpty ? nil : UIColor(hex: textColorHex)
    }
}

extension UIColor {
    convenience init?(hex: String) {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6, let number = UInt64(value, radix: 16) else { return nil }
        self.init(
            red: CGFloat((number >> 16) & 0xff) / 255,
            green: CGFloat((number >> 8) & 0xff) / 255,
            blue: CGFloat(number & 0xff) / 255,
            alpha: 1
        )
    }

    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

struct WatermarkData {
    var date = Date()
    var location = ""
    var locationManual = false
    var weather = ""
    var company = ""
    var note = ""

    var timeText: String { Self.formatter("HH:mm").string(from: date) }
    var dateTimeText: String { Self.formatter("yyyy-MM-dd HH:mm:ss").string(from: date) }

    /// 校验码：安卓同款 SHA-256(毫秒|地点) 前 4 字节大写十六进制
    var verifyCode: String {
        let ms = Int64(date.timeIntervalSince1970 * 1000)
        let digest = SHA256.hash(data: Data("\(ms)|\(location)".utf8))
        return digest.prefix(4).map { String(format: "%02X", $0) }.joined()
    }

    /// 卡片样式的文字行，照安卓 Watermark.lines
    var cardLines: [String] {
        var out = ["\(dateTimeText)  \(weekdayText)", "校验码 \(verifyCode)"]
        if !location.isEmpty { out.append("地点：\(location)\(locationManual ? "（手动填写）" : "")") }
        if !weather.isEmpty { out.append("天气：\(weather)") }
        if !company.isEmpty { out.append(company) }
        if !note.isEmpty { out.append("备注：\(note)") }
        return out
    }
    var dateText: String { Self.formatter("yyyy-MM-dd").string(from: date) }
    var weekdayText: String { Self.formatter("EEEE").string(from: date) }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = format
        return formatter
    }
}
