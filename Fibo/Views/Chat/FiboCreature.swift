import SwiftUI

/// Small companions drawn as continuous silhouettes, so their gestures stay attached at every size.
struct FiboCreature: View {
  enum Kind { case sprout, drift, ember, nimbus, ripple, pebble, pip }

  let kind: Kind
  let state: FiboCompanionState
  let time: Double
  let activityAge: Double
  let greetingAge: Double?
  let moving: Bool
  @Environment(\.colorScheme) private var colorScheme

  private var colors: (light: Color, shade: Color) {
    switch kind {
    case .sprout: (Color(red: 0.66, green: 0.98, blue: 0.72), Color(red: 0.23, green: 0.72, blue: 0.49))
    case .drift: (Color(red: 0.83, green: 0.81, blue: 1), Color(red: 0.55, green: 0.47, blue: 0.91))
    case .ember: (Color(red: 1, green: 0.79, blue: 0.52), Color(red: 0.94, green: 0.43, blue: 0.40))
    case .nimbus: (Color(red: 0.82, green: 0.95, blue: 1.0), Color(red: 0.35, green: 0.69, blue: 0.96))
    case .ripple: (Color(red: 0.67, green: 0.96, blue: 0.94), Color(red: 0.16, green: 0.68, blue: 0.72))
    case .pebble: (Color(red: 0.79, green: 0.83, blue: 1.0), Color(red: 0.39, green: 0.45, blue: 0.84))
    case .pip: (Color(red: 1.0, green: 0.80, blue: 0.90), Color(red: 0.91, green: 0.36, blue: 0.62))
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
      character.translateBy(x: 0, y: breathing * (kind == .drift || kind == .nimbus ? 1.5 : 0.45) - perk * 2)
      switch kind {
      case .sprout: drawSprout(in: character, paint: paint, shade: shade, sway: breathing * 1.4 + lively * 4 + focus * 3)
      case .drift: drawDrift(in: character, paint: paint, shade: shade, curl: breathing + lively * 2, extend: perk * 3 + focus * 2)
      case .ember: drawEmber(in: character, paint: paint, shade: shade, flick: breathing + lively * 3, lift: perk * 7 + focus * 2)
      case .nimbus: drawNimbus(in: character, paint: paint, shade: shade, bob: breathing * 1.2 + lively * 2, glow: perk + focus)
      case .ripple: drawRipple(in: character, paint: paint, shade: shade, sway: breathing * 1.3 + lively * 3, ripple: perk * 3 + focus * 2)
      case .pebble: drawPebble(in: character, paint: paint, shade: shade, wiggle: breathing * 1.2 + lively * 3.5 + focus * 2.5)
      case .pip: drawPip(in: character, paint: paint, shade: shade, flap: breathing * 1.4 + lively * 3.5 + perk * 5 + focus * 2)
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

  private func drawFace(in ctx: GraphicsContext, ink: Color, perk: Double) {
    let blink = moving && time.truncatingRemainder(dividingBy: 4.8) > 4.6
    let eyeHeight: Double = blink || perk > 0.55 ? 1.3 : (state == .needsModel ? 2.4 : 4)
    let gaze: Double = switch state {
    case .searching: moving ? sin(time * 3) * 1.2 : 0
    case .thinking, .listening: 0.9
    default: 0
    }
    let eyeY: Double = state == .reading ? 24.5 : 23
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
