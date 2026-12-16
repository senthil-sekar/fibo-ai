import SwiftUI

/// Small companions drawn as continuous silhouettes, so their gestures stay attached at every size.
struct FiboCreature: View {
  enum Kind { case sprout, drift, ember }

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
      character.translateBy(x: 0, y: breathing * (kind == .drift ? 1.5 : 0.45) - perk * 2)
      switch kind {
      case .sprout: drawSprout(in: character, paint: paint, shade: shade, sway: breathing * 1.4 + lively * 4 + focus * 3)
      case .drift: drawDrift(in: character, paint: paint, shade: shade, curl: breathing + lively * 2, extend: perk * 3 + focus * 2)
      case .ember: drawEmber(in: character, paint: paint, shade: shade, flick: breathing + lively * 3, lift: perk * 7 + focus * 2)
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
