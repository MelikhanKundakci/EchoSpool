#!/usr/bin/env swift

import AppKit
import CoreGraphics
import Foundation

// MARK: - Helpers

let fm = FileManager.default
let rootURL = URL(fileURLWithPath: fm.currentDirectoryPath)
let assetsURL = rootURL.appendingPathComponent("Resources/Assets.xcassets")
let appIconURL = assetsURL.appendingPathComponent("AppIcon.appiconset")
let docsAssetsURL = rootURL.appendingPathComponent("docs/assets")

func ensureDir(_ url: URL) throws {
    try fm.createDirectory(at: url, withIntermediateDirectories: true)
}

func savePNG(_ image: CGImage, to url: URL) throws {
    let rep = NSBitmapImageRep(cgImage: image)
    rep.size = NSSize(width: image.width, height: image.height)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "EchoSpoolAssets", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try data.write(to: url)
}

func makeBitmapContext(width: Int, height: Int) -> CGContext {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        fatalError("Unable to create bitmap context")
    }
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    return ctx
}

func cgColor(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return CGColor(red: r, green: g, blue: b, alpha: alpha)
}

func squirclePath(rect: CGRect, cornerRadius: CGFloat) -> CGPath {
    // Continuous curvature rounded rect matching macOS app icons
    return CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
}

// MARK: - App Icon Drawing

func drawEchoSpoolIcon(in ctx: CGContext, size: CGFloat, includeOuterPadding: Bool = true) {
    let s = size
    let pad = includeOuterPadding ? s * 0.088 : 0.0
    let iconRect = CGRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let cornerRadius = iconRect.width * 0.2237
    let clipPath = squirclePath(rect: iconRect, cornerRadius: cornerRadius)

    ctx.saveGState()

    // Subtle drop shadow for padded canvas (macOS 1024 grid)
    if includeOuterPadding {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.036, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.48))
        ctx.addPath(clipPath)
        ctx.setFillColor(cgColor(0x0B0F19))
        ctx.fillPath()
        ctx.restoreGState()
    }

    // Clip to squircle
    ctx.addPath(clipPath)
    ctx.clip()

    // Base deep obsidian-slate vertical gradient
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [cgColor(0x161F33), cgColor(0x0B101C)] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: iconRect.midX, y: iconRect.maxY),
        end: CGPoint(x: iconRect.midX, y: iconRect.minY),
        options: []
    )

    // Subtle ambient radial glow behind center waveform
    let glowGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [cgColor(0x2DD4BF, alpha: 0.16), cgColor(0x6366F1, alpha: 0.08), cgColor(0x0B101C, alpha: 0.0)] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    ctx.drawRadialGradient(
        glowGradient,
        startCenter: CGPoint(x: iconRect.midX, y: iconRect.midY),
        startRadius: 0,
        endCenter: CGPoint(x: iconRect.midX, y: iconRect.midY),
        endRadius: iconRect.width * 0.48,
        options: []
    )

    // Subtle inner concentric spool track ring
    let center = CGPoint(x: iconRect.midX, y: iconRect.midY)
    let outerRadius = iconRect.width * 0.315
    let innerTrackRadius = iconRect.width * 0.225

    ctx.saveGState()
    ctx.setStrokeColor(cgColor(0x94A3B8, alpha: 0.12))
    ctx.setLineWidth(max(1.0, iconRect.width * 0.014))
    ctx.addArc(center: center, radius: innerTrackRadius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.strokePath()
    ctx.restoreGState()

    // Counter-clockwise rewind spool arc (~285 degrees, gap on upper-left leading to arrow)
    // CG angles: 0 is right (3 o'clock), pi/2 is top (12 o'clock)
    // Start at ~138 deg (upper-left) going clockwise visually? Wait: counter-clockwise rewind arrow points CCW.
    // Let's make the arc sweep from 70 deg around bottom/left/top? No, CCW arrow head at ~125 deg:
    // Tail at 45 deg (upper-right), sweeping clockwise around bottom to 135 deg? No, sweeping CCW:
    // From 35 deg -> 0 -> -90 -> -180 -> 130 deg (which is clockwise in CG standard bottom-left origin!).
    // Wait: in CG (y-up), increasing angle is counter-clockwise!
    // So starting at startAngle = 155 deg (upper-left) and going CCW (clockwise: false in CG = increasing angle)
    // to 75 deg wraps around bottom -> right -> top-right! Wait: 155 -> 180 -> 270 -> 360 -> 435 (=75 deg) is 280 deg CCW!
    // And the arrowhead sits at the endAngle (75 deg or 115 deg) pointing counter-clockwise!
    // Let's place the arrowhead at 118 deg (top-left of 12 o'clock) pointing CCW (tangent = 118+90 = 208 deg),
    // and start the tail at 195 deg? Let's trace increasing angle (CCW in CG y-up):
    // Start = 195 deg (left-bottom) -> 270 (bottom) -> 360 (right) -> 450 (top) -> 485 (125 deg, top-left).
    // That's a 290-degree CCW sweep ending at 125 deg!
    let startDeg: CGFloat = 195.0
    let endDeg: CGFloat = 122.0 // 482 deg mod 360
    let startRad = startDeg * .pi / 180.0
    let endRad = endDeg * .pi / 180.0
    let arcStrokeWidth = max(2.0, iconRect.width * 0.078)

    // Create stroked arc path so we can fill it with a crisp diagonal gradient
    let arcPath = CGMutablePath()
    arcPath.addArc(center: center, radius: outerRadius, startAngle: startRad, endAngle: endRad, clockwise: false)
    let strokedArc = arcPath.copy(strokingWithWidth: arcStrokeWidth, lineCap: .round, lineJoin: .round, miterLimit: 4)

    // Arrowhead at endRad pointing CCW (tangent direction = endRad + pi/2)
    let tipCenter = CGPoint(
        x: center.x + outerRadius * cos(endRad),
        y: center.y + outerRadius * sin(endRad)
    )
    let tangent = endRad + .pi / 2.0
    let radialOut = endRad
    let arrowLength = iconRect.width * 0.115
    let arrowHalfWidth = iconRect.width * 0.072

    let tip = CGPoint(x: tipCenter.x + cos(tangent) * (arrowLength * 0.52), y: tipCenter.y + sin(tangent) * (arrowLength * 0.52))
    let backCenter = CGPoint(x: tipCenter.x - cos(tangent) * (arrowLength * 0.42), y: tipCenter.y - sin(tangent) * (arrowLength * 0.42))
    let wingOuter = CGPoint(x: backCenter.x + cos(radialOut) * arrowHalfWidth, y: backCenter.y + sin(radialOut) * arrowHalfWidth)
    let wingInner = CGPoint(x: backCenter.x - cos(radialOut) * arrowHalfWidth, y: backCenter.y - sin(radialOut) * arrowHalfWidth)

    let arrowPath = CGMutablePath()
    arrowPath.move(to: tip)
    arrowPath.addLine(to: wingOuter)
    arrowPath.addLine(to: wingInner)
    arrowPath.closeSubpath()

    // Luminous teal -> sky -> indigo gradient across the ring & waveform
    let accentGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [cgColor(0x2DD4BF), cgColor(0x38BDF8), cgColor(0x6366F1), cgColor(0x8B5CF6)] as CFArray,
        locations: [0.0, 0.35, 0.72, 1.0]
    )!

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -iconRect.width * 0.01), blur: iconRect.width * 0.035, color: cgColor(0x2DD4BF, alpha: 0.32))
    ctx.beginPath()
    ctx.addPath(strokedArc)
    ctx.addPath(arrowPath)
    ctx.clip()
    ctx.drawLinearGradient(
        accentGradient,
        start: CGPoint(x: iconRect.minX + iconRect.width * 0.18, y: iconRect.maxY - iconRect.height * 0.18),
        end: CGPoint(x: iconRect.maxX - iconRect.width * 0.18, y: iconRect.minY + iconRect.height * 0.18),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.restoreGState()

    // Symmetrical 5-bar precision audio waveform in the center
    let barHeights: [CGFloat] = [0.11, 0.21, 0.30, 0.21, 0.11]
    let barWidth = max(1.5, iconRect.width * 0.046)
    let barSpacing = iconRect.width * 0.072
    let totalBarsWidth = barSpacing * CGFloat(barHeights.count - 1)
    let startX = center.x - totalBarsWidth / 2.0

    let barsPath = CGMutablePath()
    for (idx, hFactor) in barHeights.enumerated() {
        let h = max(barWidth, iconRect.height * hFactor)
        let bx = startX + CGFloat(idx) * barSpacing - barWidth / 2.0
        let by = center.y - h / 2.0
        let barRect = CGRect(x: bx, y: by, width: barWidth, height: h)
        barsPath.addRoundedRect(in: barRect, cornerWidth: barWidth / 2.0, cornerHeight: barWidth / 2.0)
    }

    ctx.saveGState()
    ctx.addPath(barsPath)
    ctx.clip()
    let barGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [cgColor(0x5EEAD4), cgColor(0xE0F2FE), cgColor(0xA5B4FC)] as CFArray,
        locations: [0.0, 0.5, 1.0]
    )!
    ctx.drawLinearGradient(
        barGradient,
        start: CGPoint(x: center.x - totalBarsWidth * 0.6, y: center.y + iconRect.height * 0.16),
        end: CGPoint(x: center.x + totalBarsWidth * 0.6, y: center.y - iconRect.height * 0.16),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.restoreGState()

    // Subtle top-edge specular border inside squircle
    ctx.saveGState()
    let insetRect = iconRect.insetBy(dx: max(0.5, iconRect.width * 0.006), dy: max(0.5, iconRect.width * 0.006))
    let rimPath = squirclePath(rect: insetRect, cornerRadius: cornerRadius - iconRect.width * 0.006)
    ctx.addPath(rimPath)
    ctx.setStrokeColor(cgColor(0xFFFFFF, alpha: 0.14))
    ctx.setLineWidth(max(1.0, iconRect.width * 0.012))
    ctx.strokePath()
    ctx.restoreGState()

    ctx.restoreGState()
}

func generateAppIconSet() throws {
    try ensureDir(appIconURL)

    // macOS required icon sizes: 16, 32, 128, 256, 512 at @1x and @2x
    let specs: [(size: Int, scale: Int, filename: String)] = [
        (16, 1, "icon_16x16.png"),
        (16, 2, "icon_16x16@2x.png"),
        (32, 1, "icon_32x32.png"),
        (32, 2, "icon_32x32@2x.png"),
        (128, 1, "icon_128x128.png"),
        (128, 2, "icon_128x128@2x.png"),
        (256, 1, "icon_256x256.png"),
        (256, 2, "icon_256x256@2x.png"),
        (512, 1, "icon_512x512.png"),
        (512, 2, "icon_512x512@2x.png"),
    ]

    for spec in specs {
        let px = spec.size * spec.scale
        let ctx = makeBitmapContext(width: px, height: px)
        drawEchoSpoolIcon(in: ctx, size: CGFloat(px), includeOuterPadding: true)
        guard let img = ctx.makeImage() else { fatalError("Failed image") }
        try savePNG(img, to: appIconURL.appendingPathComponent(spec.filename))
    }

    let imagesJSON = specs.map { spec in
        """
            {
              "filename" : "\(spec.filename)",
              "idiom" : "mac",
              "scale" : "\(spec.scale)x",
              "size" : "\(spec.size)x\(spec.size)"
            }
        """
    }.joined(separator: ",\n")

    let contentsJSON = """
    {
      "images" : [
    \(imagesJSON)
      ],
      "info" : {
        "author" : "xcode",
        "version" : 1
      }
    }
    """
    try contentsJSON.write(to: appIconURL.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)

    let rootContents = """
    {
      "info" : {
        "author" : "xcode",
        "version" : 1
      }
    }
    """
    try rootContents.write(to: assetsURL.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
}

// MARK: - Menu Bar Template Icons

enum MenuBarIconState: String, CaseIterable {
    case idle = "MenuBarIdle"
    case buffering = "MenuBarBuffering"
    case transcribing = "MenuBarTranscribing"
    case paused = "MenuBarPaused"
    case warning = "MenuBarWarning"
}

func drawMenuBarTemplateIcon(in ctx: CGContext, size: CGFloat, state: MenuBarIconState) {
    let center = CGPoint(x: size * 0.5, y: size * 0.5)
    let radius = size * 0.36
    let strokeW = max(1.3, size * 0.105)
    let ink = CGColor(red: 0, green: 0, blue: 0, alpha: state == .paused ? 0.65 : 1.0)

    ctx.setStrokeColor(ink)
    ctx.setFillColor(ink)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    // Outer counter-clockwise rewind arc
    let startRad: CGFloat = 198.0 * .pi / 180.0
    let endRad: CGFloat = 122.0 * .pi / 180.0
    ctx.setLineWidth(strokeW)
    ctx.addArc(center: center, radius: radius, startAngle: startRad, endAngle: endRad, clockwise: false)
    ctx.strokePath()

    // Crisp mini arrowhead
    let tipCenter = CGPoint(x: center.x + radius * cos(endRad), y: center.y + radius * sin(endRad))
    let tangent = endRad + .pi / 2.0
    let radialOut = endRad
    let len = size * 0.15
    let hw = size * 0.095
    let tip = CGPoint(x: tipCenter.x + cos(tangent) * (len * 0.5), y: tipCenter.y + sin(tangent) * (len * 0.5))
    let back = CGPoint(x: tipCenter.x - cos(tangent) * (len * 0.45), y: tipCenter.y - sin(tangent) * (len * 0.45))
    ctx.move(to: tip)
    ctx.addLine(to: CGPoint(x: back.x + cos(radialOut) * hw, y: back.y + sin(radialOut) * hw))
    ctx.addLine(to: CGPoint(x: back.x - cos(radialOut) * hw, y: back.y - sin(radialOut) * hw))
    ctx.closePath()
    ctx.fillPath()

    // State-specific center glyph
    switch state {
    case .idle:
        let heights: [CGFloat] = [0.16, 0.28, 0.16]
        let w = max(1.2, size * 0.085)
        let gap = size * 0.14
        for (i, h) in heights.enumerated() {
            let x = center.x + CGFloat(i - 1) * gap - w / 2
            let bh = size * h
            ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: center.y - bh / 2, width: w, height: bh), cornerWidth: w / 2, cornerHeight: w / 2, transform: nil))
        }
        ctx.fillPath()

    case .buffering:
        let heights: [CGFloat] = [0.20, 0.36, 0.20]
        let w = max(1.3, size * 0.092)
        let gap = size * 0.145
        for (i, h) in heights.enumerated() {
            let x = center.x + CGFloat(i - 1) * gap - w / 2
            let bh = size * h
            ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: center.y - bh / 2, width: w, height: bh), cornerWidth: w / 2, cornerHeight: w / 2, transform: nil))
        }
        ctx.fillPath()
        // Active dot in upper-left gap
        let dotR = size * 0.085
        let dotCenter = CGPoint(x: center.x - size * 0.32, y: center.y + size * 0.28)
        ctx.fillEllipse(in: CGRect(x: dotCenter.x - dotR, y: dotCenter.y - dotR, width: dotR * 2, height: dotR * 2))

    case .transcribing:
        let heights: [CGFloat] = [0.14, 0.38, 0.26]
        let w = max(1.3, size * 0.09)
        let gap = size * 0.14
        for (i, h) in heights.enumerated() {
            let x = center.x + CGFloat(i - 1) * gap - w / 2
            let bh = size * h
            ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: center.y - bh / 2, width: w, height: bh), cornerWidth: w / 2, cornerHeight: w / 2, transform: nil))
        }
        ctx.fillPath()

    case .paused:
        let w = max(1.4, size * 0.095)
        let h = size * 0.30
        let gap = size * 0.13
        ctx.addPath(CGPath(roundedRect: CGRect(x: center.x - gap * 0.55 - w / 2, y: center.y - h / 2, width: w, height: h), cornerWidth: w / 2, cornerHeight: w / 2, transform: nil))
        ctx.addPath(CGPath(roundedRect: CGRect(x: center.x + gap * 0.55 - w / 2, y: center.y - h / 2, width: w, height: h), cornerWidth: w / 2, cornerHeight: w / 2, transform: nil))
        ctx.fillPath()

    case .warning:
        let w = max(1.5, size * 0.105)
        let stemH = size * 0.22
        ctx.addPath(CGPath(roundedRect: CGRect(x: center.x - w / 2, y: center.y - size * 0.04, width: w, height: stemH), cornerWidth: w / 2, cornerHeight: w / 2, transform: nil))
        ctx.fillPath()
        let dotD = w * 1.15
        ctx.fillEllipse(in: CGRect(x: center.x - dotD / 2, y: center.y - size * 0.18, width: dotD, height: dotD))
    }
}

func generateMenuBarIcons() throws {
    for state in MenuBarIconState.allCases {
        let dir = assetsURL.appendingPathComponent("\(state.rawValue).imageset")
        try ensureDir(dir)
        for scale in [1, 2] {
            let px = 18 * scale
            let ctx = makeBitmapContext(width: px, height: px)
            drawMenuBarTemplateIcon(in: ctx, size: CGFloat(px), state: state)
            guard let img = ctx.makeImage() else { fatalError("Failed menu bar icon") }
            let suffix = scale == 1 ? "" : "@2x"
            try savePNG(img, to: dir.appendingPathComponent("\(state.rawValue)\(suffix).png"))
        }

        let contents = """
        {
          "images" : [
            {
              "filename" : "\(state.rawValue).png",
              "idiom" : "mac",
              "scale" : "1x"
            },
            {
              "filename" : "\(state.rawValue)@2x.png",
              "idiom" : "mac",
              "scale" : "2x"
            }
          ],
          "info" : {
            "author" : "xcode",
            "version" : 1
          },
          "properties" : {
            "template-rendering-intent" : "template"
          }
        }
        """
        try contents.write(to: dir.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
    }
}

// MARK: - Docs / GitHub SVG + PNG Assets

func generateLogoSVG() throws {
    let svg = """
    <svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512" fill="none">
      <defs>
        <linearGradient id="bg" x1="256" y1="24" x2="256" y2="488" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#161F33"/>
          <stop offset="100%" stop-color="#0B101C"/>
        </linearGradient>
        <radialGradient id="glow" cx="50%" cy="50%" r="48%">
          <stop offset="0%" stop-color="#2DD4BF" stop-opacity="0.18"/>
          <stop offset="60%" stop-color="#6366F1" stop-opacity="0.08"/>
          <stop offset="100%" stop-color="#0B101C" stop-opacity="0"/>
        </radialGradient>
        <linearGradient id="accent" x1="96" y1="96" x2="416" y2="416" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#2DD4BF"/>
          <stop offset="35%" stop-color="#38BDF8"/>
          <stop offset="72%" stop-color="#6366F1"/>
          <stop offset="100%" stop-color="#8B5CF6"/>
        </linearGradient>
        <linearGradient id="bars" x1="180" y1="180" x2="332" y2="332" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#5EEAD4"/>
          <stop offset="50%" stop-color="#E0F2FE"/>
          <stop offset="100%" stop-color="#A5B4FC"/>
        </linearGradient>
      </defs>
      <rect x="24" y="24" width="464" height="464" rx="104" fill="url(#bg)"/>
      <rect x="24" y="24" width="464" height="464" rx="104" fill="url(#glow)"/>
      <rect x="27" y="27" width="458" height="458" rx="101" stroke="#FFFFFF" stroke-opacity="0.14" stroke-width="5"/>
      <circle cx="256" cy="256" r="104" stroke="#94A3B8" stroke-opacity="0.14" stroke-width="6"/>
      <path d="M 115 294 A 146 146 0 1 0 179 132" stroke="url(#accent)" stroke-width="36" stroke-linecap="round"/>
      <polygon points="154,148 197,104 214,160" fill="url(#accent)"/>
      <rect x="179" y="230" width="21" height="52" rx="10.5" fill="url(#bars)"/>
      <rect x="212" y="207" width="21" height="98" rx="10.5" fill="url(#bars)"/>
      <rect x="245.5" y="186" width="21" height="140" rx="10.5" fill="url(#bars)"/>
      <rect x="279" y="207" width="21" height="98" rx="10.5" fill="url(#bars)"/>
      <rect x="312" y="230" width="21" height="52" rx="10.5" fill="url(#bars)"/>
    </svg>
    """
    try svg.write(to: docsAssetsURL.appendingPathComponent("logo.svg"), atomically: true, encoding: .utf8)

    let ctx = makeBitmapContext(width: 256, height: 256)
    drawEchoSpoolIcon(in: ctx, size: 256, includeOuterPadding: true)
    guard let img = ctx.makeImage() else { fatalError("Failed logo png") }
    try savePNG(img, to: docsAssetsURL.appendingPathComponent("logo.png"))
}

func drawText(_ text: String, at point: CGPoint, font: NSFont, color: NSColor) {
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color
    ]
    NSAttributedString(string: text, attributes: attrs).draw(at: point)
}

func generateSocialPreview() throws {
    let svg = """
    <svg xmlns="http://www.w3.org/2000/svg" width="1280" height="640" viewBox="0 0 1280 640" fill="none">
      <defs>
        <linearGradient id="cardBg" x1="0" y1="0" x2="1280" y2="640" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#090D16"/>
          <stop offset="50%" stop-color="#0F172A"/>
          <stop offset="100%" stop-color="#0B1120"/>
        </linearGradient>
        <linearGradient id="accent" x1="120" y1="160" x2="360" y2="420" gradientUnits="userSpaceOnUse">
          <stop offset="0%" stop-color="#2DD4BF"/>
          <stop offset="50%" stop-color="#38BDF8"/>
          <stop offset="100%" stop-color="#6366F1"/>
        </linearGradient>
      </defs>
      <rect width="1280" height="640" fill="url(#cardBg)"/>
      <circle cx="240" cy="320" r="240" fill="#2DD4BF" fill-opacity="0.06"/>
      <circle cx="1040" cy="240" r="260" fill="#6366F1" fill-opacity="0.08"/>
      <rect x="110" y="190" width="240" height="240" rx="54" fill="#111827" stroke="#FFFFFF" stroke-opacity="0.14" stroke-width="3"/>
      <path d="M 157 330 A 76 76 0 1 0 190 245" stroke="url(#accent)" stroke-width="18" stroke-linecap="round"/>
      <rect x="195" y="294" width="11" height="32" rx="5.5" fill="#99F6E4"/>
      <rect x="212" y="282" width="11" height="56" rx="5.5" fill="#E0F2FE"/>
      <rect x="229" y="270" width="11" height="80" rx="5.5" fill="#FFFFFF"/>
      <rect x="246" y="282" width="11" height="56" rx="5.5" fill="#E0F2FE"/>
      <rect x="263" y="294" width="11" height="32" rx="5.5" fill="#A5B4FC"/>
      <text x="410" y="275" fill="#F8FAFC" font-family="SF Pro Display, -apple-system, Helvetica, sans-serif" font-size="76" font-weight="700">EchoSpool</text>
      <text x="410" y="338" fill="#94A3B8" font-family="SF Pro Text, -apple-system, Helvetica, sans-serif" font-size="30" font-weight="500">ShadowPlay for Mac Audio</text>
      <text x="410" y="395" fill="#CBD5E1" font-family="SF Pro Text, -apple-system, Helvetica, sans-serif" font-size="24">Per-app rolling RAM buffers • Instant WhisperKit rewind • 0 bytes on disk</text>
      <rect x="410" y="438" width="160" height="38" rx="19" fill="#2DD4BF" fill-opacity="0.14" stroke="#2DD4BF" stroke-opacity="0.35"/>
      <text x="434" y="463" fill="#5EEAD4" font-family="SF Mono, monospace" font-size="16" font-weight="600">macOS 14.2+</text>
      <rect x="588" y="438" width="180" height="38" rx="19" fill="#6366F1" fill-opacity="0.16" stroke="#6366F1" stroke-opacity="0.4"/>
      <text x="614" y="463" fill="#A5B4FC" font-family="SF Mono, monospace" font-size="16" font-weight="600">Core Audio Tap</text>
      <rect x="786" y="438" width="210" height="38" rx="19" fill="#38BDF8" fill-opacity="0.14" stroke="#38BDF8" stroke-opacity="0.35"/>
      <text x="812" y="463" fill="#7DD3FC" font-family="SF Mono, monospace" font-size="16" font-weight="600">Local WhisperKit</text>
    </svg>
    """
    try svg.write(to: docsAssetsURL.appendingPathComponent("social-preview.svg"), atomically: true, encoding: .utf8)

    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: 1280,
        pixelsHigh: 640,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 1280 * 4,
        bitsPerPixel: 32
    )!
    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = nsCtx
    let cg = nsCtx.cgContext

    let cs = CGColorSpaceCreateDeviceRGB()
    let bg = CGGradient(colorsSpace: cs, colors: [cgColor(0x090D16), cgColor(0x0F172A), cgColor(0x0B1120)] as CFArray, locations: [0, 0.5, 1])!
    cg.drawLinearGradient(bg, start: CGPoint(x: 0, y: 640), end: CGPoint(x: 1280, y: 0), options: [])

    // Subtle decorative glows
    let tealGlow = CGGradient(colorsSpace: cs, colors: [cgColor(0x2DD4BF, alpha: 0.14), cgColor(0x2DD4BF, alpha: 0)] as CFArray, locations: [0, 1])!
    cg.drawRadialGradient(tealGlow, startCenter: CGPoint(x: 240, y: 320), startRadius: 10, endCenter: CGPoint(x: 240, y: 320), endRadius: 280, options: [])
    let indigoGlow = CGGradient(colorsSpace: cs, colors: [cgColor(0x6366F1, alpha: 0.16), cgColor(0x6366F1, alpha: 0)] as CFArray, locations: [0, 1])!
    cg.drawRadialGradient(indigoGlow, startCenter: CGPoint(x: 1040, y: 400), startRadius: 10, endCenter: CGPoint(x: 1040, y: 400), endRadius: 300, options: [])

    // Icon badge
    cg.saveGState()
    cg.translateBy(x: 96, y: 180)
    drawEchoSpoolIcon(in: cg, size: 280, includeOuterPadding: true)
    cg.restoreGState()

    drawText("EchoSpool", at: CGPoint(x: 416, y: 350), font: .systemFont(ofSize: 74, weight: .bold), color: .white)
    drawText("ShadowPlay for Mac Audio", at: CGPoint(x: 418, y: 300), font: .systemFont(ofSize: 28, weight: .semibold), color: NSColor(calibratedRed: 0.37, green: 0.92, blue: 0.83, alpha: 1.0))
    drawText("Per-app Core Audio RAM buffers  •  Instant WhisperKit rewind  •  0 B on disk", at: CGPoint(x: 418, y: 248), font: .systemFont(ofSize: 22, weight: .regular), color: NSColor(calibratedWhite: 0.78, alpha: 1.0))

    let pills: [(String, CGFloat, CGFloat, UInt32)] = [
        ("macOS 14.2+", 418, 152, 0x2DD4BF),
        ("Core Audio Process Taps", 585, 250, 0x38BDF8),
        ("Local Core ML + Diarization", 853, 275, 0x6366F1),
    ]
    for (label, x, w, hex) in pills {
        let r = CGRect(x: x, y: 168, width: w, height: 38)
        let p = CGPath(roundedRect: r, cornerWidth: 19, cornerHeight: 19, transform: nil)
        cg.addPath(p)
        cg.setFillColor(cgColor(hex, alpha: 0.14))
        cg.fillPath()
        cg.addPath(p)
        cg.setStrokeColor(cgColor(hex, alpha: 0.42))
        cg.setLineWidth(1.5)
        cg.strokePath()
        drawText(label, at: CGPoint(x: x + 18, y: 177), font: .monospacedSystemFont(ofSize: 15, weight: .semibold), color: .white)
    }

    NSGraphicsContext.restoreGraphicsState()
    if let pngData = rep.representation(using: .png, properties: [:]) {
        try pngData.write(to: docsAssetsURL.appendingPathComponent("social-preview.png"))
    }
}

// MARK: - Honest Dark Placeholder Cards & Demo GIF (only if missing)

func renderPlaceholderCard(
    filename: String,
    badge: String,
    title: String,
    subtitle: String,
    highlights: [(String, String)],
    accentHex: UInt32
) throws {
    let url = docsAssetsURL.appendingPathComponent(filename)
    if fm.fileExists(atPath: url.path) { return }

    let width = 1200
    let height = 750
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: width * 4, bitsPerPixel: 32
    )!
    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = nsCtx
    let cg = nsCtx.cgContext
    let cs = CGColorSpaceCreateDeviceRGB()

    let bg = CGGradient(colorsSpace: cs, colors: [cgColor(0x0A0F1A), cgColor(0x111827)] as CFArray, locations: [0, 1])!
    cg.drawLinearGradient(bg, start: CGPoint(x: 0, y: CGFloat(height)), end: CGPoint(x: CGFloat(width), y: 0), options: [])

    // Subtle window frame preview
    let panelRect = CGRect(x: 72, y: 72, width: CGFloat(width - 144), height: CGFloat(height - 144))
    let panelPath = CGPath(roundedRect: panelRect, cornerWidth: 24, cornerHeight: 24, transform: nil)
    cg.addPath(panelPath)
    cg.setFillColor(cgColor(0x0F172A, alpha: 0.92))
    cg.fillPath()
    cg.addPath(panelPath)
    cg.setStrokeColor(cgColor(accentHex, alpha: 0.35))
    cg.setLineWidth(2)
    cg.strokePath()

    // Top badge
    let pillRect = CGRect(x: 112, y: 586, width: 320, height: 36)
    let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 18, cornerHeight: 18, transform: nil)
    cg.addPath(pillPath)
    cg.setFillColor(cgColor(accentHex, alpha: 0.16))
    cg.fillPath()
    drawText(badge, at: CGPoint(x: 130, y: 594), font: .monospacedSystemFont(ofSize: 14, weight: .semibold), color: NSColor(calibratedRed: 0.65, green: 0.95, blue: 0.88, alpha: 1))

    // Mini logo
    cg.saveGState()
    cg.translateBy(x: 990, y: 552)
    drawEchoSpoolIcon(in: cg, size: 96, includeOuterPadding: true)
    cg.restoreGState()

    drawText(title, at: CGPoint(x: 112, y: 500), font: .systemFont(ofSize: 42, weight: .bold), color: .white)
    drawText(subtitle, at: CGPoint(x: 112, y: 454), font: .systemFont(ofSize: 20, weight: .regular), color: NSColor(calibratedWhite: 0.72, alpha: 1))

    // Highlight rows
    for (idx, item) in highlights.enumerated() {
        let rowY = CGFloat(355 - idx * 78)
        let rowRect = CGRect(x: 112, y: rowY, width: 976, height: 58)
        let rp = CGPath(roundedRect: rowRect, cornerWidth: 14, cornerHeight: 14, transform: nil)
        cg.addPath(rp)
        cg.setFillColor(cgColor(0x1E293B, alpha: 0.7))
        cg.fillPath()
        drawText(item.0, at: CGPoint(x: 134, y: rowY + 18), font: .monospacedSystemFont(ofSize: 15, weight: .bold), color: NSColor(calibratedRed: 0.37, green: 0.92, blue: 0.83, alpha: 1))
        drawText(item.1, at: CGPoint(x: 360, y: rowY + 18), font: .systemFont(ofSize: 16, weight: .medium), color: NSColor(calibratedWhite: 0.88, alpha: 1))
    }

    drawText("Preview Card • Replace with real macOS capture via docs/MEDIA_GUIDE.md", at: CGPoint(x: 112, y: 102), font: .monospacedSystemFont(ofSize: 14, weight: .medium), color: NSColor(calibratedWhite: 0.52, alpha: 1))

    NSGraphicsContext.restoreGraphicsState()
    if let data = rep.representation(using: .png, properties: [:]) {
        try data.write(to: url)
    }
}

func generatePlaceholderScreenshotsAndDemoGIF() throws {
    try renderPlaceholderCard(
        filename: "screenshot-hud.png",
        badge: "FLOATING REWIND HUD (⌘⇧R)",
        title: "Per-App Tabs & Instant Replay",
        subtitle: "Switch between Discord, Safari, and Mic tracks with lookback chips & inline waveform.",
        highlights: [
            ("STREAM TABS", "Discord  |  Safari  |  You (Mic) — isolated via Core Audio Process Taps"),
            ("LOOKBACK", "15s  •  30s  •  60s  •  2m  •  5m — non-destructive RAM slicing"),
            ("ACTIONS", "Inline Waveform Player  •  Copy Markdown  •  Export .wav  •  Quick Recap"),
        ],
        accentHex: 0x2DD4BF
    )
    try renderPlaceholderCard(
        filename: "screenshot-menubar.png",
        badge: "MENU BAR AGENT",
        title: "Live Per-App Audio Meters & RAM Counter",
        subtitle: "Zero disk writes during continuous capture — inspect active processes at a glance.",
        highlights: [
            ("RAM AUDIT", "11.4 MB in RAM  •  0 B on disk  (auto-wiped on quit & system sleep)"),
            ("LIVE METERS", "Discord (-18 dB, 60s/60s)  •  Google Chrome (-24 dB, 42s/60s)"),
            ("QUICK CONTROLS", "Rewind Now (⌘⇧R)  •  Pause/Resume  •  1-Click Wipe Buffers"),
        ],
        accentHex: 0x38BDF8
    )
    try renderPlaceholderCard(
        filename: "screenshot-diarization.png",
        badge: "SPEAKER DIARIZATION",
        title: "Speaker-Labeled Local Transcripts",
        subtitle: "WhisperKit + Core ML SpeakerKit separate remote speakers and label your mic as You.",
        highlights: [
            ("-00:42  Speaker A", "\"Let's ship the Core Audio process tap fix before Friday's tag.\""),
            ("-00:29  You", "\"Agreed — I'll verify the zero-fill wipe tests and push the cask.\""),
            ("-00:14  Speaker B", "\"Sounds good, I'll review the release workflow right after.\""),
        ],
        accentHex: 0x6366F1
    )
    try renderPlaceholderCard(
        filename: "screenshot-settings.png",
        badge: "SETTINGS & MODEL MANAGER",
        title: "On-Device Core ML Models & Filters",
        subtitle: "Manage WhisperKit presets, buffer retention, pinned/ignored apps, and global hotkey.",
        highlights: [
            ("WHISPER MODELS", "Tiny (75 MB)  •  Base (145 MB)  •  Small (480 MB ✓)  •  Large-v3-Turbo"),
            ("CAPTURE MODES", "Auto Per-App (Default)  •  Pinned Apps Only  •  Global Mixdown"),
            ("PRIVACY", "System Audio Recording Only (no Screen Recording)  •  0 B disk buffering"),
        ],
        accentHex: 0x8B5CF6
    )

    // Generate clean animated demo.gif if missing, using storyboard cards + ffmpeg
    let demoGifURL = docsAssetsURL.appendingPathComponent("demo.gif")
    if !fm.fileExists(atPath: demoGifURL.path) {
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("echospool_gif_\(UUID().uuidString)")
        try ensureDir(tmpDir)
        defer { try? fm.removeItem(at: tmpDir) }

        let frames = ["screenshot-menubar.png", "screenshot-hud.png", "screenshot-diarization.png", "screenshot-settings.png"]
        for (i, name) in frames.enumerated() {
            let src = docsAssetsURL.appendingPathComponent(name)
            let dst = tmpDir.appendingPathComponent(String(format: "frame_%02d.png", i))
            try fm.copyItem(at: src, to: dst)
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
        proc.standardInput = FileHandle.nullDevice
        proc.arguments = [
            "-nostdin", "-loglevel", "error", "-y", "-framerate", "0.65",
            "-i", tmpDir.appendingPathComponent("frame_%02d.png").path,
            "-vf", "scale=960:-1:flags=lanczos,split[s0][s1];[s0]palettegen=max_colors=128[p];[s1][p]paletteuse=dither=bayer",
            demoGifURL.path
        ]
        if fm.fileExists(atPath: "/opt/homebrew/bin/ffmpeg") {
            try proc.run()
            proc.waitUntilExit()
        }
    }
}

// MARK: - Main

do {
    try ensureDir(assetsURL)
    try ensureDir(docsAssetsURL)
    try generateAppIconSet()
    try generateMenuBarIcons()
    try generateLogoSVG()
    try generateSocialPreview()
    try generatePlaceholderScreenshotsAndDemoGIF()
    print("✅ Generated all EchoSpool icons, template images, logo, social preview, and placeholder media.")
} catch {
    fputs("❌ Asset generation failed: \(error)\n", stderr)
    exit(1)
}
