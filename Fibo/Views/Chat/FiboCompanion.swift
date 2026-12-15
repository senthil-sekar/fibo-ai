import SwiftUI

/// Expressions describe app activity, never inferred emotion or claimed actions.
enum FiboCompanionState: String, CaseIterable {
  case idle, listening, searching, reading, thinking, replying, speaking, saving, waiting, success, attention,
    needsModel

  var description: String {
    switch self {
    case .idle: return "Ready to help"
    case .listening: return "Listening to your voice"
    case .searching: return "Searching the web"
    case .reading: return "Reading your sources"
    case .thinking: return "Working on your request"
    case .replying: return "Writing a reply"
    case .speaking: return "Reading the reply aloud"
    case .saving: return "Saving your changes"
    case .waiting: return "Waiting for your confirmation"
    case .success: return "Changes saved"
    case .attention: return "Something needs your attention"
    case .needsModel: return "Model setup needed"
    }
  }

  static func resolve(
    listening: Bool = false, searching: Bool = false, reading: Bool = false, thinking: Bool = false,
    replying: Bool = false, speaking: Bool = false, saving: Bool = false,
    waiting: Bool = false, feedback: Self? = nil, modelReady: Bool = true
  ) -> Self {
    if feedback == .attention { return .attention }
    if listening { return .listening }
    if searching { return .searching }
    if saving { return .saving }
    if reading { return .reading }
    if replying { return .replying }
    if thinking { return .thinking }
    if speaking { return .speaking }
    if waiting { return .waiting }
    if let feedback { return feedback }
    return modelReady ? .idle : .needsModel
  }

  fileprivate var symbol: String? {
    switch self {
    case .idle: return nil
    case .listening: return "waveform"
    case .searching: return "magnifyingglass"
    case .reading: return "doc.text"
    case .thinking: return "lightbulb"
    case .replying: return "pencil.tip"
    case .speaking: return "speaker.wave.2.fill"
    case .saving: return "tray.and.arrow.down.fill"
    case .waiting: return "questionmark"
    case .success: return "checkmark"
    case .attention: return "exclamationmark"
    case .needsModel: return "moon.fill"
    }
  }
}

/// A tiny loop spirit: ribbon curl, folded scarf, expressive eyes and little hands.
/// Canvas keeps the character sharp at any scale; no animation assets or network needed.
struct FiboCompanion: View {
  let state: FiboCompanionState
  var isActive = true
  var diameter: CGFloat = 42
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme
  @State private var animationStart = Date()
  @State private var waveStart = Date()

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 24, paused: reduceMotion || !isActive)) {
      timeline in
      Canvas { context, size in
        let moving = !reduceMotion && isActive
        let t = moving ? timeline.date.timeIntervalSince(animationStart) : 0
        let waveAge = timeline.date.timeIntervalSince(waveStart)
        draw(in: &context, size: size, time: t, moving: moving,
             greeting: moving && state == .idle && waveAge >= 0 && waveAge < 2.4)
      }
    }
    .frame(width: diameter, height: diameter)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Fibo companion")
    .accessibilityValue(state.description)
    .accessibilityAddTraits(.isImage)
    .accessibilityIdentifier("FiboCompanion")
    .onAppear { animationStart = Date(); waveStart = Date() }
    .onChange(of: isActive) { _, active in
      if active { animationStart = Date(); waveStart = Date() }
    }
    .onTapGesture { waveStart = Date() }
    .accessibilityAction(named: Text("Wave to Fibo")) { waveStart = Date() }
  }

  private func draw(in ctx: inout GraphicsContext, size: CGSize, time t: Double, moving: Bool,
                    greeting: Bool) {
    ctx.scaleBy(x: size.width / 48, y: size.height / 48)
    let violet = Color(red: 0.50, green: 0.24, blue: 0.96)
    let indigo = Color(red: 0.36, green: 0.35, blue: 0.98)
    let pale = Color(red: 0.83, green: 0.77, blue: 1)
    let ink = Color(red: 0.19, green: 0.12, blue: 0.42)
    let gradient = GraphicsContext.Shading.linearGradient(
      Gradient(colors: [indigo, violet]), startPoint: CGPoint(x: 10, y: 10),
      endPoint: CGPoint(x: 36, y: 39))
    // Short, playful idle vignettes separated by breathing room. Never play while working.
    let idlePhase = t.truncatingRemainder(dividingBy: 18)
    let playful = moving && state == .idle && !greeting
    let hopping = playful && idlePhase > 3 && idlePhase < 5
    let peeking = playful && idlePhase > 11 && idlePhase < 13
    let idleWave = playful && idlePhase > 15 && idlePhase < 16.8
    let curious = playful && idlePhase > 8 && idlePhase < 11
    let wink = playful && idlePhase > 14 && idlePhase < 14.45
    let energetic = state == .success || state == .speaking || greeting || hopping
    let hop = hopping ? abs(sin((idlePhase - 3) * .pi)) : 0
    let peek = peeking ? sin((idlePhase - 11) / 2 * .pi) : 0
    let bob = moving ? sin(t * (energetic ? 5 : 2.2)) * (energetic ? 1.6 : 0.65) - hop * 3 : 0
    let tilt: Double
    switch state {
    case .idle:
      tilt = greeting || idleWave ? sin(t * 5) * 5
        : (curious ? sin((idlePhase - 8) / 3 * .pi) * -9 : peek * 12)
    case .listening: tilt = -8 + (moving ? sin(t * 3) * 3 : 0)
    case .reading: tilt = moving ? sin(t * 1.5) * 4 : -3
    case .searching: tilt = moving ? sin(t * 2.4) * 9 : -5
    case .thinking: tilt = 7 + (moving ? sin(t * 1.8) * 3 : 0)
    case .waiting: tilt = moving ? sin(t * 1.6) * 4 : -4
    case .saving: tilt = moving ? sin(t * 6) * 3 : 0
    case .success: tilt = moving ? sin(t * 5) * 6 : -5
    case .attention: tilt = moving ? sin(t * 5) * 3 : 0
    default: tilt = 0
    }
    // Soft grounding shadow and a subtle, breathing halo.
    ctx.fill(
      Path(ellipseIn: CGRect(x: 15, y: 42, width: 19, height: 2.6)),
      with: .color(indigo.opacity(0.12)))
    let glow = state == .listening && moving ? 0.1 + (sin(t * 4) + 1) * 0.06 : 0.09
    ctx.fill(
      Path(ellipseIn: CGRect(x: 4, y: 4, width: 40, height: 40)), with: .color(indigo.opacity(glow))
    )
    var body = ctx
    body.translateBy(x: 24 + peek * 3, y: 26 + bob)
    body.rotate(by: .degrees(tilt))
    body.translateBy(x: -24, y: -26)
    // A soft squash on each celebratory hop gives her a springy, living silhouette.
    if moving && (state == .success || hopping) {
      let stretch = hopping ? hop * 0.06 : sin(t * 5) * 0.035
      body.translateBy(x: 24, y: 40)
      body.scaleBy(x: 1 - stretch, y: 1 + stretch)
      body.translateBy(x: -24, y: -40)
    }

    // Rounded body and little feet.
    body.fill(
      Path(roundedRect: CGRect(x: 12, y: 14, width: 25, height: 26), cornerRadius: 11),
      with: gradient)
    for x in [18.0, 28.0] {
      let kick = hopping ? sin((idlePhase - 3) * .pi * 2 + (x == 18 ? 0 : .pi)) * 1.5 : 0
      body.fill(Path(ellipseIn: CGRect(x: x, y: 38 + kick, width: 5, height: 4)), with: .color(violet))
    }
    // The asymmetric loop curl echoes the folded F in the app icon.
    var curl = Path()
    curl.move(to: CGPoint(x: 15, y: 18))
    curl.addCurve(
      to: CGPoint(x: 30, y: 10), control1: CGPoint(x: 10, y: 4), control2: CGPoint(x: 30, y: 3))
    curl.addCurve(
      to: CGPoint(x: 21, y: 14), control1: CGPoint(x: 34, y: 15), control2: CGPoint(x: 24, y: 17))
    body.stroke(curl, with: gradient, style: StrokeStyle(lineWidth: 4.2, lineCap: .round))
    // A pale folded ribbon wraps under her face.
    var scarf = Path()
    scarf.move(to: CGPoint(x: 13, y: 31))
    scarf.addCurve(
      to: CGPoint(x: 35, y: 33), control1: CGPoint(x: 24, y: 37), control2: CGPoint(x: 32, y: 28))
    body.stroke(
      scarf, with: .color(pale.opacity(0.9)), style: StrokeStyle(lineWidth: 3.6, lineCap: .round))
    var ribbon = body
    ribbon.translateBy(x: 17, y: 33)
    ribbon.rotate(by: .degrees(moving ? sin(t * 3) * (energetic ? 16 : 6) : 0))
    ribbon.fill(
      Path(roundedRect: CGRect(x: -2, y: 0, width: 4, height: 7), cornerRadius: 2),
      with: .color(pale))

    // Hands move for listening, reading, writing and saving.
    let waving = greeting || idleWave || state == .success
    let handLift = state == .listening || state == .waiting || state == .thinking ? -5.0 : 0
    let work = moving && [.reading, .replying, .saving].contains(state) ? sin(t * 6) * 1.8 : 0
    body.fill(Path(ellipseIn: CGRect(x: 8, y: 26 + work, width: 5, height: 7)), with: gradient)
    var rightHand = body
    rightHand.translateBy(x: state == .thinking ? 31 : 37,
                          y: waving ? 23 : 26 + handLift - work)
    rightHand.rotate(by: .degrees(waving ? -35 + sin(t * 12) * 28 : (state == .thinking ? 25 : 0)))
    rightHand.fill(Path(ellipseIn: CGRect(x: -1, y: waving ? -7 : 0, width: 5, height: 7)),
                   with: gradient)

    // Real working poses, rather than a generic spinner: a book, notepad or save tray.
    if state == .searching {
      let scan = moving ? sin(t * 2.4) * 4 : 0
      let lens = CGRect(x: 27 + scan, y: 24, width: 11, height: 11)
      body.fill(Path(ellipseIn: lens), with: .color(pale.opacity(0.65)))
      body.stroke(Path(ellipseIn: lens), with: .color(ink), lineWidth: 1.5)
      var handle = Path()
      handle.move(to: CGPoint(x: 35 + scan, y: 33))
      handle.addLine(to: CGPoint(x: 39 + scan, y: 39))
      body.stroke(handle, with: .color(ink), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
    } else if state == .reading {
      var book = Path()
      book.move(to: CGPoint(x: 24, y: 33))
      book.addQuadCurve(to: CGPoint(x: 11, y: 30), control: CGPoint(x: 17, y: 28))
      book.addLine(to: CGPoint(x: 11, y: 40))
      book.addQuadCurve(to: CGPoint(x: 24, y: 43), control: CGPoint(x: 18, y: 38))
      book.addQuadCurve(to: CGPoint(x: 37, y: 40), control: CGPoint(x: 30, y: 38))
      book.addLine(to: CGPoint(x: 37, y: 30))
      book.addQuadCurve(to: CGPoint(x: 24, y: 33), control: CGPoint(x: 30, y: 28))
      body.fill(book, with: .color(pale))
      body.stroke(book, with: .color(indigo), lineWidth: 0.8)
      var spine = Path()
      spine.move(to: CGPoint(x: 24, y: 33))
      spine.addLine(to: CGPoint(x: 24, y: 42))
      // A page turns as her eyes scan the text.
      let pageX = moving ? 24 + sin(t * 2.5) * 9 : 29
      spine.move(to: CGPoint(x: 24, y: 33))
      spine.addQuadCurve(to: CGPoint(x: pageX, y: 40), control: CGPoint(x: pageX, y: 30))
      body.stroke(spine, with: .color(indigo.opacity(0.65)), lineWidth: 0.9)
    } else if state == .replying || state == .saving {
      body.fill(Path(roundedRect: CGRect(x: 14, y: 32, width: 21, height: 12), cornerRadius: 2),
                with: .color(pale))
      var lines = Path()
      for y in [35.0, 38.0, 41.0] {
        lines.move(to: CGPoint(x: 17, y: y))
        lines.addLine(to: CGPoint(x: 29, y: y))
      }
      body.stroke(lines, with: .color(indigo.opacity(0.45)), lineWidth: 0.8)
      if state == .replying {
        let scribble = moving ? sin(t * 8) * 3 : 0
        var pencil = Path()
        pencil.move(to: CGPoint(x: 25 + scribble, y: 39))
        pencil.addLine(to: CGPoint(x: 33 + scribble, y: 28))
        body.stroke(pencil, with: .color(ink), style: StrokeStyle(lineWidth: 2, lineCap: .round))
      } else {
        let drop = moving ? (t * 1.5).truncatingRemainder(dividingBy: 1) * 6 : 3
        var arrow = Path()
        arrow.move(to: CGPoint(x: 25, y: 30 + drop))
        arrow.addLine(to: CGPoint(x: 25, y: 35 + drop))
        arrow.move(to: CGPoint(x: 22, y: 33 + drop))
        arrow.addLine(to: CGPoint(x: 25, y: 36 + drop))
        arrow.addLine(to: CGPoint(x: 28, y: 33 + drop))
        body.stroke(arrow, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
      }
    }

    let phase = t.truncatingRemainder(dividingBy: 4.6)
    let blink = moving && phase > 4.4
    let sleepy = state == .needsModel
    let happy = state == .success || greeting || hopping || idleWave
    let eyeHeight: Double = blink || happy ? 1.7 : (sleepy ? 3 : 6.4)
    let gazeX: Double =
      state == .reading && moving ? sin(t * 3) * 1.4
        : (state == .thinking ? 1.4 : (curious ? -0.8 : peek * 1.1))
    let gazeY: Double = state == .reading ? 1.0 : (state == .thinking ? -1 : 0)
    for x in [18.0, 27.0] {
      let eyeClosed = wink && x == 27
      let height = eyeClosed ? 1.7 : eyeHeight
      let eye = CGRect(x: x, y: 22 - height / 2, width: 4.8, height: height)
      body.fill(Path(roundedRect: eye, cornerRadius: 2.4), with: .color(.white))
      if !blink && !happy && !eyeClosed {
        body.fill(
          Path(
            ellipseIn: CGRect(
              x: x + 1.25 + gazeX, y: 20.6 + gazeY, width: 2.1, height: min(3.2, eyeHeight))),
          with: .color(ink))
      }
    }
    for x in [15.5, 31.0] {
      body.fill(Path(ellipseIn: CGRect(x: x, y: 25, width: 3.2, height: 1.8)),
                with: .color(Color.pink.opacity(happy || wink ? 0.55 : 0.22)))
    }
    if moving && state == .success {
      // Two tiny celebratory sparkles, only after an actual successful save.
      for (x, y, offset) in [(7.0, 13.0, 0.0), (41.0, 8.0, 1.4)] {
        let radius = 1.4 + (sin(t * 5 + offset) + 1) * 0.7
        var sparkle = Path()
        sparkle.move(to: CGPoint(x: x - radius, y: y))
        sparkle.addLine(to: CGPoint(x: x + radius, y: y))
        sparkle.move(to: CGPoint(x: x, y: y - radius))
        sparkle.addLine(to: CGPoint(x: x, y: y + radius))
        ctx.stroke(sparkle, with: .color(indigo), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
      }
    }
    // Tiny lashes and a smile give her a consistent, friendly expression.
    var lashes = Path()
    lashes.move(to: CGPoint(x: 18, y: 19))
    lashes.addLine(to: CGPoint(x: 16.5, y: 18))
    lashes.move(to: CGPoint(x: 31.5, y: 19))
    lashes.addLine(to: CGPoint(x: 33, y: 18))
    body.stroke(
      lashes, with: .color(ink.opacity(0.75)), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
    if state == .speaking {
      let height = moving ? 2.2 + (sin(t * 11) + 1) * 1.4 : 3
      body.fill(Path(ellipseIn: CGRect(x: 22, y: 26, width: 5, height: height)), with: .color(ink))
    } else {
      var mouth = Path()
      mouth.move(to: CGPoint(x: 21, y: state == .attention ? 28.5 : 26.7))
      mouth.addQuadCurve(
        to: CGPoint(x: 28, y: state == .attention ? 28.5 : 26.7),
        control: CGPoint(x: 24.5, y: state == .attention ? 25 : (happy ? 32 : 30)))
      body.stroke(mouth, with: .color(ink), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
    }
    if state == .thinking {
      var orbit = ctx
      orbit.translateBy(x: 24, y: 24)
      orbit.rotate(by: .radians(moving ? t * 0.8 : 0))
      orbit.translateBy(x: -24, y: -24)
      orbit.stroke(
        Path(ellipseIn: CGRect(x: 4, y: 5, width: 39, height: 36)),
        with: .color(indigo.opacity(0.45)),
        style: StrokeStyle(lineWidth: 1.1, dash: [2, 6]))
    }
    if let symbol = state.symbol {
      let badgeColor: Color = state == .success ? .green : (state == .attention ? .orange : indigo)
      ctx.fill(
        Path(ellipseIn: CGRect(x: 32, y: 32, width: 14, height: 14)),
        with: .color(colorScheme == .dark ? Color(white: 0.16) : .white))
      ctx.draw(
        Text(Image(systemName: symbol)).font(.system(size: 8.5, weight: .bold)).foregroundColor(
          badgeColor), at: CGPoint(x: 39, y: 39))
    }
  }
}
