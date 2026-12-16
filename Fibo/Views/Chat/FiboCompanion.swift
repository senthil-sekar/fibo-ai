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

  var symbol: String? {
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

/// Selectable visual styles for the Fibo companion avatar.
enum FiboAvatarStyle: String, CaseIterable, Identifiable, Sendable {
  case loopSpirit
  case spirit
  case kitsune
  case nano
  case sage
  case sprout
  case drift
  case ember

  static let storageKey = "companionAvatarStyle"

  var id: String { rawValue }

  var title: String {
    switch self {
    case .loopSpirit: "Loop Spirit"
    case .spirit: "Spirit"
    case .kitsune: "Kitsune"
    case .nano: "Nano"
    case .sage: "Sage"
    case .sprout: "Sprout"
    case .drift: "Drift"
    case .ember: "Ember"
    }
  }

  var subtitle: String {
    switch self {
    case .loopSpirit: "Original animated vector spirit"
    case .spirit: "Anime companion with Fibonacci scarf"
    case .kitsune: "Indigo guardian fox with spiral emblem"
    case .nano: "Chibi visor bot with violet halo"
    case .sage: "Geometric indigo origami owl"
    case .sprout: "Mint-green seedling"
    case .drift: "Lavender jellyfish"
    case .ember: "Coral hatchling dragon"
    }
  }

  var assetName: String? {
    switch self {
    case .loopSpirit, .sprout, .drift, .ember: nil
    case .spirit: "FiboAvatarSpirit"
    case .kitsune: "FiboAvatarKitsune"
    case .nano: "FiboAvatarNano"
    case .sage: "FiboAvatarSage"
    }
  }

  fileprivate var creature: FiboCreature.Kind? {
    switch self {
    case .sprout: .sprout
    case .drift: .drift
    case .ember: .ember
    default: nil
    }
  }

  fileprivate var portraitRig: AvatarPortraitRig? {
    switch self {
    case .loopSpirit, .sprout, .drift, .ember:
      nil
    case .spirit:
      // Head nod, followed by the loose end of the scarf.
      .init(zoom: 1.04, eyes: SIMD4(0.42, 0.476, 0.58, 0.476), eyeRadius: SIMD2(0.073, 0.039),
            first: .init(centerX: 0.49, centerY: 0.36, radiusX: 0.35, radiusY: 0.39, travel: SIMD2(0.009, 0.046)),
            second: .init(centerX: 0.61, centerY: 0.81, radiusX: 0.14, radiusY: 0.18, travel: SIMD2(0.04, 0.009)))
    case .kitsune:
      .init(zoom: 1, eyes: SIMD4(0.385, 0.548, 0.615, 0.548), eyeRadius: SIMD2(0.084, 0.042),
            first: .init(centerX: 0.235, centerY: 0.175, radiusX: 0.15, radiusY: 0.18, travel: SIMD2(-0.062, -0.02)),
            second: .init(centerX: 0.765, centerY: 0.175, radiusX: 0.15, radiusY: 0.18, travel: SIMD2(0.062, -0.02)))
    case .nano:
      .init(zoom: 1.08, eyes: SIMD4(0.387, 0.54, 0.61, 0.54), eyeRadius: SIMD2(0.087, 0.032),
            first: .init(centerX: 0.5, centerY: 0.195, radiusX: 0.28, radiusY: 0.12, travel: SIMD2(0, -0.042)),
            second: .init(centerX: 0.5, centerY: 0.78, radiusX: 0.29, radiusY: 0.16, travel: SIMD2(0, 0)))
    case .sage:
      .init(zoom: 1.24, eyes: SIMD4(0.405, 0.401, 0.595, 0.401), eyeRadius: SIMD2(0.051, 0.032),
            first: .init(centerX: 0.28, centerY: 0.65, radiusX: 0.14, radiusY: 0.2, travel: SIMD2(-0.065, -0.044)),
            second: .init(centerX: 0.72, centerY: 0.65, radiusX: 0.14, radiusY: 0.2, travel: SIMD2(0.065, -0.044)))
    }
  }

  static func resolve(_ rawValue: String?) -> FiboAvatarStyle {
    guard let rawValue, let style = FiboAvatarStyle(rawValue: rawValue) else {
      return .loopSpirit
    }
    return style
  }
}

/// A tiny loop spirit: ribbon curl, folded scarf, expressive eyes and little hands.
/// Canvas keeps the character sharp at any scale; no animation assets or network needed.
struct FiboCompanion: View {
  let state: FiboCompanionState
  var isActive = true
  var diameter: CGFloat = 42
  var interactive = true
  var allowsStylePicker = true
  var accessibilityIdentifier: String? = "FiboCompanion"
  var styleOverride: FiboAvatarStyle?
  @AppStorage(FiboAvatarStyle.storageKey) private var avatarStyleRaw = FiboAvatarStyle.loopSpirit.rawValue
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.scenePhase) private var scenePhase
  @State private var animationStart = Date()
  @State private var waveStart = Date()
  @State private var activityStart = Date()
  @State private var showingAvatarPicker = false

  private var avatarStyle: FiboAvatarStyle {
    styleOverride ?? FiboAvatarStyle.resolve(avatarStyleRaw)
  }

  var body: some View {
    let moving = !reduceMotion && isActive && scenePhase == .active
    let companion = TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !moving)) {
      timeline in
      let t = moving ? timeline.date.timeIntervalSince(animationStart) : 0
      let waveAge = timeline.date.timeIntervalSince(waveStart)
      let greeting = moving && state == .idle && waveAge >= 0 && waveAge < 2.4
      let idleGreetingAge = (t - 13).truncatingRemainder(dividingBy: 23)
      let canGreet = moving && (state == .idle || state == .needsModel)
      let greetingAge: Double? = if canGreet && (0..<2.4).contains(waveAge) {
        waveAge
      } else if moving && state == .idle && t >= 13 && (0..<2.4).contains(idleGreetingAge) {
        idleGreetingAge
      } else {
        nil
      }
      let activityAge = timeline.date.timeIntervalSince(activityStart)
      if let kind = avatarStyle.creature {
        FiboCreature(kind: kind, state: state, time: t, activityAge: activityAge,
                     greetingAge: greetingAge, moving: moving)
      } else if let assetName = avatarStyle.assetName, let rig = avatarStyle.portraitRig {
        illustratedAvatar(assetName: assetName, rig: rig, time: t, activityAge: activityAge,
                          moving: moving, waveAge: greetingAge)
      } else {
        Canvas { context, size in
          draw(in: &context, size: size, time: t, moving: moving, greeting: greeting)
        }
      }
    }
    .frame(width: diameter, height: diameter)
    .onAppear { animationStart = Date(); waveStart = Date() }
    .onChange(of: isActive) { _, active in
      if active { animationStart = Date(); waveStart = Date() }
    }
    .onChange(of: avatarStyle) { _, _ in
      animationStart = Date()
      waveStart = Date()
    }
    .onChange(of: state) { _, _ in activityStart = Date() }

    if interactive {
      companion
        .contentShape(Circle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Fibo companion")
        .accessibilityValue(state.description)
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier(accessibilityIdentifier ?? "")
        .onTapGesture { waveStart = Date() }
        .accessibilityAction(named: Text(avatarStyle == .loopSpirit ? "Wave to Fibo" : "Greet Fibo")) { waveStart = Date() }
        .modifier(AvatarPickerGesture(enabled: allowsStylePicker) { showingAvatarPicker = true })
        .sheet(isPresented: $showingAvatarPicker) {
          NavigationStack {
            AvatarStyleSettingsView()
              .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                  Button("Done") { showingAvatarPicker = false }
                }
              }
          }
        }
    } else {
      companion
        .accessibilityHidden(true)
    }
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

  @ViewBuilder
  private func illustratedAvatar(
    assetName: String,
    rig: AvatarPortraitRig,
    time t: TimeInterval,
    activityAge: TimeInterval,
    moving: Bool,
    waveAge: TimeInterval?
  ) -> some View {
    let scale = diameter / 44
    let greeting = waveAge != nil
    let isOrbiting = state == .thinking || state == .searching
    let isVoiceActive = state == .listening || state == .speaking
    let pose = moving ? rig.pose(for: state, time: t, activityAge: activityAge, waveAge: waveAge) : .neutral
    let ringColor: Color = switch state {
    case .success: .green
    case .attention: .orange
    case .needsModel: .secondary
    default: Color(red: 0.42, green: 0.39, blue: 0.96)
    }
    let imageSize = diameter * 0.88

    ZStack {
      Circle()
        .fill(
          RadialGradient(
            colors: [
              ringColor.opacity(moving ? (isVoiceActive || isOrbiting || greeting ? 0.38 : 0.24) : 0.16),
              ringColor.opacity(0.02),
            ],
            center: .center,
            startRadius: imageSize * 0.32,
            endRadius: diameter * 0.56
          )
        )
        .frame(width: diameter * 1.06, height: diameter * 1.06)

      if isVoiceActive && moving {
        let wave = (t * 1.4).truncatingRemainder(dividingBy: 1.0)
        Circle()
          .stroke(ringColor.opacity((1 - wave) * 0.55), lineWidth: max(1.2, 1.8 * scale))
          .frame(width: imageSize * (1.0 + 0.22 * wave), height: imageSize * (1.0 + 0.22 * wave))
      }

      if isOrbiting {
        Circle()
          .trim(from: 0.08, to: 0.72)
          .stroke(
            ringColor.opacity(0.85),
            style: StrokeStyle(
              lineWidth: max(1.5, 2.0 * scale),
              lineCap: .round,
              dash: [4 * scale, 4 * scale]
            )
          )
          .frame(width: imageSize + 5 * scale, height: imageSize + 5 * scale)
          .rotationEffect(.degrees(moving ? t * 145 : 0))
      }

      Image(assetName)
        .resizable()
        .scaledToFill()
        .frame(width: imageSize, height: imageSize)
        .distortionEffect(rig.shader(size: imageSize, pose: pose),
                          maxSampleOffset: CGSize(width: imageSize * 0.16, height: imageSize * 0.18),
                          isEnabled: moving && pose != .neutral)
        .scaleEffect(rig.zoom)
        .saturation(state == .needsModel ? 0.8 : 1)
        .mask { Circle() }
        .overlay(
          Circle()
            .strokeBorder(
              LinearGradient(
                colors: [ringColor.opacity(0.75), Color.purple.opacity(0.45)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
              ),
              lineWidth: max(1.2, 1.6 * scale)
            )
        )
        // Flatten the masked artwork so the Mac compositor only sees the round portrait.
        .drawingGroup()

      if moving, let gesture = AvatarLimbGesture(state: state, activityAge: activityAge, waveAge: waveAge) {
        gesture.layer(for: avatarStyle, diameter: imageSize)
      }

      if let symbol = state.symbol {
        let badgeSize = 14 * scale
        let badgeColor: Color = state == .success ? .green : (state == .attention ? .orange : ringColor)
        Circle()
          .fill(colorScheme == .dark ? Color(white: 0.16) : .white)
          .frame(width: badgeSize, height: badgeSize)
          .overlay(
            Image(systemName: symbol)
              .font(.system(size: 8.5 * scale, weight: .bold))
              .foregroundStyle(badgeColor)
          )
          .shadow(color: .black.opacity(0.15), radius: 1.5 * scale, y: 0.5 * scale)
          .offset(x: 15 * scale, y: 15 * scale)
      }
    }
    .frame(width: diameter, height: diameter)
  }

}

private struct AvatarPortraitRig {
  struct Joint {
    let centerX: Float
    let centerY: Float
    let radiusX: Float
    let radiusY: Float
    let travel: SIMD2<Float>

    var region: Shader.Argument { .float4(centerX, centerY, radiusX, radiusY) }
  }

  struct Pose: Equatable {
    var blink: Float = 0
    var first: Float = 0
    var second: Float = 0

    static let neutral = Pose()
  }

  let zoom: CGFloat
  let eyes: SIMD4<Float>
  let eyeRadius: SIMD2<Float>
  let first: Joint
  let second: Joint

  func shader(size: CGFloat, pose: Pose) -> Shader {
    let a = first.travel * pose.first
    let b = second.travel * pose.second
    return ShaderLibrary.fiboPortraitGesture(
      .float(size), .float4(eyes.x, eyes.y, eyes.z, eyes.w), .float2(eyeRadius.x, eyeRadius.y),
      .float(pose.blink), first.region, second.region, .float4(a.x, a.y, b.x, b.y))
  }

  func pose(for state: FiboCompanionState, time: Double, activityAge: Double, waveAge: Double?) -> Pose {
    let blink = beat(time.truncatingRemainder(dividingBy: 5.4) - 2.7, in: 0.08, hold: 0.025, out: 0.16)
    if let waveAge {
      return Pose(blink: max(blink, beat(waveAge - 0.34, in: 0.09, hold: 0.05, out: 0.18)),
                  first: beat(waveAge, in: 0.4, hold: 0.10, out: 0.65),
                  second: beat(waveAge - 0.16, in: 0.35, hold: 0.08, out: 0.65))
    }

    switch state {
    case .idle, .needsModel, .attention:
      return Pose(blink: blink)
    case .listening, .thinking, .searching:
      return Pose(blink: blink,
                  first: beat(activityAge, in: 0.32, hold: 0.36, out: 0.6) * 0.68,
                  second: beat(activityAge - 0.14, in: 0.32, hold: 0.36, out: 0.6) * 0.46)
    case .reading, .waiting, .speaking, .replying, .saving:
      return Pose(blink: blink, first: beat(activityAge, in: 0.42, hold: 0.08, out: 0.48) * 0.41)
    case .success:
      return Pose(blink: max(blink, beat(activityAge - 0.30, in: 0.10, hold: 0.09, out: 0.18)),
                  first: beat(activityAge, in: 0.31, hold: 0.17, out: 0.63),
                  second: beat(activityAge - 0.08, in: 0.31, hold: 0.17, out: 0.63))
    }
  }

  // Gesture timing includes a rest before any next pose rather than rocking continuously.
  private func beat(_ time: Double, in attack: Double, hold: Double, out release: Double) -> Float {
    func eased(_ value: Double) -> Float {
      let u = min(max(value, 0), 1)
      return Float(u * u * (3 - 2 * u))
    }
    return time < attack ? eased(time / attack) : 1 - eased((time - attack - hold) / release)
  }
}

private struct AvatarPickerGesture: ViewModifier {
  let enabled: Bool
  let open: () -> Void

  func body(content: Content) -> some View {
    if enabled {
      content
        .onLongPressGesture(minimumDuration: 0.45, perform: open)
        .accessibilityAction(named: Text("Choose avatar style"), open)
    } else {
      content
    }
  }
}

/// Compact preview thumbnail for selecting a Fibo avatar style.
struct FiboAvatarThumbnail: View {
  let style: FiboAvatarStyle
  var diameter: CGFloat = 40

  var body: some View {
    Group {
      if let assetName = style.assetName, let rig = style.portraitRig {
        Image(assetName)
          .resizable()
          .scaledToFill()
          .frame(width: diameter, height: diameter)
          .scaleEffect(rig.zoom)
          .clipShape(Circle())
          .overlay(
            Circle().stroke(Color.indigo.opacity(0.35), lineWidth: 1)
          )
      } else {
        FiboCompanion(state: .idle, isActive: false, diameter: diameter, interactive: false, styleOverride: style)
      }
    }
    .frame(width: diameter, height: diameter)
    .accessibilityHidden(true)
  }
}

/// Settings screen for previewing and choosing the active Fibo companion avatar.
struct AvatarStyleSettingsView: View {
  @AppStorage(FiboAvatarStyle.storageKey) private var avatarStyleRaw = FiboAvatarStyle.loopSpirit.rawValue
  @State private var previewState = FiboCompanionState.idle

  private var selectedStyle: FiboAvatarStyle {
    FiboAvatarStyle.resolve(avatarStyleRaw)
  }

  var body: some View {
    Form {
      Section {
        VStack(spacing: 10) {
          FiboCompanion(
            state: previewState,
            isActive: true,
            diameter: 88,
            allowsStylePicker: false,
            accessibilityIdentifier: "AvatarStylePreview")
          Text(selectedStyle.title)
            .font(.headline)
          Text(previewState == .idle ? "Tap Fibo to say hello." : previewState.description)
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
          Picker("Preview motion", selection: $previewState) {
            Text("Idle").tag(FiboCompanionState.idle)
            Text("Listening").tag(FiboCompanionState.listening)
            Text("Thinking").tag(FiboCompanionState.thinking)
            Text("Success").tag(FiboCompanionState.success)
          }
          .pickerStyle(.segmented)
          .accessibilityIdentifier("AvatarMotionPicker")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
      }

      Section {
        ForEach(FiboAvatarStyle.allCases) { style in
          Button {
            avatarStyleRaw = style.rawValue
          } label: {
            HStack(spacing: 12) {
              FiboAvatarThumbnail(style: style, diameter: 44)
              VStack(alignment: .leading, spacing: 2) {
                Text(style.title)
                  .font(.body.weight(.medium))
                  .foregroundStyle(.primary)
                Text(style.subtitle)
                  .font(.caption)
                  .foregroundStyle(.secondary)
              }
              Spacer()
              if style == selectedStyle {
                Image(systemName: "checkmark.circle.fill")
                  .foregroundStyle(.tint)
                  .accessibilityLabel("Selected")
              }
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("AvatarStyleRow_\(style.rawValue)")
        }
      } header: {
        Text("Companion Style")
      } footer: {
        Text("You can also long-press the Fibo avatar in Chat to switch styles anytime.")
      }
    }
    .navigationTitle("Fibo Avatar")
    .navigationBarTitleDisplayMode(.inline)
  }
}

/// Settings list row displaying the active Fibo avatar thumbnail and name.
struct AvatarSettingsRow: View {
  @AppStorage(FiboAvatarStyle.storageKey) private var avatarStyleRaw = FiboAvatarStyle.loopSpirit.rawValue

  private var selectedStyle: FiboAvatarStyle {
    FiboAvatarStyle.resolve(avatarStyleRaw)
  }

  var body: some View {
    HStack(spacing: 10) {
      Text("Fibo Avatar")
      Spacer()
      Text(selectedStyle.title)
        .foregroundStyle(.secondary)
      FiboAvatarThumbnail(style: selectedStyle, diameter: 26)
    }
    .accessibilityElement(children: .combine)
  }
}
