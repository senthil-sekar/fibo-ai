import SwiftUI

/// Small companions drawn as continuous silhouettes, so their gestures stay attached at every size.
struct FiboCreature: View {
  enum Kind {
    case fibo, atlas, nova, iris, axel, velvet, orion
    case sprout, drift, ember, nimbus, ripple, pebble, pip, mochi, boba, luma, koko, coral
  }

  let kind: Kind
  let state: FiboCompanionState
  let time: Double
  let activityAge: Double
  let greetingAge: Double?
  let moving: Bool
  @Environment(\.colorScheme) private var colorScheme

  private var colors: (light: Color, shade: Color) {
    switch kind {
    case .fibo: (Color(red: 0xD2 / 255.0, green: 0xCB / 255.0, blue: 0xF3 / 255.0), Color(red: 0x8F / 255.0, green: 0x80 / 255.0, blue: 0xD4 / 255.0))
    case .atlas: (Color(red: 0xB8 / 255.0, green: 0xC7 / 255.0, blue: 0xDC / 255.0), Color(red: 0x6B / 255.0, green: 0x80 / 255.0, blue: 0x9E / 255.0))
    case .nova: (Color(red: 0xAE / 255.0, green: 0xE8 / 255.0, blue: 0xD2 / 255.0), Color(red: 0x4F / 255.0, green: 0xA8 / 255.0, blue: 0x89 / 255.0))
    case .iris: (Color(red: 0xE3 / 255.0, green: 0xCE / 255.0, blue: 0xF2 / 255.0), Color(red: 0xAA / 255.0, green: 0x82 / 255.0, blue: 0xCC / 255.0))
    case .axel: (Color(red: 0xDF / 255.0, green: 0xB8 / 255.0, blue: 0x8D / 255.0), Color(red: 0xA8 / 255.0, green: 0x78 / 255.0, blue: 0x4A / 255.0))
    case .velvet: (Color(red: 0xF7 / 255.0, green: 0xC5 / 255.0, blue: 0xD3 / 255.0), Color(red: 0xCC / 255.0, green: 0x6E / 255.0, blue: 0x8C / 255.0))
    case .orion: (Color(red: 0xB3 / 255.0, green: 0xCE / 255.0, blue: 0xF0 / 255.0), Color(red: 0x56 / 255.0, green: 0x83 / 255.0, blue: 0xBC / 255.0))
    case .sprout: (Color(red: 0.66, green: 0.98, blue: 0.72), Color(red: 0.23, green: 0.72, blue: 0.49))
    case .drift: (Color(red: 0.83, green: 0.81, blue: 1), Color(red: 0.55, green: 0.47, blue: 0.91))
    case .ember: (Color(red: 1, green: 0.79, blue: 0.52), Color(red: 0.94, green: 0.43, blue: 0.40))
    case .nimbus: (Color(red: 0.82, green: 0.95, blue: 1.0), Color(red: 0.35, green: 0.69, blue: 0.96))
    case .ripple: (Color(red: 0.67, green: 0.96, blue: 0.94), Color(red: 0.16, green: 0.68, blue: 0.72))
    case .pebble: (Color(red: 0.79, green: 0.83, blue: 1.0), Color(red: 0.39, green: 0.45, blue: 0.84))
    case .pip: (Color(red: 1.0, green: 0.80, blue: 0.90), Color(red: 0.91, green: 0.36, blue: 0.62))
    case .mochi: (Color(red: 1.0, green: 0.84, blue: 0.78), Color(red: 0.91, green: 0.42, blue: 0.49))
    case .boba: (Color(red: 0.99, green: 0.86, blue: 0.66), Color(red: 0.76, green: 0.50, blue: 0.25))
    case .luma: (Color(red: 1.0, green: 0.94, blue: 0.62), Color(red: 0.95, green: 0.66, blue: 0.16))
    case .koko: (Color(red: 0.80, green: 0.86, blue: 0.94), Color(red: 0.36, green: 0.47, blue: 0.62))
    case .coral: (Color(red: 0.72, green: 0.90, blue: 1.0), Color(red: 0.16, green: 0.53, blue: 0.89))
    }
  }

  var body: some View {
    Canvas { context, size in
      var canvas = context
      canvas.scaleBy(x: size.width / 48, y: size.height / 48)
      let (light, shade) = colors
      let paint = GraphicsContext.Shading.linearGradient(
        Gradient(colors: [light, shade]), startPoint: CGPoint(x: 13, y: 12), endPoint: CGPoint(x: 37, y: 40))
      let ink = Color(red: 0.18, green: 0.12, blue: 0.34)
      let perk = moving ? pulse(greetingAge ?? (state == .success ? activityAge : nil)) : 0
      let focus = moving && (state == .thinking || state == .listening || state == .searching)
        ? pulse(activityAge) : 0
      let breathing = moving ? sin(time * 2.5) : 0
      let lively = greetingAge.map { sin($0 * 12) * perk } ?? (state == .success ? sin(activityAge * 13) * perk : 0)
      canvas.fill(Path(ellipseIn: CGRect(x: 3, y: 3, width: 42, height: 42)), with: .color(shade.opacity(0.16)))
      canvas.fill(Path(ellipseIn: CGRect(x: 15, y: 41, width: 18, height: 2)), with: .color(ink.opacity(0.13)))

      var character = canvas
      let floatKinds: Set<Kind> = [.fibo, .nova, .iris, .drift, .nimbus, .luma]
      character.translateBy(x: 0, y: breathing * (floatKinds.contains(kind) ? 1.4 : 0.45) - perk * 2)
      switch kind {
      case .fibo: drawFibo(in: character, paint: paint, light: light, shade: shade, wave: breathing * 1.4 + lively * 3.5 + focus * 2.5)
      case .atlas: drawAtlas(in: character, paint: paint, light: light, shade: shade, glow: perk + focus)
      case .nova: drawNova(in: character, paint: paint, light: light, shade: shade, tilt: breathing * 0.05 + lively * 0.10, glow: perk + focus)
      case .iris: drawIris(in: character, paint: paint, light: light, shade: shade, sway: breathing * 0.9 + lively * 1.8, glow: perk + focus)
      case .axel: drawAxel(in: character, paint: paint, light: light, shade: shade, pulse: perk + focus)
      case .velvet: drawVelvet(in: character, paint: paint, light: light, shade: shade, bloom: breathing * 0.6 + perk * 1.6 + focus * 0.8)
      case .orion: drawOrion(in: character, paint: paint, light: light, shade: shade, alert: perk * 1.4 + focus)
      case .sprout: drawSprout(in: character, paint: paint, shade: shade, sway: breathing * 1.4 + lively * 4 + focus * 3)
      case .drift: drawDrift(in: character, paint: paint, shade: shade, curl: breathing + lively * 2, extend: perk * 3 + focus * 2)
      case .ember: drawEmber(in: character, paint: paint, shade: shade, flick: breathing + lively * 3, lift: perk * 7 + focus * 2)
      case .nimbus: drawNimbus(in: character, paint: paint, shade: shade, bob: breathing * 1.2 + lively * 2, glow: perk + focus)
      case .ripple: drawRipple(in: character, paint: paint, shade: shade, sway: breathing * 1.3 + lively * 3, ripple: perk * 3 + focus * 2)
      case .pebble: drawPebble(in: character, paint: paint, shade: shade, wiggle: breathing * 1.2 + lively * 3.5 + focus * 2.5)
      case .pip: drawPip(in: character, paint: paint, shade: shade, flap: breathing * 1.4 + lively * 3.5 + perk * 5 + focus * 2)
      case .mochi: drawMochi(in: character, paint: paint, shade: shade, tailWag: breathing * 1.6 + lively * 4 + focus * 2)
      case .boba: drawBoba(in: character, paint: paint, shade: shade, wave: breathing * 1.3 + lively * 3.5 + perk * 4)
      case .luma: drawLuma(in: character, paint: paint, shade: shade, tilt: breathing * 0.06 + lively * 0.14, glow: perk + focus)
      case .koko: drawKoko(in: character, paint: paint, shade: shade, flap: breathing * 1.2 + lively * 3 + perk * 4)
      case .coral: drawCoral(in: character, paint: paint, shade: shade, wiggle: breathing * 1.5 + lively * 3.5 + focus * 2.5)
      }
      drawFace(in: character, ink: ink, perk: perk)

      if let symbol = state.symbol {
        canvas.fill(Path(ellipseIn: CGRect(x: 34, y: 33, width: 13, height: 13)),
                    with: .color(colorScheme == .dark ? Color(white: 0.17) : .white))
        let badgeColor: Color = state == .success ? .green : (state == .attention ? .orange : .indigo)
        canvas.draw(Text(Image(systemName: symbol)).font(.system(size: 7.5, weight: .bold))
          .foregroundColor(badgeColor), at: CGPoint(x: 40.5, y: 39.5))
      }
    }
  }

  private func pulse(_ age: Double?) -> Double {
    guard let age, (0..<1.6).contains(age) else { return 0 }
    let phase = sin(age / 1.6 * .pi)
    return phase * phase
  }

  private func drawFibo(in ctx: GraphicsContext, paint: GraphicsContext.Shading, light: Color, shade: Color,
                        wave: Double) {
    // Fibonacci / golden-ratio companion: indigo-to-violet orb accented with
    // phyllotaxis dots placed at the golden angle (137.508°).
    let center = CGPoint(x: 24, y: 24)

    // Subtle phyllotaxis dot accents placed at the golden angle (137.508°), warm honey-gold matching the brand mark.
    let goldenAngle = .pi * (3.0 - sqrt(5.0))
    let dotPhase = moving ? time * 0.9 : 0
    for i in 1...5 {
      let angle = Double(i) * goldenAngle + dotPhase * 0.35
      let radius = 15.8 + Double(i % 2) * 1.4
      let pt = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
      let r = 1.0 + (i.isMultiple(of: 2) ? 0.35 : 0.0) + min(0.5, abs(wave) * 0.1)
      ctx.fill(
        Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)),
        with: .color(Color(red: 0xF0 / 255.0, green: 0xC7 / 255.0, blue: 0x79 / 255.0).opacity(0.65 + Double(i) * 0.07))
      )
    }

    // Soft nautilus / orb body.
    ctx.fill(Path(ellipseIn: CGRect(x: 9.5, y: 9.5, width: 29, height: 29)), with: paint)

    // Subtle soft highlight arc at the top-left of the orb.
    ctx.fill(Path(ellipseIn: CGRect(x: 15, y: 13.5, width: 6.5, height: 2.4)), with: .color(.white.opacity(0.55)))
  }

  private func drawAtlas(in ctx: GraphicsContext, paint: GraphicsContext.Shading, light: Color, shade: Color,
                         glow: Double) {
    // Sculpted hexagonal shield monolith in brushed slate-steel.
    let outerHex = Path { p in
      p.move(to: CGPoint(x: 24, y: 7))
      p.addLine(to: CGPoint(x: 38.5, y: 15))
      p.addLine(to: CGPoint(x: 38.5, y: 31))
      p.addLine(to: CGPoint(x: 24, y: 39.5))
      p.addLine(to: CGPoint(x: 9.5, y: 31))
      p.addLine(to: CGPoint(x: 9.5, y: 15))
      p.closeSubpath()
    }
    ctx.fill(outerHex, with: paint)
    ctx.stroke(outerHex, with: .color(.white.opacity(0.28 + min(0.35, glow * 0.3))),
               style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
    // Crisp beveled shoulder facet.
    let bevel = Path { p in
      p.move(to: CGPoint(x: 24, y: 7))
      p.addLine(to: CGPoint(x: 38.5, y: 15))
      p.addLine(to: CGPoint(x: 24, y: 18.5))
      p.addLine(to: CGPoint(x: 9.5, y: 15))
      p.closeSubpath()
    }
    ctx.fill(bevel, with: .color(.white.opacity(0.14)))
    // Subtle frosted crest band (calm, executive steel aesthetic — no dark ski-mask visor).
    ctx.fill(Path(roundedRect: CGRect(x: 13.5, y: 18.5, width: 21, height: 12), cornerRadius: 5.5),
             with: .color(Color.white.opacity(0.28)))
  }

  private func drawNova(in ctx: GraphicsContext, paint: GraphicsContext.Shading, light: Color, shade: Color,
                        tilt: Double, glow: Double) {
    // Sleek faceted emerald compass prism with subtle orbiting ring.
    ctx.stroke(
      Path(ellipseIn: CGRect(x: 7.5, y: 7.5, width: 33, height: 33)),
      with: .color(light.opacity(0.24 + min(0.35, glow * 0.3))),
      style: StrokeStyle(lineWidth: 1.2)
    )
    var prismCtx = ctx
    prismCtx.translateBy(x: 24, y: 24)
    prismCtx.rotate(by: .radians(tilt))
    prismCtx.translateBy(x: -24, y: -24)
    let diamond = Path { p in
      p.move(to: CGPoint(x: 24, y: 7.5))
      p.addLine(to: CGPoint(x: 39.5, y: 24))
      p.addLine(to: CGPoint(x: 24, y: 40.5))
      p.addLine(to: CGPoint(x: 8.5, y: 24))
      p.closeSubpath()
    }
    prismCtx.fill(diamond, with: paint)
    let facet = Path { p in
      p.move(to: CGPoint(x: 24, y: 7.5))
      p.addLine(to: CGPoint(x: 39.5, y: 24))
      p.addLine(to: CGPoint(x: 24, y: 24))
      p.closeSubpath()
    }
    prismCtx.fill(facet, with: .color(.white.opacity(0.16)))
    prismCtx.stroke(diamond, with: .color(.white.opacity(0.3)), style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
  }

  private func drawIris(in ctx: GraphicsContext, paint: GraphicsContext.Shading, light: Color, shade: Color,
                        sway: Double, glow: Double) {
    // Graceful crescent halo resting beside a plum-orchid orb.
    let halo = Path { p in
      p.addArc(center: CGPoint(x: 24, y: 24), radius: 17.5, startAngle: .degrees(125), endAngle: .degrees(325),
               clockwise: false)
    }
    ctx.stroke(halo, with: .color(light.opacity(0.58 + min(0.3, glow * 0.25))),
               style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
    // Small floating pearl accent on the crescent tip.
    ctx.fill(Path(ellipseIn: CGRect(x: 37.5, y: 12.2 + sway * 0.5, width: 3.6, height: 3.6)),
             with: .color(.white.opacity(0.85)))
    // Smooth poised orb body.
    ctx.fill(Path(ellipseIn: CGRect(x: 10, y: 10.5, width: 28, height: 27)), with: paint)
    // Soft luminous sheen.
    ctx.fill(Path(ellipseIn: CGRect(x: 15, y: 13.8, width: 7.5, height: 2.5)), with: .color(.white.opacity(0.42)))
  }

  private func drawAxel(in ctx: GraphicsContext, paint: GraphicsContext.Shading, light: Color, shade: Color,
                        pulse: Double) {
    // Refined side audio fins (grounded, architectural tech companion).
    for side in [-1.0, 1.0] {
      ctx.fill(
        Path(roundedRect: CGRect(x: side < 0 ? 7.5 : 37.0, y: 19.5, width: 3.5, height: 10), cornerRadius: 1.7),
        with: .color(shade)
      )
    }
    // Rounded-square brushed-bronze housing.
    let body = Path(roundedRect: CGRect(x: 10, y: 11, width: 28, height: 26), cornerRadius: 8.5)
    ctx.fill(body, with: paint)
    ctx.stroke(body, with: .color(light.opacity(0.45)), style: StrokeStyle(lineWidth: 1.2))
    // Warm cream faceplate (friendly, approachable architectural companion).
    ctx.fill(Path(roundedRect: CGRect(x: 13.5, y: 17.5, width: 21, height: 13), cornerRadius: 5.5),
             with: .color(Color(red: 0xF6 / 255.0, green: 0xF1 / 255.0, blue: 0xE4 / 255.0).opacity(0.72)))
    // Tiny crown indicator dot.
    ctx.fill(Path(ellipseIn: CGRect(x: 22.8, y: 13.4, width: 2.4, height: 2.4)),
             with: .color(Color(red: 0xF0 / 255.0, green: 0xC7 / 255.0, blue: 0x79 / 255.0).opacity(0.85 + min(0.15, pulse * 0.15))))
  }

  private func drawVelvet(in ctx: GraphicsContext, paint: GraphicsContext.Shading, light: Color, shade: Color,
                          bloom: Double) {
    // Elegant layered lotus petals framing a composed deep-rose core.
    let petalSpread = 1.0 + bloom * 0.6
    for side in [-1.0, 1.0] {
      let outerPetal = Path { p in
        p.move(to: CGPoint(x: 24, y: 36))
        p.addQuadCurve(to: CGPoint(x: 24 + side * (16.5 + petalSpread), y: 21),
                       control: CGPoint(x: 24 + side * 14, y: 35))
        p.addQuadCurve(to: CGPoint(x: 24 + side * 5, y: 19),
                       control: CGPoint(x: 24 + side * 11, y: 16))
        p.closeSubpath()
      }
      ctx.fill(outerPetal, with: .color(shade.opacity(0.92)))
    }
    let topPetal = Path { p in
      p.move(to: CGPoint(x: 24, y: 6.5 - bloom * 0.4))
      p.addQuadCurve(to: CGPoint(x: 34, y: 21), control: CGPoint(x: 32, y: 11))
      p.addLine(to: CGPoint(x: 14, y: 21))
      p.addQuadCurve(to: CGPoint(x: 24, y: 6.5 - bloom * 0.4), control: CGPoint(x: 16, y: 11))
      p.closeSubpath()
    }
    ctx.fill(topPetal, with: .color(light.opacity(0.88)))
    // Smooth deep-rose center medallion.
    ctx.fill(Path(ellipseIn: CGRect(x: 11, y: 13.5, width: 26, height: 24.5)), with: paint)
    ctx.fill(Path(ellipseIn: CGRect(x: 16.5, y: 16.5, width: 6, height: 2.2)), with: .color(.white.opacity(0.45)))
  }

  private func drawOrion(in ctx: GraphicsContext, paint: GraphicsContext.Shading, light: Color, shade: Color,
                         alert: Double) {
    // Sleek angular geometric wolf / crest ears (distinctly adult, non-chibi).
    for side in [-1.0, 1.0] {
      let ear = Path { p in
        p.move(to: CGPoint(x: 24 + side * 5.5, y: 15))
        p.addLine(to: CGPoint(x: 24 + side * 13.5, y: 6.5 - alert * 0.4))
        p.addLine(to: CGPoint(x: 24 + side * 15, y: 21))
        p.closeSubpath()
      }
      ctx.fill(ear, with: .color(shade))
      let earEdge = Path { p in
        p.move(to: CGPoint(x: 24 + side * 8.5, y: 15))
        p.addLine(to: CGPoint(x: 24 + side * 12.2, y: 10.2 - alert * 0.25))
        p.addLine(to: CGPoint(x: 24 + side * 12.8, y: 17.5))
        p.closeSubpath()
      }
      ctx.fill(earEdge, with: .color(light.opacity(0.55)))
    }
    // Faceted shield-like wolf head silhouette with tapered chin.
    let head = Path { p in
      p.move(to: CGPoint(x: 24, y: 12))
      p.addLine(to: CGPoint(x: 37, y: 18.5))
      p.addLine(to: CGPoint(x: 35.5, y: 31))
      p.addLine(to: CGPoint(x: 24, y: 39.5))
      p.addLine(to: CGPoint(x: 12.5, y: 31))
      p.addLine(to: CGPoint(x: 11, y: 18.5))
      p.closeSubpath()
    }
    ctx.fill(head, with: paint)
    // Subtle lighter brow chevron.
    let chevron = Path { p in
      p.move(to: CGPoint(x: 16, y: 17.8))
      p.addLine(to: CGPoint(x: 24, y: 21))
      p.addLine(to: CGPoint(x: 32, y: 17.8))
    }
    ctx.stroke(chevron, with: .color(.white.opacity(0.28)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
    // Refined minimal chin mark.
    let chin = Path { p in
      p.move(to: CGPoint(x: 22.4, y: 31.5))
      p.addLine(to: CGPoint(x: 25.6, y: 31.5))
      p.addLine(to: CGPoint(x: 24, y: 33.8))
      p.closeSubpath()
    }
    ctx.fill(chin, with: .color(.white.opacity(0.55)))
  }

  private func drawSprout(in ctx: GraphicsContext, paint: GraphicsContext.Shading, shade: Color, sway: Double) {
    for x in [15.0, 27.0] {
      ctx.fill(Path(ellipseIn: CGRect(x: x, y: 34, width: 7, height: 6)), with: .color(shade))
    }
    let leaves = Path { p in
      p.move(to: CGPoint(x: 24, y: 20))
      p.addQuadCurve(to: CGPoint(x: 10 + sway, y: 9), control: CGPoint(x: 11 + sway, y: 19))
      p.addQuadCurve(to: CGPoint(x: 23, y: 15), control: CGPoint(x: 20 + sway, y: 7))
      p.addQuadCurve(to: CGPoint(x: 33 + sway, y: 5), control: CGPoint(x: 24 + sway, y: 6))
      p.addQuadCurve(to: CGPoint(x: 24, y: 20), control: CGPoint(x: 35 + sway, y: 16))
      p.closeSubpath()
    }
    ctx.fill(leaves, with: .color(shade))
    ctx.fill(Path(roundedRect: CGRect(x: 10, y: 17, width: 28, height: 21), cornerRadius: 10), with: paint)
  }

  private func drawDrift(in ctx: GraphicsContext, paint: GraphicsContext.Shading, shade: Color,
                         curl: Double, extend: Double) {
    for (index, x) in [15.0, 21, 27, 33].enumerated() {
      let swing = curl * (index.isMultiple(of: 2) ? 1 : -1)
      let ribbon = Path { p in
        p.move(to: CGPoint(x: x, y: 28))
        p.addCurve(to: CGPoint(x: x + swing, y: 38 + extend - Double(index % 2) * 2),
                   control1: CGPoint(x: x + 5 + swing, y: 32), control2: CGPoint(x: x - 5, y: 34 + extend))
      }
      ctx.stroke(ribbon, with: .color(shade), style: StrokeStyle(lineWidth: 3.1, lineCap: .round))
    }
    let bell = Path { p in
      p.move(to: CGPoint(x: 7, y: 29))
      p.addCurve(to: CGPoint(x: 41, y: 29), control1: CGPoint(x: 7, y: 5), control2: CGPoint(x: 41, y: 5))
      for x in [32.5, 24.0, 15.5, 7.0] {
        p.addQuadCurve(to: CGPoint(x: x, y: 29), control: CGPoint(x: x + 4.25, y: 35))
      }
      p.closeSubpath()
    }
    ctx.fill(bell, with: paint)
    ctx.fill(Path(ellipseIn: CGRect(x: 14, y: 16.5, width: 7, height: 2.5)), with: .color(.white.opacity(0.72)))
  }

  private func drawEmber(in ctx: GraphicsContext, paint: GraphicsContext.Shading, shade: Color,
                         flick: Double, lift: Double) {
    let tail = Path { p in
      p.move(to: CGPoint(x: 28, y: 34))
      p.addQuadCurve(to: CGPoint(x: 42, y: 32 - flick), control: CGPoint(x: 43, y: 43))
    }
    ctx.stroke(tail, with: .color(shade), style: StrokeStyle(lineWidth: 4, lineCap: .round))
    for side in [-1.0, 1.0] {
      let wing = Path { p in
        p.move(to: CGPoint(x: 24 + side * 7, y: 33))
        p.addQuadCurve(to: CGPoint(x: 24 + side * 17, y: 24 - lift),
                       control: CGPoint(x: 24 + side * 12, y: 22 - lift))
        p.addQuadCurve(to: CGPoint(x: 24 + side * 8, y: 36), control: CGPoint(x: 24 + side * 16, y: 35))
        p.closeSubpath()
      }
      ctx.fill(wing, with: .color(shade))
      let horn = Path { p in
        p.move(to: CGPoint(x: 24 + side * 6, y: 16))
        p.addQuadCurve(to: CGPoint(x: 24 + side * 11, y: 9), control: CGPoint(x: 24 + side * 8, y: 10))
        p.addQuadCurve(to: CGPoint(x: 24 + side * 13, y: 20), control: CGPoint(x: 24 + side * 14, y: 15))
        p.closeSubpath()
      }
      ctx.fill(horn, with: .color(shade))
    }
    ctx.fill(Path(roundedRect: CGRect(x: 11, y: 14, width: 26, height: 25), cornerRadius: 11), with: paint)
    ctx.fill(Path(ellipseIn: CGRect(x: 18, y: 25, width: 12, height: 9)), with: .color(.white.opacity(0.36)))
  }

  private func drawNimbus(in ctx: GraphicsContext, paint: GraphicsContext.Shading, shade: Color,
                          bob: Double, glow: Double) {
    // Floating cloud base with side puffs and tiny raindrop sparkle when active.
    if glow > 0.1 {
      for (dx, dy) in [(17.0, 36.0), (24.0, 38.0), (31.0, 36.0)] {
        ctx.fill(Path(ellipseIn: CGRect(x: dx - 1.3, y: dy + bob * 0.5, width: 2.6, height: 4.0)),
                 with: .color(shade.opacity(min(0.85, 0.35 + glow * 0.5))))
      }
    }
    ctx.fill(Path(ellipseIn: CGRect(x: 6, y: 19 + bob * 0.4, width: 15, height: 14)), with: .color(shade.opacity(0.85)))
    ctx.fill(Path(ellipseIn: CGRect(x: 27, y: 19 - bob * 0.4, width: 15, height: 14)), with: .color(shade.opacity(0.85)))
    ctx.fill(Path(ellipseIn: CGRect(x: 13, y: 11, width: 22, height: 20)), with: paint)
    ctx.fill(Path(roundedRect: CGRect(x: 8, y: 19, width: 32, height: 16), cornerRadius: 8), with: paint)
    ctx.fill(Path(ellipseIn: CGRect(x: 16, y: 14.5, width: 8, height: 3)), with: .color(.white.opacity(0.7)))
  }

  private func drawRipple(in ctx: GraphicsContext, paint: GraphicsContext.Shading, shade: Color,
                          sway: Double, ripple: Double) {
    // Soft expanding ring beneath the droplet spirit.
    let ringW = 24 + ripple * 2.5
    let ring = Path(ellipseIn: CGRect(x: 24 - ringW / 2, y: 36.5, width: ringW, height: 4.2))
    ctx.stroke(ring, with: .color(shade.opacity(0.45)), style: StrokeStyle(lineWidth: 1.4))
    // Continuous teardrop body with a playful leaning tip.
    let drop = Path { p in
      p.move(to: CGPoint(x: 24 + sway * 0.9, y: 7))
      p.addCurve(to: CGPoint(x: 37, y: 26),
                 control1: CGPoint(x: 28 + sway * 0.5, y: 13),
                 control2: CGPoint(x: 37, y: 19))
      p.addCurve(to: CGPoint(x: 24, y: 37),
                 control1: CGPoint(x: 37, y: 33),
                 control2: CGPoint(x: 31, y: 37))
      p.addCurve(to: CGPoint(x: 11, y: 26),
                 control1: CGPoint(x: 17, y: 37),
                 control2: CGPoint(x: 11, y: 33))
      p.addCurve(to: CGPoint(x: 24 + sway * 0.9, y: 7),
                 control1: CGPoint(x: 11, y: 19),
                 control2: CGPoint(x: 20 + sway * 0.5, y: 13))
      p.closeSubpath()
    }
    ctx.fill(drop, with: paint)
    ctx.fill(Path(ellipseIn: CGRect(x: 15.5, y: 20, width: 4.5, height: 8)), with: .color(.white.opacity(0.55)))
  }

  private func drawPebble(in ctx: GraphicsContext, paint: GraphicsContext.Shading, shade: Color,
                          wiggle: Double) {
    // Little stubby feet.
    for x in [15.5, 26.5] {
      ctx.fill(Path(ellipseIn: CGRect(x: x, y: 35, width: 6, height: 4.5)), with: .color(shade))
    }
    // Rounded bunny/owl ear tufts that wiggle gently.
    for side in [-1.0, 1.0] {
      let ear = Path { p in
        p.move(to: CGPoint(x: 24 + side * 6, y: 17))
        p.addQuadCurve(to: CGPoint(x: 24 + side * 11 + wiggle * 0.5, y: 8),
                       control: CGPoint(x: 24 + side * 6 + wiggle * 0.3, y: 9))
        p.addQuadCurve(to: CGPoint(x: 24 + side * 12, y: 18),
                       control: CGPoint(x: 24 + side * 14 + wiggle * 0.4, y: 11))
        p.closeSubpath()
      }
      ctx.fill(ear, with: .color(shade))
    }
    // Smooth rounded-pebble silhouette.
    ctx.fill(Path(roundedRect: CGRect(x: 10, y: 14, width: 28, height: 23), cornerRadius: 12), with: paint)
    ctx.fill(Path(ellipseIn: CGRect(x: 17, y: 28, width: 14, height: 6.5)), with: .color(.white.opacity(0.32)))
    ctx.fill(Path(ellipseIn: CGRect(x: 15, y: 17, width: 6, height: 2.5)), with: .color(.white.opacity(0.58)))
  }

  private func drawPip(in ctx: GraphicsContext, paint: GraphicsContext.Shading, shade: Color,
                       flap: Double) {
    // Little fluttering wings on both sides.
    for side in [-1.0, 1.0] {
      let wing = Path { p in
        p.move(to: CGPoint(x: 24 + side * 11, y: 23))
        p.addQuadCurve(to: CGPoint(x: 24 + side * 18, y: 26 - flap * 0.65),
                       control: CGPoint(x: 24 + side * 16, y: 19 - flap * 0.8))
        p.addQuadCurve(to: CGPoint(x: 24 + side * 11, y: 31),
                       control: CGPoint(x: 24 + side * 16, y: 32))
        p.closeSubpath()
      }
      ctx.fill(wing, with: .color(shade))
    }
    // Bouncy crown feather tuft.
    let tuft = Path { p in
      p.move(to: CGPoint(x: 24, y: 15))
      p.addQuadCurve(to: CGPoint(x: 21 + flap * 0.35, y: 7), control: CGPoint(x: 20, y: 11))
      p.addQuadCurve(to: CGPoint(x: 24, y: 13), control: CGPoint(x: 24, y: 9))
      p.addQuadCurve(to: CGPoint(x: 28 + flap * 0.35, y: 8.5), control: CGPoint(x: 27, y: 7))
      p.addQuadCurve(to: CGPoint(x: 24, y: 15), control: CGPoint(x: 28, y: 12))
      p.closeSubpath()
    }
    ctx.fill(tuft, with: .color(shade))
    // Plump oval puff body.
    ctx.fill(Path(ellipseIn: CGRect(x: 11, y: 13, width: 26, height: 25)), with: paint)
    // Soft rosy cheek blush.
    ctx.fill(Path(ellipseIn: CGRect(x: 14, y: 25, width: 4.5, height: 2.5)), with: .color(.white.opacity(0.45)))
    ctx.fill(Path(ellipseIn: CGRect(x: 29.5, y: 25, width: 4.5, height: 2.5)), with: .color(.white.opacity(0.45)))
  }

  private func drawMochi(in ctx: GraphicsContext, paint: GraphicsContext.Shading, shade: Color,
                         tailWag: Double) {
    // Swishing cat tail on the right.
    let tail = Path { p in
      p.move(to: CGPoint(x: 34, y: 34))
      p.addQuadCurve(to: CGPoint(x: 41, y: 24 - tailWag * 0.6), control: CGPoint(x: 43, y: 36))
    }
    ctx.stroke(tail, with: .color(shade), style: StrokeStyle(lineWidth: 3.4, lineCap: .round))
    // Pointed cat ears with soft inner highlight.
    for side in [-1.0, 1.0] {
      let ear = Path { p in
        p.move(to: CGPoint(x: 24 + side * 5, y: 17))
        p.addLine(to: CGPoint(x: 24 + side * 12.5, y: 8))
        p.addLine(to: CGPoint(x: 24 + side * 14, y: 21))
        p.closeSubpath()
      }
      ctx.fill(ear, with: .color(shade))
      let inner = Path { p in
        p.move(to: CGPoint(x: 24 + side * 7.2, y: 16.5))
        p.addLine(to: CGPoint(x: 24 + side * 11.2, y: 11))
        p.addLine(to: CGPoint(x: 24 + side * 11.8, y: 18))
        p.closeSubpath()
      }
      ctx.fill(inner, with: .color(.white.opacity(0.5)))
    }
    // Rounded mochi cat silhouette.
    ctx.fill(Path(roundedRect: CGRect(x: 10, y: 15, width: 28, height: 22), cornerRadius: 11), with: paint)
    // Tiny forehead stripe & whiskers.
    ctx.fill(Path(ellipseIn: CGRect(x: 22.5, y: 16.2, width: 3, height: 2)), with: .color(.white.opacity(0.55)))
    for side in [-1.0, 1.0] {
      let w1 = Path { p in
        p.move(to: CGPoint(x: 24 + side * 10, y: 25.5))
        p.addLine(to: CGPoint(x: 24 + side * 16.5, y: 24.5))
      }
      let w2 = Path { p in
        p.move(to: CGPoint(x: 24 + side * 10, y: 27.5))
        p.addLine(to: CGPoint(x: 24 + side * 16.2, y: 28.5))
      }
      ctx.stroke(w1, with: .color(shade.opacity(0.75)), style: StrokeStyle(lineWidth: 1.0, lineCap: .round))
      ctx.stroke(w2, with: .color(shade.opacity(0.75)), style: StrokeStyle(lineWidth: 1.0, lineCap: .round))
    }
  }

  private func drawBoba(in ctx: GraphicsContext, paint: GraphicsContext.Shading, shade: Color,
                        wave: Double) {
    // Round little otter ears.
    for side in [-1.0, 1.0] {
      ctx.fill(Path(ellipseIn: CGRect(x: 24 + side * 11 - 4, y: 11, width: 8, height: 8)), with: .color(shade))
      ctx.fill(Path(ellipseIn: CGRect(x: 24 + side * 11 - 2, y: 13, width: 4, height: 4)), with: .color(.white.opacity(0.45)))
    }
    // Stubby side flippers waving gently.
    for side in [-1.0, 1.0] {
      let paw = Path { p in
        p.move(to: CGPoint(x: 24 + side * 11, y: 28))
        p.addQuadCurve(to: CGPoint(x: 24 + side * 17.5, y: 25 - (side > 0 ? wave * 0.7 : 0)),
                       control: CGPoint(x: 24 + side * 16.5, y: 29 - (side > 0 ? wave * 0.5 : 0)))
        p.addQuadCurve(to: CGPoint(x: 24 + side * 10, y: 33),
                       control: CGPoint(x: 24 + side * 15, y: 34))
        p.closeSubpath()
      }
      ctx.fill(paw, with: .color(shade))
    }
    // Warm plump otter body.
    ctx.fill(Path(roundedRect: CGRect(x: 10, y: 13, width: 28, height: 25), cornerRadius: 13), with: paint)
    // Cream muzzle / belly patch.
    ctx.fill(Path(ellipseIn: CGRect(x: 15, y: 24.5, width: 18, height: 11)), with: .color(.white.opacity(0.48)))
    // Little button nose.
    ctx.fill(Path(ellipseIn: CGRect(x: 22.3, y: 24.2, width: 3.4, height: 2.3)), with: .color(shade))
  }

  private func drawLuma(in ctx: GraphicsContext, paint: GraphicsContext.Shading, shade: Color,
                        tilt: Double, glow: Double) {
    // Twinkling halo dots when active.
    if glow > 0.1 {
      for (x, y, r) in [(10.0, 11.0, 1.6), (38.0, 12.0, 1.8), (24.0, 5.5, 1.5)] {
        ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                 with: .color(shade.opacity(min(0.9, 0.35 + glow * 0.55))))
      }
    }
    // Plump rounded 5-point star silhouette.
    var starCtx = ctx
    starCtx.translateBy(x: 24, y: 24)
    starCtx.rotate(by: .radians(tilt))
    starCtx.translateBy(x: -24, y: -24)
    let star = Path { p in
      let center = CGPoint(x: 24, y: 24.5)
      let outer = 16.5
      let inner = 11.2
      var pts: [CGPoint] = []
      for i in 0..<10 {
        let angle = Double(i) * .pi / 5.0 - .pi / 2.0
        let rad = i.isMultiple(of: 2) ? outer : inner
        pts.append(CGPoint(x: center.x + cos(angle) * rad, y: center.y + sin(angle) * rad))
      }
      p.move(to: CGPoint(x: (pts[9].x + pts[0].x) / 2, y: (pts[9].y + pts[0].y) / 2))
      for i in 0..<10 {
        let next = pts[(i + 1) % 10]
        p.addQuadCurve(to: CGPoint(x: (pts[i].x + next.x) / 2, y: (pts[i].y + next.y) / 2), control: pts[i])
      }
      p.closeSubpath()
    }
    starCtx.fill(star, with: paint)
    starCtx.fill(Path(ellipseIn: CGRect(x: 17, y: 15, width: 6, height: 2.5)), with: .color(.white.opacity(0.65)))
  }

  private func drawKoko(in ctx: GraphicsContext, paint: GraphicsContext.Shading, shade: Color,
                        flap: Double) {
    // Little feathered wing flippers.
    for side in [-1.0, 1.0] {
      let wing = Path { p in
        p.move(to: CGPoint(x: 24 + side * 12, y: 22))
        p.addQuadCurve(to: CGPoint(x: 24 + side * 18, y: 31 - flap * 0.6),
                       control: CGPoint(x: 24 + side * 18, y: 22 - flap * 0.7))
        p.addQuadCurve(to: CGPoint(x: 24 + side * 11, y: 35),
                       control: CGPoint(x: 24 + side * 15, y: 36))
        p.closeSubpath()
      }
      ctx.fill(wing, with: .color(shade))
      // Owl ear tufts.
      let tuft = Path { p in
        p.move(to: CGPoint(x: 24 + side * 6, y: 14))
        p.addLine(to: CGPoint(x: 24 + side * 12.5, y: 8))
        p.addLine(to: CGPoint(x: 24 + side * 13, y: 17))
        p.closeSubpath()
      }
      ctx.fill(tuft, with: .color(shade))
    }
    // Plump oval owl body.
    ctx.fill(Path(ellipseIn: CGRect(x: 11, y: 12, width: 26, height: 26)), with: paint)
    // Cream belly patch.
    ctx.fill(Path(ellipseIn: CGRect(x: 16, y: 25, width: 16, height: 11)), with: .color(.white.opacity(0.45)))
    // Tiny golden diamond beak.
    let beak = Path { p in
      p.move(to: CGPoint(x: 24, y: 24))
      p.addLine(to: CGPoint(x: 26.2, y: 26.2))
      p.addLine(to: CGPoint(x: 24, y: 28))
      p.addLine(to: CGPoint(x: 21.8, y: 26.2))
      p.closeSubpath()
    }
    ctx.fill(beak, with: .color(Color(red: 0.96, green: 0.72, blue: 0.25)))
  }

  private func drawCoral(in ctx: GraphicsContext, paint: GraphicsContext.Shading, shade: Color,
                         wiggle: Double) {
    // 3 playful feathery axolotl gill fronds on each side.
    for side in [-1.0, 1.0] {
      for (idx, angleY) in [(-4.5), (0.0), (4.5)].enumerated() {
        let sway = wiggle * (idx.isMultiple(of: 2) ? 0.5 : -0.4)
        let gill = Path { p in
          p.move(to: CGPoint(x: 24 + side * 12, y: 23 + angleY * 0.65))
          p.addQuadCurve(
            to: CGPoint(x: 24 + side * 20, y: 21 + angleY * 1.45 + sway),
            control: CGPoint(x: 24 + side * 17, y: 22 + angleY * 1.1 + sway * 0.5)
          )
        }
        ctx.stroke(gill, with: .color(shade), style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
        ctx.fill(
          Path(ellipseIn: CGRect(x: 24 + side * 20 - 1.8, y: 21 + angleY * 1.45 + sway - 1.8, width: 3.6, height: 3.6)),
          with: .color(shade.opacity(0.95))
        )
      }
    }
    // Smooth wide rounded axolotl head/body.
    ctx.fill(Path(roundedRect: CGRect(x: 9.5, y: 14, width: 29, height: 23), cornerRadius: 11.5), with: paint)
    ctx.fill(Path(ellipseIn: CGRect(x: 15, y: 17, width: 6.5, height: 2.5)), with: .color(.white.opacity(0.65)))
    ctx.fill(Path(ellipseIn: CGRect(x: 14.5, y: 26, width: 4, height: 2.2)), with: .color(.white.opacity(0.4)))
    ctx.fill(Path(ellipseIn: CGRect(x: 29.5, y: 26, width: 4, height: 2.2)), with: .color(.white.opacity(0.4)))
  }

  private func drawFace(in ctx: GraphicsContext, ink: Color, perk: Double) {
    let blink = moving && time.truncatingRemainder(dividingBy: 4.8) > 4.6
    let gaze: Double = switch state {
    case .searching: moving ? sin(time * 3) * 1.2 : 0
    case .thinking, .listening: 0.9
    default: 0
    }
    let eyeY: Double = state == .reading ? 24.5 : 23

    switch kind {
    case .atlas, .axel:
      // Friendly dark eyes & calm smile inside the frosted/cream faceplate (no glowing slit eyes).
      let faceInk = ink
      let eyeH: Double = blink || perk > 0.55 ? 1.2 : (state == .needsModel ? 2.2 : 3.4)
      for x in [19.0, 29.0] {
        ctx.fill(
          Path(roundedRect: CGRect(x: x + gaze - 1.5, y: eyeY - eyeH / 2, width: 3.0, height: eyeH), cornerRadius: 1.5),
          with: .color(faceInk)
        )
      }
      if state == .speaking {
        for (i, x) in [20.5, 24.0, 27.5].enumerated() {
          let h = moving ? 1.6 + abs(sin(time * 12 + Double(i) * 1.2)) * 2.4 : 2.2
          ctx.fill(Path(roundedRect: CGRect(x: x - 0.8, y: 27.6 - h / 2, width: 1.6, height: h), cornerRadius: 0.8),
                   with: .color(faceInk.opacity(0.85)))
        }
      } else {
        let smile = Path { p in
          p.move(to: CGPoint(x: 21.6, y: 27.2))
          p.addQuadCurve(to: CGPoint(x: 26.4, y: 27.2), control: CGPoint(x: 24, y: 30.0 + perk * 1.6))
        }
        ctx.stroke(smile, with: .color(faceInk), style: StrokeStyle(lineWidth: 1.05, lineCap: .round))
      }

    case .iris, .velvet:
      // Warm, friendly dark eyes with subtle outward-flicked eyelashes (never furrowed inward).
      let faceInk = ink
      let eyeH: Double = blink || perk > 0.55 ? 1.2 : (state == .needsModel ? 2.2 : 3.6)
      for (idx, x) in [19.0, 29.0].enumerated() {
        let side: Double = idx == 0 ? -1 : 1
        ctx.fill(Path(ellipseIn: CGRect(x: x + gaze - 1.45, y: eyeY - eyeH / 2 + 0.3, width: 2.9, height: eyeH)),
                 with: .color(faceInk))
        let lash = Path { p in
          p.move(to: CGPoint(x: x + gaze + side * 1.1, y: eyeY - eyeH / 2 + 0.6))
          p.addQuadCurve(
            to: CGPoint(x: x + gaze + side * 2.5, y: eyeY - eyeH / 2 - 0.15),
            control: CGPoint(x: x + gaze + side * 1.9, y: eyeY - eyeH / 2 + 0.35)
          )
        }
        ctx.stroke(lash, with: .color(faceInk.opacity(0.75)), style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
      }
      if state == .speaking {
        let height = moving ? 1.6 + (sin(time * 12) + 1) * 1.2 : 2.8
        ctx.fill(Path(ellipseIn: CGRect(x: 22.6, y: 27.2, width: 2.8, height: height)), with: .color(faceInk))
      } else {
        let smile = Path { p in
          p.move(to: CGPoint(x: 21.4, y: 27.4))
          p.addQuadCurve(to: CGPoint(x: 26.6, y: 27.4), control: CGPoint(x: 24, y: 30.2 + perk * 1.6))
        }
        ctx.stroke(smile, with: .color(faceInk), style: StrokeStyle(lineWidth: 1.05, lineCap: .round))
      }

    case .nova, .orion:
      // Clean, friendly high-contrast dark features (no glowing white stare).
      let faceInk = ink
      let eyeH: Double = blink || perk > 0.55 ? 1.2 : (state == .needsModel ? 2.2 : (kind == .orion ? 3.2 : 3.6))
      let eyeW: Double = kind == .orion ? 3.0 : 2.9
      for x in [19.0, 29.0] {
        ctx.fill(
          Path(roundedRect: CGRect(x: x + gaze - eyeW / 2, y: eyeY - eyeH / 2 + 0.2, width: eyeW, height: eyeH), cornerRadius: 1.45),
          with: .color(faceInk)
        )
      }
      if state == .speaking {
        let height = moving ? 1.6 + (sin(time * 12) + 1) * 1.2 : 2.6
        ctx.fill(Path(ellipseIn: CGRect(x: 22.6, y: 27.1, width: 2.8, height: height)), with: .color(faceInk))
      } else if kind == .nova {
        let smile = Path { p in
          p.move(to: CGPoint(x: 21.6, y: 27.5))
          p.addQuadCurve(to: CGPoint(x: 26.4, y: 27.5), control: CGPoint(x: 24, y: 30.2 + perk * 1.5))
        }
        ctx.stroke(smile, with: .color(faceInk), style: StrokeStyle(lineWidth: 1.05, lineCap: .round))
      } else {
        // Orion keeps a calm, confident smile with its geometric chin mark.
        let mouth = Path { p in
          p.move(to: CGPoint(x: 21.8, y: 27.8))
          p.addQuadCurve(to: CGPoint(x: 26.2, y: 27.8), control: CGPoint(x: 24, y: 29.6 + perk * 1.4))
        }
        ctx.stroke(mouth, with: .color(faceInk.opacity(0.92)), style: StrokeStyle(lineWidth: 1.05, lineCap: .round))
      }

    default:
      let eyeHeight: Double = blink || perk > 0.55 ? 1.3 : (state == .needsModel ? 2.4 : 4)
      for x in [19.0, 29.0] {
        ctx.fill(Path(ellipseIn: CGRect(x: x + gaze - 1.5, y: eyeY - eyeHeight / 2, width: 3, height: eyeHeight)),
                 with: .color(ink))
      }
      if state == .speaking {
        let height = moving ? 1.6 + (sin(time * 12) + 1) * 1.3 : 3
        ctx.fill(Path(ellipseIn: CGRect(x: 22.5, y: 27, width: 3, height: height)), with: .color(ink))
      } else {
        let smile = Path { p in
          p.move(to: CGPoint(x: 21.5, y: 27))
          p.addQuadCurve(to: CGPoint(x: 26.5, y: 27), control: CGPoint(x: 24, y: 31 + perk * 2))
        }
        ctx.stroke(smile, with: .color(ink), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
      }
    }
  }
}
