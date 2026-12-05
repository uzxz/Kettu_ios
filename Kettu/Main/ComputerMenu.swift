import KettuKit
import SwiftUI

/// The computer menu's state: open or not, where the pill is, and the row under a finger that
/// slid onto the card from the pill. A tap on the pill opens the menu; a press that slides onto a
/// row chooses it on release, as a system menu does.
@Perceptible
final class ComputerMenu {
  enum Row: Hashable {
    case all, host(String), manage, add
  }

  private(set) var state = ComputerMenuState()
  /// The pill's frame in the window; the card hangs under it.
  var anchor: CGRect = .zero
  var pressed: Row?
  /// Each row's frame in the window, for the slide from the pill.
  @PerceptionIgnored var frames: [Row: CGRect] = [:]

  var open: Bool { state.isOpen }
  var blocksBackground: Bool { state.blocksBackground }

  func row(at point: CGPoint) -> Row? {
    frames.first { $0.value.contains(point) }?.key
  }

  func beginPillPress() -> Bool {
    withAnimation(.kettuSnappy) {
      state.beginPillPress()
    }
  }

  func endPillPress(sliding: Bool, wasOpen: Bool) {
    pressed = nil
    withAnimation(.kettuSnappy) {
      _ = state.endPillPress(sliding: sliding, pickedRow: false, wasOpen: wasOpen)
    }
  }

  func cancelPillPress() {
    pressed = nil
    state.cancelPillPress()
  }

  func toggle() {
    pressed = nil
    withAnimation(.kettuSnappy) {
      _ = state.toggle()
    }
  }

  func close(animated: Bool = true) {
    pressed = nil
    guard state.isOpen || state.isTrackingPill else { return }
    if animated {
      withAnimation(.kettuSnappy) { _ = state.dismiss() }
    } else {
      _ = state.dismiss()
    }
  }

  func pick(_ row: Row, in app: AppModel) {
    pressed = nil
    withAnimation(.kettuSnappy) {
      _ = state.dismiss()
      switch row {
      case .all: app.hostFilter = nil
      case .host(let id): app.hostFilter = id
      case .manage, .add: break
      }
    }
    switch row {
    case .manage: app.open(.hosts)
    case .add: app.open(.addComputer)
    case .all, .host: break
    }
  }
}

/// The open computer menu over the whole window, the tab bar included: a dimmed page that closes
/// it on a tap, and the card under the pill.
struct ComputerMenuLayer: View {
  @Environment(\.appModel) private var app
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    WithPerceptionTracking {
      let menu = app.computerMenu
      GeometryReader { geometry in
        let topOffset =
          (GeometrySafety.isValidRect(menu.anchor) ? GeometrySafety.nonNegativeFinite(menu.anchor.maxY) : 0) + 6
        let maxHeight = FloatingMenuLayout.maxHeightBelow(
          containerHeight: geometry.size.height,
          topOffset: topOffset,
          bottomInset: geometry.safeAreaInsets.bottom
        )
        ZStack(alignment: .topLeading) {
          if menu.open {
            Color.black.opacity(scheme == .dark ? 0.4 : 0.12)
              .contentShape(Rectangle())
              .onTapGesture { menu.close() }
              .simultaneousGesture(
                DragGesture(minimumDistance: 6).onChanged { _ in menu.close() }
              )
              .accessibilityHidden(true)
              .transition(.opacity)
            ComputerMenuCard(maxHeight: maxHeight)
              .frame(maxWidth: 420)
              .padding(.top, topOffset)
              .padding(.horizontal, 16)
              .transition(.scale(scale: 0.92, anchor: .topLeading).combined(with: .opacity))
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
      .ignoresSafeArea()
      .allowsHitTesting(menu.open)
    }
  }
}

/// The card (`.a-card`): All computers, each computer with its logo on a tile, its connection and
/// what runs and waits there, the check at the chosen row's end; Manage and Add a computer below.
private struct ComputerMenuCard: View {
  let maxHeight: CGFloat
  @Environment(\.appModel) private var app
  private static let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)

  init(maxHeight: CGFloat) {
    self.maxHeight = maxHeight
  }

  var body: some View {
    WithPerceptionTracking {
      let menu = app.computerMenu
      let pinFooter = FloatingMenuLayout.keepsPinnedChrome(
        cardMaxHeight: maxHeight,
        fixedChromeHeight: 62
      )
      let selectedID = app.hostFilter ?? ""
      MenuMaxHeightCapLayout(maxHeight: maxHeight) {
        VStack(spacing: 0) {
          if pinFooter {
            MenuAdaptiveScroll(scrollToID: selectedID) { hostRows }
            footerRows
          } else {
            MenuAdaptiveScroll(scrollToID: selectedID) {
              hostRows
              footerRows
            }
          }
        }
        .padding(6)
      }
      .background(Palette.raised, in: Self.shape)
      .overlay(Self.shape.strokeBorder(Palette.line, lineWidth: 0.5))
      .shadow(color: .black.opacity(0.2), radius: 28, y: 16)
      .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
      .accessibilityElement(children: .contain)
      .accessibilityAddTraits(.isModal)
      .accessibilityAction(.escape) { menu.close() }
    }
  }

  @ViewBuilder private var hostRows: some View {
    let all = app.hosts.map(\.homeCounts)
    ComputerMenuRow(
      row: .all, on: app.hostFilter == nil, dim: false,
      needs: all.reduce(0) { $0 + $1.needs }, running: all.reduce(0) { $0 + $1.running }
    ) {
      Image(icon: .layers).font(Typography.icon(19))
    } title: {
      Text("All computers")
    } line: {
      if !app.hosts.isEmpty {
        Text("\(app.hosts.count { $0.signal == .online }) of \(app.hosts.count) online")
      }
    }
    .id("")
    ForEach(app.hosts, id: \.id) { host in
      let counts = host.homeCounts
      ComputerMenuRow(
        row: .host(host.id), on: app.hostFilter == host.id, dim: host.signal == .offline,
        needs: counts.needs, running: counts.running
      ) {
        HostIcon(host.info, size: 18, relativeTo: .body)
      } title: {
        Text(verbatim: host.displayName)
      } line: {
        HStack(spacing: 5) {
          ConnectionMark(signal: host.signal, size: 7)
          Text(verbatim: host.homeConnection)
        }
      }
      .id(host.id)
    }
  }

  @ViewBuilder private var footerRows: some View {
    Rectangle().fill(Palette.line).frame(height: 0.5).padding(.vertical, 6).padding(.horizontal, 12)
    HStack(spacing: 6) {
      ComputerMenuFootButton(row: .manage, icon: .computer, title: Text("Manage"))
      ComputerMenuFootButton(row: .add, icon: .plus, title: Text("Add a computer"))
    }
    .padding(.horizontal, 4)
    .padding(.top, 4)
    .padding(.bottom, 2)
  }
}

private struct ComputerMenuRow<Icon: View, Title: View, Line: View>: View {
  let row: ComputerMenu.Row
  let on: Bool
  let dim: Bool
  let needs: Int
  let running: Int
  @ViewBuilder var icon: Icon
  @ViewBuilder var title: Title
  @ViewBuilder var line: Line
  @Environment(\.appModel) private var app

  var body: some View {
    WithPerceptionTracking {
      let menu = app.computerMenu
      Button {
        menu.pick(row, in: app)
      } label: {
        HStack(spacing: 12) {
          icon
            .foregroundStyle(Palette.ink)
            .frame(width: Typography.iconSpace(36), height: Typography.iconSpace(36))
            .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.lineSubtle, lineWidth: 0.5)
            )
            .opacity(dim ? 0.5 : 1)
          VStack(alignment: .leading, spacing: 2) {
            title
              .font(Typography.scaled(16, .medium, relativeTo: .body))
              .foregroundStyle(Palette.ink)
            line
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
          }
          .lineLimit(1)
          .opacity(dim ? 0.5 : 1)
          Spacer(minLength: 10)
          VStack(alignment: .trailing, spacing: 2) {
            if needs > 0 {
              HStack(spacing: 5) {
                Circle().fill(Palette.attDot).frame(width: 6, height: 6)
                Text("\(needs) need you")
              }
              .foregroundStyle(Palette.att)
              .fontWeight(.medium)
            }
            if running > 0 {
              Text("\(running) running").foregroundStyle(Palette.ink3)
            }
          }
          .font(Typography.scaled(13, relativeTo: .footnote))
          .lineLimit(1)
          .fixedSize()
          Image(icon: .check)
            .font(Typography.icon(17, .semibold))
            .foregroundStyle(Palette.control)
            .opacity(on ? 1 : 0)
            .frame(width: Typography.iconSpace(18))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 60)
        .background(on ? Palette.hover : .clear, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
      }
      .buttonStyle(ComputerMenuPress(lifted: menu.pressed == row, radius: 15))
      .onGeometryChange(for: CGRect.self) {
        $0.frame(in: .global)
      } action: { frame in
        if GeometrySafety.isValidRect(frame) { menu.frames[row] = frame }
      }
      .accessibilityAddTraits(on ? .isSelected : [])
    }
  }
}

private struct ComputerMenuFootButton: View {
  let row: ComputerMenu.Row
  let icon: ImageResource
  let title: Text
  @Environment(\.appModel) private var app

  var body: some View {
    WithPerceptionTracking {
      let menu = app.computerMenu
      Button {
        menu.pick(row, in: app)
      } label: {
        HStack(spacing: 6) {
          Image(icon: icon).font(Typography.icon(17)).foregroundStyle(Palette.iconInk)
          title.lineLimit(1)
        }
        .font(Typography.scaled(15, .medium, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink)
        .frame(maxWidth: .infinity, minHeight: 42)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
      }
      .buttonStyle(ComputerMenuPress(lifted: menu.pressed == row, radius: 13))
      .onGeometryChange(for: CGRect.self) {
        $0.frame(in: .global)
      } action: { frame in
        if GeometrySafety.isValidRect(frame) { menu.frames[row] = frame }
      }
    }
  }
}

/// A row pressed, or under a finger sliding from the pill.
private struct ComputerMenuPress: ButtonStyle {
  let lifted: Bool
  let radius: CGFloat

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .overlay {
        if configuration.isPressed || lifted {
          RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Palette.selected)
        }
      }
      .contentShape(Rectangle())
  }
}
