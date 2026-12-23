import AppKit

/// 使用当前选中的菜单栏图标样式渲染 App 图标（供 Dock 动态图标与静态资源生成使用）。
@MainActor
enum AppIconRenderer {
    static func image(style: MenuBarIconStyle, litFraction: CGFloat, pixelSize: CGFloat) -> NSImage {
        let size = Int(pixelSize.rounded())
        let image = NSImage(size: NSSize(width: size, height: size))
        if let rep = bitmapRepresentation(style: style, litFraction: litFraction, pixelSize: size) {
            image.addRepresentation(rep)
        }
        return image
    }

    static func bitmapRepresentation(style: MenuBarIconStyle, litFraction: CGFloat, pixelSize: Int) -> NSBitmapImageRep? {
        let size = CGFloat(pixelSize)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSize,
            pixelsHigh: pixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }

        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        defer { NSGraphicsContext.restoreGraphicsState() }

        let cg = context.cgContext
        cg.clear(CGRect(x: 0, y: 0, width: size, height: size))

        let inset = size * 0.015
        let rect = CGRect(x: 0, y: 0, width: size, height: size).insetBy(dx: inset, dy: inset)
        let corner = rect.width * BrandIconDesign.cornerRadiusRatio
        let path = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)

        cg.saveGState()
        cg.addPath(path)
        cg.clip()
        let backgroundColors = [
            BrandIconDesign.backgroundTop.nsColor.cgColor,
            BrandIconDesign.backgroundBottom.nsColor.cgColor
        ] as CFArray
        if let background = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: backgroundColors, locations: [0, 1]) {
            cg.drawLinearGradient(
                background,
                start: CGPoint(x: 0, y: size),
                end: CGPoint(x: 0, y: 0),
                options: []
            )
        }

        let lit = BrandIconDesign.clampedLit(litFraction)
        if lit > 0.001 {
            let glowColor = BrandIconDesign.litPrimary.nsColor
            let glowColors = [
                glowColor.withAlphaComponent(0.42 * lit).cgColor,
                glowColor.withAlphaComponent(0.12 * lit).cgColor,
                glowColor.withAlphaComponent(0).cgColor
            ] as CFArray
            if let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glowColors, locations: [0, 0.55, 1]) {
                let center = CGPoint(x: size * 0.5, y: size * 0.48)
                cg.drawRadialGradient(
                    glow,
                    startCenter: center,
                    startRadius: 0,
                    endCenter: center,
                    endRadius: size * 0.42,
                    options: []
                )
            }
        }
        cg.restoreGState()

        let primary = BrandIconDesign.primary(lit: lit).nsColor
        let secondary = BrandIconDesign.secondary(style: style, lit: lit).nsColor
        let pointSize = size * BrandIconDesign.symbolPointSizeRatio(style: style)
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [primary, secondary]))
        if let symbol = NSImage(systemSymbolName: style.onSymbolName, accessibilityDescription: "MiBar")?.withSymbolConfiguration(configuration) {
            let intrinsic = symbol.size
            let maxSide = size * BrandIconDesign.symbolBoxRatio(style: style)
            let scale = min(maxSide / intrinsic.width, maxSide / intrinsic.height)
            let width = intrinsic.width * scale
            let height = intrinsic.height * scale
            let drawRect = CGRect(x: (size - width) / 2, y: (size - height) / 2, width: width, height: height)

            let shadow = NSShadow()
            shadow.shadowBlurRadius = size * 0.05
            shadow.shadowOffset = .zero
            shadow.shadowColor = primary.withAlphaComponent(0.35 * lit)

            NSGraphicsContext.saveGraphicsState()
            shadow.set()
            symbol.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        }
        return rep
    }

    static func pngData(style: MenuBarIconStyle, litFraction: CGFloat, pixelSize: Int) -> Data? {
        bitmapRepresentation(style: style, litFraction: litFraction, pixelSize: pixelSize)?
            .representation(using: .png, properties: [:])
    }
}

private extension BrandIconDesign.RGB {
    var nsColor: NSColor {
        NSColor(calibratedRed: r, green: g, blue: b, alpha: a)
    }
}
