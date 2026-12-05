import KettuKit
import SwiftUI

/// About: the fox, Kettu for iPhone with its version and build, the source on GitHub with Star,
/// the privacy policy and the acknowledgements.
struct AboutView: View {
  @Environment(\.appModel) private var app

  static let sourceURL = URL(string: "https://github.com/KettuAI/Kettu")!

  static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }
  static var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "" }

  /// "0.4.0 (52)": the version and its build.
  static var versionAndBuild: String { build.isEmpty ? version : "\(version) (\(build))" }

  var body: some View {
    WithPerceptionTracking {
      Form {
        Section {
          VStack(spacing: 0) {
            FoxMark(size: 112)
            Text("Kettu for \(UIDevice.current.model)")
              .font(Typography.scaled(21, .semibold, relativeTo: .title3))
              .tracking(-0.4)
              .padding(.top, 8)
            Text("Version \(Self.versionAndBuild)")
              .font(Typography.scaled(14.5, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink3)
              .padding(.top, 1)
          }
          .padding(.top, 12)
          .padding(.bottom, 14)
          .formBareRow()
          .accessibilityElement(children: .combine)
        }

        Section {
          HStack(spacing: 10) {
            Link(destination: Self.sourceURL) {
              HStack {
                TwoLineLabel(title: Text(verbatim: "GitHub"), note: Text(verbatim: "KettuAI/Kettu"), icon: .github)
                Spacer(minLength: 4)
              }
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            StarButton(small: true)
            Link(destination: Self.sourceURL) {
              Image(icon: .external).font(Typography.icon(15)).foregroundStyle(Palette.faint)
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
          }
          .foregroundStyle(Palette.ink)
          OutLink(title: Text("Privacy"), icon: .shield, url: app.account.privacyURL)
          NavigationLink(value: AppRoute.you(.acknowledgements)) {
            Label("Acknowledgements", icon: .doc)
          }
        } footer: {
          FormFootnoteMark {
            Text("\(app.star.viaText(app)) The row opens the repository.")
          }
        }
      }
      .formPage(Text("About"))
      .task(id: app.hosts.filter(\.state.isConnected).map(\.id)) { await app.star.refresh(app) }
    }
  }
}

/// What the app is built with and under which licenses, the Kettu the computers run, and the
/// agents' trademarks.
struct AcknowledgementsView: View {
  @Environment(\.appModel) private var app

  var body: some View {
    WithPerceptionTracking {
      Form {
        Section {
          license("SwiftTerm", "MIT", "https://github.com/migueldeicaza/SwiftTerm")
          license("SwiftTreeSitter", "BSD-3-Clause", "https://github.com/ChimeHQ/SwiftTreeSitter")
          license("tree-sitter grammars", "MIT", "https://github.com/tree-sitter")
          license("JetBrains Mono", "OFL-1.1", "https://github.com/JetBrains/JetBrainsMono")
          license("Source Serif 4", "OFL-1.1", "https://github.com/adobe-fonts/source-serif")
          license("Simple Icons", "CC0-1.0", "https://simpleicons.org")
          LabeledContent {
            Text("Their owners'")
          } label: {
            Text("Agent marks")
          }
        } header: {
          Text("Licenses")
        } footer: {
          FormFootnoteMark {
            if let runs = hostVersions { Text("Your computers run Kettu \(runs).") }
            Text("The agents' names and marks are trademarks of their owners.")
            Text(verbatim: "© 2026 Kettu")
          }
        }
      }
      .formPage(Text("Acknowledgements"))
    }
  }

  /// The versions of Kettu the paired computers run, newest first: "0.2.1 and 0.2.0".
  private var hostVersions: String? {
    let versions = Set(app.hosts.compactMap(\.info.version)).sorted {
      $0.compare($1, options: .numeric) == .orderedDescending
    }
    return versions.isEmpty ? nil : versions.formatted(.list(type: .and))
  }

  @ViewBuilder private func license(_ name: String, _ kind: String, _ link: String) -> some View {
    if let url = URL(string: link) {
      OutLink(title: Text(verbatim: name), value: Text(verbatim: kind), url: url)
    }
  }
}
