#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

struct IconSpec {
    let relativePath: String
    let pixelSize: Int
    let fullBleed: Bool
}

func makeColor(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func makeContinuousRoundedRectPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
    let bezier = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    return bezier.cgPath
}

func drawSparkle(in ctx: CGContext, center: CGPoint, outerRadius: CGFloat, innerRadius: CGFloat, color: CGColor) {
    let path = CGMutablePath()
    let points = 8
    for i in 0..<points {
        let angle = CGFloat(i) * (.pi / 4.0) - (.pi / 2.0)
        let r = (i % 2 == 0) ? outerRadius : innerRadius
        let pt = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
        if i == 0 {
            path.move(to: pt)
        } else {
            path.addLine(to: pt)
        }
    }
    path.closeSubpath()
    ctx.saveGState()
    ctx.setFillColor(color)
    ctx.addPath(path)
    ctx.fillPath()
    ctx.restoreGState()
}

func drawArcGradient(
    in ctx: CGContext,
    center: CGPoint,
    radius: CGFloat,
    lineWidth: CGFloat,
    startAngle: CGFloat,
    endAngle: CGFloat,
    colors: [CGColor]
) {
    let segments = 280
    let step = (endAngle - startAngle) / CGFloat(segments)

    func lerpColor(_ c1: CGColor, _ c2: CGColor, t: CGFloat) -> CGColor {
        let a1 = c1.components ?? [0, 0, 0, 1]
        let a2 = c2.components ?? [0, 0, 0, 1]
        return makeColor(
            a1[0] + (a2[0] - a1[0]) * t,
            a1[1] + (a2[1] - a1[1]) * t,
            a1[2] + (a2[2] - a1[2]) * t,
            a1[3] + (a2[3] - a1[3]) * t
        )
    }

    func samplePalette(_ t: CGFloat) -> CGColor {
        let clamped = max(0, min(1, t))
        if colors.count == 1 { return colors[0] }
        let scaled = clamped * CGFloat(colors.count - 1)
        let idx = min(colors.count - 2, Int(scaled))
        let localT = scaled - CGFloat(idx)
        return lerpColor(colors[idx], colors[idx + 1], t: localT)
    }

    ctx.saveGState()
    ctx.setLineWidth(lineWidth)

    // Draw rounded end caps at exact start & end angles
    let startPt = CGPoint(x: center.x + cos(startAngle) * radius, y: center.y + sin(startAngle) * radius)
    let endPt = CGPoint(x: center.x + cos(endAngle) * radius, y: center.y + sin(endAngle) * radius)
    ctx.setFillColor(colors.first!)
    ctx.fillEllipse(in: CGRect(x: startPt.x - lineWidth / 2, y: startPt.y - lineWidth / 2, width: lineWidth, height: lineWidth))
    ctx.setFillColor(colors.last!)
    ctx.fillEllipse(in: CGRect(x: endPt.x - lineWidth / 2, y: endPt.y - lineWidth / 2, width: lineWidth, height: lineWidth))

    ctx.setLineCap(.butt)
    for i in 0..<segments {
        let a0 = startAngle + CGFloat(i) * step
        let a1 = a0 + step * 1.5
        let t = CGFloat(i) / CGFloat(max(1, segments - 1))
        ctx.setStrokeColor(samplePalette(t))
        ctx.beginPath()
        ctx.addArc(center: center, radius: radius, startAngle: a0, endAngle: a1, clockwise: step < 0)
        ctx.strokePath()
    }
    ctx.restoreGState()
}

func renderIcon(pixelSize: Int, fullBleed: Bool) -> Data? {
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

    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // Clear transparent canvas
    ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))

    let inset: CGFloat = fullBleed ? 0 : size * (100.0 / 1024.0)
    let cardRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius: CGFloat = fullBleed ? 0 : size * (225.0 / 1024.0)
    let squirclePath: CGPath = fullBleed
        ? CGPath(rect: cardRect, transform: nil)
        : makeContinuousRoundedRectPath(cardRect, radius: cornerRadius)

    // Soft outer drop shadow for app icon
    if !fullBleed && pixelSize >= 32 {
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -size * 0.018),
            blur: size * 0.036,
            color: makeColor(0.02, 0.04, 0.09, 0.45)
        )
        ctx.setFillColor(makeColor(0.043, 0.071, 0.125, 1.0))
        ctx.addPath(squirclePath)
        ctx.fillPath()
        ctx.restoreGState()
    }

    // Clip to squircle for background + interior
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    // Deep obsidian-navy gradient (#0B1220 -> #101B33 -> #0C1A2B)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        makeColor(0.043, 0.071, 0.125), // #0B1220
        makeColor(0.063, 0.106, 0.200), // #101B33
        makeColor(0.047, 0.102, 0.169), // #0C1A2B
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.5, 1.0]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }

    // Soft radial cyan/emerald ambient glow behind center
    let center = CGPoint(x: size * 0.5, y: size * 0.5)
    let glowColors = [
        makeColor(0.18, 0.78, 0.88, 0.24),
        makeColor(0.13, 0.83, 0.65, 0.08),
        makeColor(0.05, 0.10, 0.20, 0.0),
    ] as CFArray
    if let glowGrad = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 0.45, 1.0]) {
        ctx.drawRadialGradient(
            glowGrad,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: cardRect.width * 0.52,
            options: []
        )
    }

    // Subtle top rim highlight inside squircle
    if !fullBleed && pixelSize >= 32 {
        ctx.saveGState()
        ctx.addPath(squirclePath)
        ctx.setStrokeColor(makeColor(1, 1, 1, 0.14))
        ctx.setLineWidth(max(1.5, size * 0.008))
        ctx.strokePath()
        ctx.restoreGState()
    }

    // Telemetry 270-degree quota ring (bottom open gap centered at -90 deg)
    let scale = (fullBleed ? size * 0.88 : cardRect.width) / 824.0
    let ringRadius = (pixelSize <= 32 ? 256.0 : 244.0) * scale
    let ringStroke = (pixelSize <= 32 ? 64.0 : 50.0) * scale

    // CoreGraphics: 0 is right (+X), +pi/2 is up (+Y), -pi/2 is down (-Y).
    // 270° clockwise from 225° (lower-left) through top (+90°) to -45° (lower-right):
    let trackStart: CGFloat = 225.0 * .pi / 180.0
    let trackEnd: CGFloat = -45.0 * .pi / 180.0

    // Background track
    ctx.saveGState()
    ctx.setStrokeColor(makeColor(1, 1, 1, 0.12))
    ctx.setLineWidth(ringStroke)
    ctx.setLineCap(.round)
    ctx.beginPath()
    ctx.addArc(center: center, radius: ringRadius, startAngle: trackStart, endAngle: trackEnd, clockwise: true)
    ctx.strokePath()
    ctx.restoreGState()

    // Active telemetry arc (~82% of the 270° ring: 225° -> ~3.6°)
    let activeEnd: CGFloat = 3.0 * .pi / 180.0
    drawArcGradient(
        in: ctx,
        center: center,
        radius: ringRadius,
        lineWidth: ringStroke,
        startAngle: trackStart,
        endAngle: activeEnd,
        colors: [
            makeColor(0.133, 0.827, 0.651), // #22D3A6
            makeColor(0.220, 0.741, 0.973), // #38BDF8
            makeColor(0.388, 0.400, 0.945), // #6366F1
        ]
    )

    // 3 ascending vertical rounded pill bars inside the ring
    let barWidth = (pixelSize <= 32 ? 52.0 : 46.0) * scale
    let barSpacing = (pixelSize <= 32 ? 32.0 : 28.0) * scale
    let totalBarsWidth = barWidth * 3 + barSpacing * 2
    let startX = center.x - totalBarsWidth / 2.0
    let baseY = center.y - 102.0 * scale

    let barHeights: [CGFloat] = [116.0 * scale, 168.0 * scale, 224.0 * scale]
    let barColors: [(CGColor, CGColor)] = [
        (makeColor(0.133, 0.827, 0.651), makeColor(0.08, 0.72, 0.56)), // emerald
        (makeColor(0.220, 0.741, 0.973), makeColor(0.14, 0.62, 0.90)), // cyan
        (makeColor(0.490, 0.827, 0.988), makeColor(0.388, 0.400, 0.945)), // sky -> indigo
    ]

    for idx in 0..<3 {
        let bx = startX + CGFloat(idx) * (barWidth + barSpacing)
        let bh = barHeights[idx]
        let rect = CGRect(x: bx, y: baseY, width: barWidth, height: bh)
        let barPath = CGPath(roundedRect: rect, cornerWidth: barWidth / 2.0, cornerHeight: barWidth / 2.0, transform: nil)

        ctx.saveGState()
        ctx.addPath(barPath)
        ctx.clip()
        let gradColors = [barColors[idx].0, barColors[idx].1] as CFArray
        if let grad = CGGradient(colorsSpace: colorSpace, colors: gradColors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: rect.midX, y: rect.maxY),
                end: CGPoint(x: rect.midX, y: rect.minY),
                options: []
            )
        }
        ctx.restoreGState()
    }

    // Crisp minimalist 4-point AI star sparkle at upper-right
    let sparkleCenter = CGPoint(x: center.x + 190.0 * scale, y: center.y + 188.0 * scale)
    let outerR = (pixelSize <= 32 ? 54.0 : 46.0) * scale
    let innerR = outerR * 0.28
    drawSparkle(
        in: ctx,
        center: sparkleCenter,
        outerRadius: outerR,
        innerRadius: innerR,
        color: makeColor(0.88, 0.97, 1.0, 0.96)
    )

    ctx.restoreGState() // end squircle clip
    NSGraphicsContext.restoreGraphicsState()

    return rep.representation(using: .png, properties: [:])
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let specs: [IconSpec] = [
    // AppIcon.appiconset
    IconSpec(relativePath: "Sources/App/Resources/Assets.xcassets/AppIcon.appiconset/icon_16x16.png", pixelSize: 16, fullBleed: false),
    IconSpec(relativePath: "Sources/App/Resources/Assets.xcassets/AppIcon.appiconset/icon_16x16@2x.png", pixelSize: 32, fullBleed: false),
    IconSpec(relativePath: "Sources/App/Resources/Assets.xcassets/AppIcon.appiconset/icon_32x32.png", pixelSize: 32, fullBleed: false),
    IconSpec(relativePath: "Sources/App/Resources/Assets.xcassets/AppIcon.appiconset/icon_32x32@2x.png", pixelSize: 64, fullBleed: false),
    IconSpec(relativePath: "Sources/App/Resources/Assets.xcassets/AppIcon.appiconset/icon_128x128.png", pixelSize: 128, fullBleed: false),
    IconSpec(relativePath: "Sources/App/Resources/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png", pixelSize: 256, fullBleed: false),
    IconSpec(relativePath: "Sources/App/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png", pixelSize: 256, fullBleed: false),
    IconSpec(relativePath: "Sources/App/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256@2x.png", pixelSize: 512, fullBleed: false),
    IconSpec(relativePath: "Sources/App/Resources/Assets.xcassets/AppIcon.appiconset/icon_512x512.png", pixelSize: 512, fullBleed: false),
    IconSpec(relativePath: "Sources/App/Resources/Assets.xcassets/AppIcon.appiconset/icon_512x512@2x.png", pixelSize: 1024, fullBleed: false),
    // AppLogo.imageset
    IconSpec(relativePath: "Sources/App/Resources/Assets.xcassets/AppLogo.imageset/logo.png", pixelSize: 128, fullBleed: true),
    IconSpec(relativePath: "Sources/App/Resources/Assets.xcassets/AppLogo.imageset/logo@2x.png", pixelSize: 256, fullBleed: true),
    IconSpec(relativePath: "Sources/App/Resources/Assets.xcassets/AppLogo.imageset/logo@3x.png", pixelSize: 384, fullBleed: true),
    // Standalone brand resources
    IconSpec(relativePath: "Sources/App/Resources/icon-1024x1024@1x.png", pixelSize: 1024, fullBleed: false),
    IconSpec(relativePath: "Sources/App/Resources/ClaudeBar.png", pixelSize: 1024, fullBleed: false),
]

for spec in specs {
    guard let data = renderIcon(pixelSize: spec.pixelSize, fullBleed: spec.fullBleed) else {
        fputs("Failed to render \(spec.relativePath)\n", stderr)
        exit(1)
    }
    let outURL = root.appendingPathComponent(spec.relativePath)
    try data.write(to: outURL)
    print("Generated \(spec.relativePath) (\(spec.pixelSize)x\(spec.pixelSize))")
}
