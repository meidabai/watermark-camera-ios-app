import UIKit

/// 与安卓版 Watermark.java 同一套公式：预览和成片共用这里的绘制，
/// 预览什么样拍出来什么样（安卓 TodayWatermarkView 同理）。
enum WatermarkRenderer {
    static func render(image: UIImage, data: WatermarkData, settings: AppSettings) -> UIImage {
        let source = image.normalizedOrientation()
        let size = source.size
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            source.draw(in: CGRect(origin: .zero, size: size))
            drawWatermark(in: context.cgContext, frameSize: size, data: data, settings: settings)
        }
    }

    /// 预览用：只画水印块（透明底），尺寸与成片里水印块占的像素一致，
    /// 界面按取景框尺寸等比缩放显示。
    static func previewImage(frameSize: CGSize, data: WatermarkData, settings: AppSettings) -> UIImage {
        let block = blockSize(frameSize: frameSize, data: data, settings: settings)
        // 阴影留一点边（安卓预览 pad 4dp）
        let pad: CGFloat = 8
        let size = CGSize(width: block.width + pad * 2, height: block.height + pad * 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            drawBlock(in: context.cgContext, origin: CGPoint(x: pad, y: pad),
                      frameSize: frameSize, data: data, settings: settings)
        }
    }

    static func blockSize(frameSize: CGSize, data: WatermarkData, settings: AppSettings) -> CGSize {
        if settings.style == .today {
            let t = layoutToday(frameSize: frameSize, data: data, settings: settings)
            return CGSize(width: t.width, height: t.height)
        }
        let c = layoutCard(frameSize: frameSize, data: data, settings: settings)
        return CGSize(width: c.cardW, height: c.cardH)
    }

    private static func drawWatermark(in cg: CGContext, frameSize: CGSize,
                                      data: WatermarkData, settings: AppSettings) {
        let block = blockSize(frameSize: frameSize, data: data, settings: settings)
        let shortSide = min(frameSize.width, frameSize.height)
        // 边距照安卓：今日样式贴边约短边 2.2%（横屏 2%），卡片样式 3.5%
        let margin: CGFloat
        if settings.style == .today {
            margin = shortSide / 100 * (frameSize.width > frameSize.height ? 2.0 : 2.2)
        } else {
            margin = shortSide / 100 * 3.5
        }
        let left = settings.position == .bottomRight
            ? frameSize.width - margin - block.width : margin
        let top = frameSize.height - margin - block.height
        drawBlock(in: cg, origin: CGPoint(x: left, y: top),
                  frameSize: frameSize, data: data, settings: settings)
    }

    private static func drawBlock(in cg: CGContext, origin: CGPoint, frameSize: CGSize,
                                  data: WatermarkData, settings: AppSettings) {
        if settings.style == .today {
            drawToday(in: cg, origin: origin, frameSize: frameSize, data: data, settings: settings)
        } else {
            drawCard(in: cg, origin: origin, frameSize: frameSize, data: data, settings: settings)
        }
    }

    // MARK: - 字体（安卓 todayPaint：加粗/特粗带描边）

    private static func font(size: CGFloat, bold: Bool, weight: FontWeightSetting) -> UIFont {
        let w: UIFont.Weight = (bold || weight != .regular) ? .bold : .regular
        return UIFont.systemFont(ofSize: size, weight: w)
    }

    /// 描边宽度（点）：安卓 unit*(特粗0.12/加粗0.05)*fontScale。
    private static func strokeWidth(unit: CGFloat, weight: FontWeightSetting, fontScale: CGFloat) -> CGFloat {
        guard weight != .regular else { return 0 }
        return unit * (weight == .heavy ? 0.12 : 0.05) * fontScale
    }

    private static func attributes(font: UIFont, color: UIColor, stroke: CGFloat) -> [NSAttributedString.Key: Any] {
        var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        if stroke > 0 {
            // 负数 = 填充+描边（安卓 FILL_AND_STROKE）
            attrs[.strokeColor] = color
            attrs[.strokeWidth] = -(stroke / font.pointSize * 100)
        }
        return attrs
    }

    private static func textWidth(_ s: String, font: UIFont) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: font]).width
    }

    /// 安卓 Paint.breakText：限宽内能放下的字符数。
    private static func breakCount(_ s: String, font: UIFont, maxWidth: CGFloat) -> Int {
        if textWidth(s, font: font) <= maxWidth { return s.count }
        var lo = 1, hi = s.count
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if textWidth(String(s.prefix(mid)), font: font) <= maxWidth { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    // MARK: - 今日样式（大时间 + 黄竖线 + 日期/星期·天气 + 地点）

    private struct TodayLayout {
        var unit: CGFloat = 0, scale: CGFloat = 1
        var bigSize: CGFloat = 0, rightSize: CGFloat = 0, locSize: CGFloat = 0
        var gap: CGFloat = 0, barW: CGFloat = 0, bigW: CGFloat = 0, rightW: CGFloat = 0
        var width: CGFloat = 0, height: CGFloat = 0, topH: CGFloat = 0, locLineH: CGFloat = 0
        var time = "", date = "", weekWeather = ""
        var below: [String] = []
    }

    private static func layoutToday(frameSize: CGSize, data: WatermarkData,
                                    settings: AppSettings) -> TodayLayout {
        let W = frameSize.width, H = frameSize.height
        let fs = CGFloat(settings.fontScale)
        var t = TodayLayout()
        let landscape = W > H
        t.unit = min(W, H) / 100 * (landscape ? 0.85 : 1)
        t.time = data.timeText
        t.date = data.dateText
        t.weekWeather = data.weekdayText + (data.weather.isEmpty ? "" : "  " + data.weather)
        // 字号比例照安卓：时间 8.8、日期星期 3.2、地点 2.6（unit=短边/100）
        t.bigSize = t.unit * 8.8 * fs
        t.rightSize = t.unit * 3.2 * fs
        t.locSize = t.unit * 2.6 * fs
        t.gap = t.unit * 1.4 * fs
        t.barW = max(2, t.unit * 0.7 * fs)
        let big = font(size: t.bigSize, bold: true, weight: settings.fontWeight)
        let right = font(size: t.rightSize, bold: false, weight: settings.fontWeight)
        var loc = font(size: t.locSize, bold: false, weight: settings.fontWeight)
        t.bigW = textWidth(t.time, font: big)
        t.rightW = max(textWidth(t.date, font: right), textWidth(t.weekWeather, font: right))
        var topW = t.bigW + t.gap + t.barW + t.gap + t.rightW
        let maxW = W * 0.92
        t.scale = topW > maxW ? maxW / topW : 1
        if t.scale < 1 {
            t.bigSize *= t.scale; t.rightSize *= t.scale; t.locSize *= t.scale
            t.gap *= t.scale; t.barW *= t.scale; t.bigW *= t.scale; t.rightW *= t.scale
            topW = maxW
            loc = font(size: t.locSize, bold: false, weight: settings.fontWeight)
        }
        t.topH = max(t.bigSize * 0.88, t.rightSize * 2 + t.unit * 0.9 * fs * t.scale)
        t.locLineH = t.locSize * 1.45
        var raw: [String] = []
        if !data.location.isEmpty {
            raw.append(data.location + (data.locationManual ? "（手动填写）" : ""))
        }
        if !data.company.isEmpty { raw.append(data.company) }
        if !data.note.isEmpty { raw.append(data.note) }
        var belowW: CGFloat = 0
        // 地点限宽短边 65%，最多两行、再长省略号，优先逗号处折行（照安卓）
        let belowMax = min(W, H) * 0.65
        for line in raw {
            var rest = line.trimmingCharacters(in: .whitespaces)
            if rest.isEmpty { continue }
            if textWidth(rest, font: loc) <= belowMax {
                t.below.append(rest)
                belowW = max(belowW, textWidth(rest, font: loc))
                continue
            }
            var n = breakCount(rest, font: loc, maxWidth: belowMax)
            if n <= 0 { n = 1 }
            if n >= rest.count { n = rest.count - 1 }
            var cut = -1
            let chars = Array(rest)
            var i = min(n, chars.count - 1)
            while i > n / 3 {
                let c = chars[i - 1]
                if c == "," || c == "，" || c == "、" || c == "·" || c == " " { cut = i; break }
                i -= 1
            }
            if cut > 0 { n = cut }
            var first = String(rest.prefix(n)).trimmingCharacters(in: .whitespaces)
            while first.hasSuffix(",") || first.hasSuffix("，") || first.hasSuffix("、") {
                first = String(first.dropLast()).trimmingCharacters(in: .whitespaces)
            }
            if !first.isEmpty {
                t.below.append(first)
                belowW = max(belowW, textWidth(first, font: loc))
            }
            rest = String(rest.dropFirst(n)).trimmingCharacters(in: .whitespaces)
            while rest.hasPrefix(",") || rest.hasPrefix("，") || rest.hasPrefix("、") {
                rest = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
            }
            if rest.isEmpty { continue }
            if textWidth(rest, font: loc) > belowMax {
                let ellW = textWidth("…", font: loc)
                var m = breakCount(rest, font: loc, maxWidth: max(1, belowMax - ellW))
                if m <= 0 { m = 1 }
                rest = String(rest.prefix(m)).trimmingCharacters(in: .whitespaces)
                while rest.hasSuffix(",") || rest.hasSuffix("，") || rest.hasSuffix("、") {
                    rest = String(rest.dropLast()).trimmingCharacters(in: .whitespaces)
                }
                rest += "…"
            }
            t.below.append(rest)
            belowW = max(belowW, textWidth(rest, font: loc))
        }
        t.width = max(topW, belowW)
        t.height = t.topH + (t.below.isEmpty ? 0
            : t.unit * 1.2 * fs * t.scale + t.locLineH * CGFloat(t.below.count))
        return t
    }

    private static func drawToday(in cg: CGContext, origin: CGPoint, frameSize: CGSize,
                                  data: WatermarkData, settings: AppSettings) {
        let t = layoutToday(frameSize: frameSize, data: data, settings: settings)
        let fs = CGFloat(settings.fontScale)
        let color = settings.customColor ?? .white
        let stroke = strokeWidth(unit: t.unit, weight: settings.fontWeight, fontScale: fs)
        let left = origin.x, top = origin.y

        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 0, height: t.unit * 0.18), blur: t.unit * 0.45,
                     color: UIColor.black.withAlphaComponent(190.0 / 255).cgColor)
        // 大时间：与右边两行整体垂直居中（安卓 baseline = top+topH/2+bigSize*0.36）
        let bigFont = font(size: t.bigSize, bold: true, weight: settings.fontWeight)
        let bigBaseline = top + t.topH / 2 + t.bigSize * 0.36
        (t.time as NSString).draw(
            at: CGPoint(x: left, y: bigBaseline - bigFont.ascender),
            withAttributes: attributes(font: bigFont, color: color, stroke: stroke))
        // 黄色竖线
        let barX = left + t.bigW + t.gap
        cg.setFillColor(UIColor(red: 1, green: 193.0 / 255, blue: 7.0 / 255, alpha: 1).cgColor)
        let barInset = t.unit * 0.3 * fs * t.scale
        let barRect = CGRect(x: barX, y: top + barInset, width: t.barW,
                             height: t.topH - barInset * 2)
        cg.addPath(UIBezierPath(roundedRect: barRect, cornerRadius: t.barW / 2).cgPath)
        cg.fillPath()
        // 右边两行：日期 / 星期·天气
        let rightFont = font(size: t.rightSize, bold: false, weight: settings.fontWeight)
        let rightAttrs = attributes(font: rightFont, color: color, stroke: stroke)
        let rightX = barX + t.barW + t.gap
        let lineGap = t.unit * 0.9 * fs * t.scale
        let rightTop = top + (t.topH - (t.rightSize * 2 + lineGap)) / 2
        (t.date as NSString).draw(
            at: CGPoint(x: rightX, y: rightTop + t.rightSize * 0.92 - rightFont.ascender),
            withAttributes: rightAttrs)
        (t.weekWeather as NSString).draw(
            at: CGPoint(x: rightX,
                        y: rightTop + t.rightSize * 0.92 + t.rightSize + lineGap - rightFont.ascender),
            withAttributes: rightAttrs)
        // 下面地点等
        let locFont = font(size: t.locSize, bold: false, weight: settings.fontWeight)
        let locAttrs = attributes(font: locFont, color: color, stroke: stroke)
        var y = top + t.topH + t.unit * 1.2 * fs * t.scale
        for line in t.below {
            y += t.locSize * 0.92
            (line as NSString).draw(at: CGPoint(x: left, y: y - locFont.ascender),
                                    withAttributes: locAttrs)
            y += t.locLineH - t.locSize * 0.92
        }
        cg.restoreGState()
    }

    // MARK: - 卡片样式（简洁白卡 / 透明文字 / 深色卡片）

    private struct CardLayout {
        var unit: CGFloat = 0, titleSize: CGFloat = 0, bodySize: CGFloat = 0
        var pad: CGFloat = 0, lineGap: CGFloat = 0, cardW: CGFloat = 0, cardH: CGFloat = 0
        var rows: [(text: String, isTitle: Bool)] = []
    }

    private static func layoutCard(frameSize: CGSize, data: WatermarkData,
                                   settings: AppSettings) -> CardLayout {
        let W = frameSize.width, H = frameSize.height
        let fs = CGFloat(settings.fontScale)
        var c = CardLayout()
        c.unit = min(W, H) / 100
        c.titleSize = c.unit * 4.6 * fs
        c.bodySize = c.unit * 3.4 * fs
        c.pad = c.unit * 3.2
        c.lineGap = c.unit * 1.5 * fs
        let titleFont = font(size: c.titleSize, bold: true, weight: settings.fontWeight)
        let bodyFont = font(size: c.bodySize, bold: false, weight: settings.fontWeight)
        let lines = data.cardLines
        let maxW = W * 0.86
        for (i, line) in lines.enumerated() {
            let f = i == 0 ? titleFont : bodyFont
            var rest = line
            while textWidth(rest, font: f) > maxW - c.pad * 2 && rest.count > 1 {
                var n = breakCount(rest, font: f, maxWidth: maxW - c.pad * 2)
                if n <= 0 { n = 1 }
                c.rows.append((String(rest.prefix(n)), i == 0))
                rest = String(rest.dropFirst(n))
            }
            c.rows.append((rest, i == 0))
        }
        var textW: CGFloat = 0, textH: CGFloat = 0
        for r in c.rows {
            let f = r.isTitle ? titleFont : bodyFont
            textW = max(textW, textWidth(r.text, font: f))
            textH += f.pointSize + c.lineGap
        }
        textH -= c.lineGap
        c.cardW = textW + c.pad * 2
        c.cardH = textH + c.pad * 2
        return c
    }

    private static func drawCard(in cg: CGContext, origin: CGPoint, frameSize: CGSize,
                                 data: WatermarkData, settings: AppSettings) {
        let c = layoutCard(frameSize: frameSize, data: data, settings: settings)
        let fs = CGFloat(settings.fontScale)
        let style = settings.style
        let picked = settings.customColor
        let autoTitle: UIColor = style == .whiteCard ? UIColor(red: 17.0/255, green: 17.0/255, blue: 17.0/255, alpha: 1) : .white
        let autoBody: UIColor = style == .whiteCard
            ? UIColor(red: 51.0/255, green: 51.0/255, blue: 51.0/255, alpha: 1)
            : (style == .darkCard ? UIColor(red: 235.0/255, green: 235.0/255, blue: 235.0/255, alpha: 1) : .white)
        let titleColor = picked ?? autoTitle
        let bodyColor = picked ?? autoBody
        let stroke = strokeWidth(unit: c.unit, weight: settings.fontWeight, fontScale: fs)
        let left = origin.x, top = origin.y

        cg.saveGState()
        if style == .whiteCard || style == .darkCard {
            cg.setFillColor((style == .whiteCard
                ? UIColor.white.withAlphaComponent(235.0 / 255)
                : UIColor(red: 17.0/255, green: 17.0/255, blue: 17.0/255, alpha: 200.0 / 255)).cgColor)
            let radius = c.unit * 2.2
            cg.addPath(UIBezierPath(roundedRect: CGRect(x: left, y: top, width: c.cardW, height: c.cardH),
                                    cornerRadius: radius).cgPath)
            cg.fillPath()
            // 左侧 accent 竖条：选了颜色跟文字同色，没选蓝色
            cg.setFillColor((picked ?? UIColor(red: 22.0/255, green: 119.0/255, blue: 1, alpha: 1)).cgColor)
            cg.addPath(UIBezierPath(roundedRect: CGRect(x: left, y: top, width: c.unit * 1.1, height: c.cardH),
                                    cornerRadius: radius).cgPath)
            cg.fillPath()
            cg.fill(CGRect(x: left + c.unit * 0.55, y: top, width: c.unit * 0.55, height: c.cardH))
            // 颜色和卡片底色太接近时加反色阴影
            let cardBg: UIColor = style == .whiteCard ? .white
                : UIColor(red: 17.0/255, green: 17.0/255, blue: 17.0/255, alpha: 1)
            if let picked, abs(luminance(picked) - luminance(cardBg)) < 0.35 {
                let shadow: UIColor = luminance(cardBg) > 0.5
                    ? UIColor.black.withAlphaComponent(200.0 / 255)
                    : UIColor.white.withAlphaComponent(200.0 / 255)
                cg.setShadow(offset: CGSize(width: 0, height: c.unit * 0.12),
                             blur: c.unit * 0.35, color: shadow.cgColor)
            }
        } else {
            cg.setShadow(offset: CGSize(width: 0, height: c.unit * 0.18),
                         blur: c.unit * 0.45,
                         color: UIColor.black.withAlphaComponent(190.0 / 255).cgColor)
        }
        let x = left + c.pad + (style == .transparent ? 0 : c.unit * 0.8)
        var y = top + c.pad
        for r in c.rows {
            let f = font(size: r.isTitle ? c.titleSize : c.bodySize,
                         bold: r.isTitle, weight: settings.fontWeight)
            y += f.pointSize * 0.92
            (r.text as NSString).draw(
                at: CGPoint(x: x, y: y - f.ascender),
                withAttributes: attributes(font: f, color: r.isTitle ? titleColor : bodyColor, stroke: stroke))
            y += c.lineGap + f.pointSize * 0.08
        }
        cg.restoreGState()
    }

    static func luminance(_ color: UIColor) -> CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (0.299 * r + 0.587 * g + 0.114 * b)
    }
}

extension UIImage {
    func normalizedOrientation() -> UIImage {
        guard imageOrientation != .up else { return self }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// Centre-crop to width/height aspect（安卓 cropToAspect 同理）。
    func cropped(aspect: CGFloat) -> UIImage {
        let image = normalizedOrientation()
        let current = image.size.width / image.size.height
        guard abs(current - aspect) > 0.01 else { return image }
        var cropSize = image.size
        if current > aspect {
            cropSize.width = image.size.height * aspect
        } else {
            cropSize.height = image.size.width / aspect
        }
        let origin = CGPoint(x: (image.size.width - cropSize.width) / 2,
                             y: (image.size.height - cropSize.height) / 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: cropSize, format: format).image { _ in
            image.draw(at: CGPoint(x: -origin.x, y: -origin.y))
        }
    }
}
