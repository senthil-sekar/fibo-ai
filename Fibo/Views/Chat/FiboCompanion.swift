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
  case drift
  case spirit
  case kitsune
  case nano
  case sage
  case sprout
  case ember

  static let storageKey = "companionAvatarStyle"
  static let defaultStyle: Self = .drift

  var id: String { rawValue }

  var title: String {
    switch self {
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
    case .spirit: "Anime companion with Fibonacci scarf"
    case .kitsune: "Indigo guardian fox with spiral emblem"
    case .nano: "Chibi visor bot with violet halo"
    case .sage: "Geometric indigo origami owl"
    case .sprout: "Mint-green seedling"
    case .drift: "Lavender jellyfish"
    case .ember: "Coral hatchling dragon"
    }
  }

  var matchingPalette: FiboPalette {
    switch self {
    case .drift, .spirit: .violet
    case .kitsune, .sage: .indigo
    case .nano: .sky
    case .sprout: .forest
    case .ember: .amber
    }
  }

  var assetName: String? {
    switch self {
    case .sprout, .drift, .ember: nil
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
    case .sprout, .drift, .ember:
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
      return defaultStyle
    }
    return style
  }
}

/// Renders the selected companion and reflects Fibo's activity using on-device animation.
struct FiboCompanion: View {
  let state: FiboCompanionState
  var isActive = true
  var diameter: CGFloat = 42
  var interactive = true
  var allowsStylePicker = true
  var accessibilityIdentifier: String? = "FiboCompanion"
  var styleOverride: FiboAvatarStyle?
  @AppStorage(FiboAvatarStyle.storageKey) private var avatarStyleRaw = FiboAvatarStyle.defaultStyle.rawValue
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
        .accessibilityAction(named: Text("Greet Fibo")) { waveStart = Date() }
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
  @AppStorage(FiboAvatarStyle.storageKey) private var avatarStyleRaw = FiboAvatarStyle.defaultStyle.rawValue
  @AppStorage(FiboPalette.storageKey) private var palette = FiboPalette.defaultPalette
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
            palette = style.matchingPalette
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
        Text("Choosing an avatar applies its matching palette. You can change the palette in Appearance.")
      }
    }
    .navigationTitle("Fibo Avatar")
    .navigationBarTitleDisplayMode(.inline)
  }
}

/// Settings list row displaying the active Fibo avatar thumbnail and name.
struct AvatarSettingsRow: View {
  @AppStorage(FiboAvatarStyle.storageKey) private var avatarStyleRaw = FiboAvatarStyle.defaultStyle.rawValue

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
