import SwiftUI

/// The painted arm shares the original portrait's shoulder; only the limb moves.
struct AvatarLimbGesture {
  private enum Motion { case wave, ponder, present, cheer }

  private let motion: Motion
  private let age: Double
  private let lift: Double

  init?(state: FiboCompanionState, activityAge: Double, waveAge: Double?) {
    if let waveAge {
      motion = .wave
      age = waveAge
    } else {
      age = activityAge
      switch state {
      case .thinking, .waiting: motion = .ponder
      case .speaking, .replying: motion = .present
      case .success: motion = .cheer
      default: return nil
      }
    }
    let timing: (raise: Double, lower: Double, end: Double) = switch motion {
    case .wave: (0.32, 1.16, 1.66)
    case .ponder: (0.44, 1.42, 1.92)
    case .present: (0.42, 0.84, 1.34)
    case .cheer: (0.32, 0.84, 1.42)
    }
    guard age > 0, age < timing.end else { return nil }
    lift = Self.ease(age / timing.raise)
      * (1 - Self.ease((age - timing.lower) / (timing.end - timing.lower)))
  }

  private static func ease(_ phase: Double) -> Double {
    let t = min(1, max(0, phase))
    return t * t * (3 - 2 * t)
  }

  private var wristRock: Double {
    guard motion == .wave else { return 0 }
    // Begin the wave after the elbow lifts. The shoulder stays pinned throughout.
    let phase = min(1, max(0, (age - 0.30) / 0.83))
    return sin(phase * 4 * .pi) * sin(phase * .pi) * 12
  }

  @ViewBuilder
  func layer(for style: FiboAvatarStyle, diameter: CGFloat) -> some View {
    if let art = LimbArtwork(style: style) {
      let scale = diameter / 48
      let width = art.size.width * scale
      let height = art.size.height * scale
      let raisedAngle: Double = switch motion {
      case .wave: 12
      case .ponder: 32
      case .present: -16
      case .cheer: 8
      }
      let armAngle = -42 * (1 - lift) + raisedAngle * lift
      let flex = wristRock

      ZStack {
        Image(art.asset)
          .resizable()
          .frame(width: width, height: height)
          .distortionEffect(
            ShaderLibrary.fiboPaintedWrist(.float2(width * art.wrist.x, height * art.wrist.y),
                                           .float(height), .float(flex * .pi / 180)),
            maxSampleOffset: CGSize(width: width * 0.18, height: height * 0.10),
            isEnabled: flex != 0
          )
          .mask {
            // Feather only the far end of the sleeve/fur into the portrait's shoulder.
            LinearGradient(stops: [.init(color: .white, location: art.anchor.x - 0.13),
                                   .init(color: .clear, location: 0.99)],
                           startPoint: .leading, endPoint: .trailing)
          }
          .rotationEffect(.degrees(armAngle), anchor: art.anchor)
          .position(x: art.shoulder.x * scale + (0.5 - art.anchor.x) * width,
                    y: art.shoulder.y * scale + (0.5 - art.anchor.y) * height)
          .opacity(Self.ease((lift - 0.17) / 0.52))

        if motion == .cheer {
          Canvas { context, _ in
            var context = context
            context.scaleBy(x: scale, y: scale)
            drawGlints(in: context)
          }
        }
      }
      .frame(width: diameter, height: diameter)
      .mask { Circle().inset(by: scale) }
      .drawingGroup()
      .allowsHitTesting(false)
      .accessibilityHidden(true)
    }
  }

  private func drawGlints(in context: GraphicsContext) {
    let glints = [(CGPoint(x: 10.8, y: 16.8), 0.28), (CGPoint(x: 15.4, y: 13.4), 0.37)]
    for (center, delay) in glints {
      let phase = min(1, max(0, (age - delay) / 0.57))
      let radius = sin(phase * .pi) * 2.0
      guard radius > 0.1 else { continue }
      let glint = Path { path in
        path.move(to: CGPoint(x: center.x, y: center.y - radius))
        path.addLine(to: CGPoint(x: center.x, y: center.y + radius))
        path.move(to: CGPoint(x: center.x - radius * 0.65, y: center.y))
        path.addLine(to: CGPoint(x: center.x + radius * 0.65, y: center.y))
      }
      context.stroke(glint, with: .color(Color(red: 0.94, green: 0.83, blue: 0.63)),
                     style: StrokeStyle(lineWidth: 0.8, lineCap: .round))
    }
  }
}

private struct LimbArtwork {
  let asset: String
  /// Size and shoulder placement in the portrait's 48-point design space.
  let size: CGSize
  let shoulder: CGPoint
  /// Shoulder and wrist pivots in the sprite's own normalized coordinates.
  let anchor: UnitPoint
  let wrist: UnitPoint

  init?(style: FiboAvatarStyle) {
    return nil
  }
}
