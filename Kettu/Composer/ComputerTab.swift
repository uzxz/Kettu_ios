import KettuKit
import SwiftUI

/// The tab on the composer's upper edge while the session's agent uses an app on the computer:
/// fox orange with Stop, or ink with Hand back once the user took the app over at the computer.
/// The phone shows no live view of it, so it offers no Take over.
struct ComputerTab: View {
  let model: SessionModel
  let agentId: String
  let computer: ComputerUse
  @State private var busy = false

  private static let foxTop = Color(hex: 0xFF7A3D)

  var body: some View {
    WithPerceptionTracking {
      let held = computer.heldByYou
      let agent = model.host.harnessName(agentId)
      let app = Text(verbatim: computer.app ?? "").fontWeight(.semibold)
      HStack(spacing: 9) {
        Image(icon: .browser)
          .font(Typography.icon(15))
          .foregroundStyle(held ? Palette.ink : Palette.fox)
          .frame(width: Typography.iconSpace(22), height: Typography.iconSpace(22))
          .background(held ? Palette.onFill : .white, in: RoundedRectangle(cornerRadius: 5.5, style: .continuous))
        Group {
          if held {
            VStack(alignment: .leading, spacing: 0) {
              Text("You took over \(Text(verbatim: computer.app ?? ""))").font(.system(size: 14.5, weight: .semibold))
              Text("\(agent) is waiting").font(.system(size: 12)).opacity(0.7)
            }
          } else if computer.action == "read" {
            Text("\(agent) is looking at \(app)").font(.system(size: 14.5))
          } else {
            Text("\(agent) is using \(app)").font(.system(size: 14.5))
          }
        }
        .lineLimit(1)
        Spacer(minLength: 4)
        Button(action: act) {
          HStack(spacing: 5) {
            if busy {
              ProgressView().controlSize(.mini)
            } else {
              Image(icon: held ? .undo : .stop)
                .font(Typography.icon(held ? 14 : 13))
            }
            Text(held ? "Hand back" : "Stop").font(.system(size: 14, weight: .semibold)).fixedSize()
          }
          .foregroundStyle(held ? Palette.ink : Palette.fox)
          .padding(.horizontal, 12)
          .frame(height: 30)
          .background(held ? Palette.onFill : .white, in: Capsule())
          .contentShape(Capsule().inset(by: -6))
        }
        .buttonStyle(.plain)
        .disabled(busy || !model.host.state.isConnected)
      }
      .foregroundStyle(held ? Palette.onFill : .white)
      .padding(.leading, 12)
      .padding(.trailing, 6)
      .frame(height: 44)
      .padding(.bottom, 4)
      .background {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 18, topTrailingRadius: 18, style: .continuous)
        if held {
          shape.fill(Palette.inkFill)
        } else {
          shape.fill(LinearGradient(colors: [Self.foxTop, Palette.fox], startPoint: .top, endPoint: .bottom))
        }
      }
      .padding(.horizontal, 18)
      .padding(.bottom, -4)
      .accessibilityElement(children: .contain)
    }
  }

  private func act() {
    busy = true
    Task {
      defer { busy = false }
      do {
        if computer.heldByYou {
          try await model.host.client.handBackComputer(model.id)
        } else {
          try await model.host.client.stopComputer(model.id)
        }
      } catch {
        model.fail(error)
      }
    }
  }
}
