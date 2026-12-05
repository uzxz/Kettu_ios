import KettuKit
import SwiftUI

/// The maths in a reply, as the desktop reads it: `$$…$$` within a line is an inline formula, and
/// `$$` on lines of their own, a line that is one `$$…$$`, or a `math` fence is a formula on its
/// own line. A single `$` is text. Formulas are rewritten before Foundation parses the Markdown:
/// a displayed one as a `math` fence, an inline one as code marked with `inlineMark`, so nothing
/// in it reads as Markdown.
nonisolated enum MathMarkup {
  static let inlineMark: Character = "\u{E000}"

  static func prepare(_ markdown: String) -> String {
    guard markdown.contains("$$") else { return markdown }
    var out: [String] = []
    var fence: String?
    var display: [String]?
    for line in markdown.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if let open = fence {
        if trimmed.hasPrefix(open) { fence = nil }
        out.append(line)
        continue
      }
      if display != nil {
        if trimmed == "$$" {
          out.append(contentsOf: ["```math"] + display! + ["```"])
          display = nil
        } else {
          display!.append(line)
        }
        continue
      }
      if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
        fence = String(trimmed.prefix(3))
        out.append(line)
      } else if trimmed == "$$" {
        display = []
      } else if trimmed.count > 4, trimmed.hasPrefix("$$"), trimmed.hasSuffix("$$"),
        !trimmed.dropFirst(2).dropLast(2).contains("$$")
      {
        out.append(contentsOf: ["```math", String(trimmed.dropFirst(2).dropLast(2)), "```"])
      } else {
        out.append(inline(line))
      }
    }
    // A formula still being written stays its text.
    if let display { out.append(contentsOf: ["$$"] + display) }
    return out.joined(separator: "\n")
  }

  /// A line's `$$…$$` as marked code, outside its own code spans.
  private static func inline(_ line: String) -> String {
    guard line.contains("$$") else { return line }
    var out = ""
    var rest = Substring(line)
    while let open = rest.range(of: "$$") {
      let before = rest[..<open.lowerBound]
      // An odd number of backticks before it means it is inside code.
      if before.filter({ $0 == "`" }).count % 2 == 1 {
        out += rest
        return out
      }
      guard let close = rest[open.upperBound...].range(of: "$$") else { break }
      let tex = rest[open.upperBound..<close.lowerBound]
      out += before
      if tex.trimmingCharacters(in: .whitespaces).isEmpty || tex.contains("\n") {
        out += rest[open.lowerBound..<close.upperBound]
      } else {
        let ticks = tex.contains("`") ? "`` " : "`"
        out += ticks + String(inlineMark) + tex + String(ticks.reversed())
      }
      rest = rest[close.upperBound...]
    }
    return out + rest
  }

  /// The formula a code run holds, when it is one `prepare` marked.
  static func tex(_ code: String) -> String? {
    code.first == inlineMark ? String(code.dropFirst()) : nil
  }
}

/// A drawn block in a reply: the picture bare on the thread, centered, with quiet bare icon
/// actions at its top right (no floating card or drop shadow).
private struct BareBlock<Picture: View, Tools: View>: View {
  @ViewBuilder let picture: () -> Picture
  @ViewBuilder let tools: () -> Tools

  var body: some View {
    picture()
      .frame(maxWidth: .infinity)
      .padding(.vertical, 4)
      .overlay(alignment: .topTrailing) {
        HStack(spacing: 2) { tools() }
          .padding(.top, 2)
          .padding(.trailing, 2)
      }
  }
}

/// Compact sunken placeholder shown while a Mermaid or SVG fence is streaming or rendering.
struct DiagramStreamingView: View {
  let kind: String
  let code: String
  @State private var showSource = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        Circle()
          .fill(Palette.fox)
          .frame(width: 7, height: 7)
          .accessibilityHidden(true)
        Text(kind == "svg" ? "Drawing SVG…" : "Drawing diagram…")
          .threadFont(13, .medium, relativeTo: .footnote)
          .foregroundStyle(Palette.threadMuted)
        Spacer(minLength: 0)
        if !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          Button {
            withAnimation(.kettuSnappy(duration: 0.18)) { showSource.toggle() }
          } label: {
            Text(showSource ? "Hide source" : "Show the source")
              .threadFont(12, .medium, relativeTo: .caption)
              .foregroundStyle(Palette.ink3)
              .padding(.horizontal, 8)
              .padding(.vertical, 4)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 12)
      .frame(minHeight: 40)
      if showSource {
        Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
        BlockSource(code: code)
      }
    }
    .background(Palette.codeBlock, in: shape)
    .overlay(shape.strokeBorder(Palette.codeBlockRing, lineWidth: 0.5))
  }
}

/// Compact single-line error bar for a diagram that failed to render, with expandable source.
private struct DiagramFailureView: View {
  let name: String
  let code: String
  let message: String
  @State private var showSource = false
  @State private var copied = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        Image(icon: .alertCircle)
          .font(Typography.icon(14))
          .foregroundStyle(Palette.threadFaint)
          .accessibilityHidden(true)
        Text(message.isEmpty ? "Could not draw this diagram." : "Could not draw this diagram. \(message)")
          .threadFont(13, relativeTo: .footnote)
          .foregroundStyle(Palette.threadMuted)
          .lineLimit(2)
        Spacer(minLength: 4)
        Button {
          withAnimation(.kettuSnappy(duration: 0.18)) { showSource.toggle() }
        } label: {
          Text(showSource ? "Hide source" : "Show the source")
            .threadFont(12, .medium, relativeTo: .caption)
            .foregroundStyle(Palette.ink2)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        BlockButton(
          icon: copied ? .check : .copy,
          label: copied ? Text("Copied") : Text("Copy"),
          tint: copied ? Palette.ok : Palette.threadMuted
        ) {
          UIPasteboard.general.string = code
          copied = true
        }
        .kettuSensoryFeedback(.selection, trigger: copied)
      }
      .padding(.leading, 12)
      .padding(.trailing, 4)
      .padding(.vertical, 6)
      if showSource {
        Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
        BlockSource(code: code)
      }
    }
    .background(Palette.codeBlock, in: shape)
    .overlay(shape.strokeBorder(Palette.codeBlockRing, lineWidth: 0.5))
  }
}

/// Detects dark-ink SVGs without an explicit opaque background so dark mode can offer a light paper backdrop.
private enum SvgBackdrop {
  private static let viewBoxRegex = try? NSRegularExpression(
    pattern: #"viewBox\s*=\s*["']\s*[-+\d.]+\s*[\s,]\s*[-+\d.]+\s*[\s,]\s*([\d.]+)\s*[\s,]\s*([\d.]+)\s*["']"#,
    options: [.caseInsensitive]
  )
  private static let rectRegex = try? NSRegularExpression(
    pattern: #"<rect\b[^>]*>"#,
    options: [.caseInsensitive]
  )
  private static let widthAttrRegex = try? NSRegularExpression(
    pattern: #"\bwidth\s*=\s*["']\s*([^"']+)\s*["']"#,
    options: [.caseInsensitive]
  )
  private static let heightAttrRegex = try? NSRegularExpression(
    pattern: #"\bheight\s*=\s*["']\s*([^"']+)\s*["']"#,
    options: [.caseInsensitive]
  )
  private static let fillAttrRegex = try? NSRegularExpression(
    pattern: #"\bfill\s*[:=]\s*["']?\s*([^"';\s>]+)"#,
    options: [.caseInsensitive]
  )
  private static let transparentFillRegex = try? NSRegularExpression(
    pattern: #"^(?:none|transparent)$"#,
    options: [.caseInsensitive]
  )
  private static let darkColorRegex = try? NSRegularExpression(
    pattern: #"(?:stroke|fill)\s*[:=]\s*["']?(?:#0[0-5a-f0-9]{2,5}|#1[0-5a-f0-9]{2,5}|#2[0-5a-f0-9]{2,5}|#3[0-5a-f0-9]{2,5}|black|rgb\(\s*[0-6]?\d\s*,)"#,
    options: [.caseInsensitive]
  )
  private static let lightColorRegex = try? NSRegularExpression(
    pattern: #"(?:stroke|fill)\s*[:=]\s*["']?(?:white|#[c-f][0-9a-f]{2,5}|currentColor)\b"#,
    options: [.caseInsensitive]
  )

  private static func firstCapture(_ regex: NSRegularExpression?, in text: String) -> String? {
    let range = NSRange(text.startIndex..., in: text)
    guard let match = regex?.firstMatch(in: text, range: range), match.numberOfRanges > 1,
      let swiftRange = Range(match.range(at: 1), in: text)
    else { return nil }
    return String(text[swiftRange])
  }

  private static func hasOpaqueBackdropRect(_ code: String, range: NSRange) -> Bool {
    var vbW: Double = 0
    var vbH: Double = 0
    if let vbMatch = viewBoxRegex?.firstMatch(in: code, range: range), vbMatch.numberOfRanges > 2,
      let wRange = Range(vbMatch.range(at: 1), in: code),
      let hRange = Range(vbMatch.range(at: 2), in: code)
    {
      vbW = Double(code[wRange]) ?? 0
      vbH = Double(code[hRange]) ?? 0
    }
    guard let rectMatch = rectRegex?.firstMatch(in: code, range: range),
      let rectRange = Range(rectMatch.range, in: code)
    else { return false }
    let rectTag = String(code[rectRange])
    let w = firstCapture(widthAttrRegex, in: rectTag) ?? ""
    let h = firstCapture(heightAttrRegex, in: rectTag) ?? ""
    let fillsCanvas =
      (w == "100%" && h == "100%")
      || (vbW > 0 && vbH > 0 && (Double(w) ?? 0) >= vbW * 0.9 && (Double(h) ?? 0) >= vbH * 0.9)
    guard fillsCanvas else { return false }
    guard let fill = firstCapture(fillAttrRegex, in: rectTag) else { return true }
    let fillRange = NSRange(fill.startIndex..., in: fill)
    return transparentFillRegex?.firstMatch(in: fill, range: fillRange) == nil
  }

  static func needsLightPaper(_ code: String) -> Bool {
    let range = NSRange(code.startIndex..., in: code)
    if hasOpaqueBackdropRect(code, range: range) {
      return false
    }
    if darkColorRegex?.firstMatch(in: code, range: range) != nil {
      return true
    }
    // Shapes with no explicit stroke/fill default to black ink in SVG.
    return lightColorRegex?.firstMatch(in: code, range: range) == nil
  }
}

/// A block's source as a sunken frameless code block: its language over the code, with bare icon
/// buttons at the end of the header.
private struct SourceBlock<Trail: View>: View {
  let name: String
  let code: String
  var failure: Text?
  @ViewBuilder let trail: () -> Trail

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        Text(verbatim: name).threadFont(12.5, relativeTo: .caption).foregroundStyle(Palette.threadMuted)
        Spacer(minLength: 0)
        trail()
      }
      .padding(.leading, 12)
      .padding(.trailing, 4)
      .frame(height: 34)
      if let failure {
        HStack(spacing: 6) {
          Image(icon: .alertCircle).font(Typography.icon(14)).foregroundStyle(Palette.threadFaint)
            .accessibilityHidden(true)
          failure.lineLimit(3)
        }
        .threadFont(13, relativeTo: .footnote)
        .foregroundStyle(Palette.threadMuted)
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
      }
      BlockSource(code: code)
    }
    .background(Palette.codeBlock, in: shape)
    .overlay(shape.strokeBorder(Palette.codeBlockRing, lineWidth: 0.5))
  }
}

/// A block's source, in mono, scrolling sideways.
private struct BlockSource: View {
  let code: String

  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      Text(verbatim: code)
        .font(Typography.mono(12.5, relativeTo: .footnote))
        .foregroundStyle(Palette.ink)
        .lineSpacing(3)
        .fixedSize()
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .textSelection(.enabled)
  }
}

private struct BlockButton: View {
  let icon: ImageResource
  let label: Text
  var tint: Color = Palette.threadMuted
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(icon: icon).font(Typography.icon(15)).foregroundStyle(tint)
        .frame(width: 30, height: 30)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
  }
}

/// A Mermaid diagram, drawn in the app's colors and again when the appearance changes, with its
/// source a tap away. A tap on the picture opens it full screen, where it zooms.
struct MermaidBlockView: View {
  let code: String
  @Environment(\.colorScheme) private var colorScheme
  @State private var source = false
  @State private var copied = false
  @State private var viewing = false

  private var key: BlockRenderer.Key { .init(kind: .mermaid, source: code, dark: colorScheme == .dark) }

  private var copy: some View {
    BlockButton(
      icon: copied ? .check : .copy,
      label: copied ? Text("Copied") : Text("Copy"),
      tint: copied ? Palette.ok : Palette.threadMuted
    ) {
      UIPasteboard.general.string = code
      copied = true
    }
    .kettuSensoryFeedback(.selection, trigger: copied)
  }

  var body: some View {
    WithPerceptionTracking {
      let drawn = BlockRenderer.shared.drawn[key]
      let failed: String? = if case .failed(let message, _) = drawn { message } else { nil }
      Group {
        if let failed {
          DiagramFailureView(name: "mermaid", code: code, message: failed)
        } else if source {
          SourceBlock(name: "mermaid", code: code) {
            BlockButton(icon: .image, label: Text("Show the diagram")) { source = false }
            copy
          }
        } else if case .image(let image, let size, _, _) = drawn {
          BareBlock {
            Button {
              viewing = true
            } label: {
              Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: size.width, maxHeight: size.height)
                .padding(.top, 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Diagram"))
            .accessibilityHint(Text("Opens it full screen"))
          } tools: {
            BlockButton(icon: .expand, label: Text("Open full screen")) { viewing = true }
            BlockButton(icon: .sourceCode, label: Text("Show the source")) { source = true }
            copy
          }
        } else {
          DiagramStreamingView(kind: "mermaid", code: code)
        }
      }
      .task(id: key) { await BlockRenderer.shared.keepAlive(key) }
      .fullScreenCover(isPresented: $viewing) {
        WithPerceptionTracking {
          if case .image(let image, _, _, _) = drawn {
            DiagramViewer(image: image, code: code, title: Text("Diagram"))
          }
        }
      }
    }
  }
}

/// A diagram full screen on the app's same-theme frameless canvas: fits, zooms with pinch,
/// double tap or bottom controls, and toggles source or shares from the top bar.
private struct DiagramViewer: View {
  let image: UIImage
  let code: String
  let title: Text
  var paperBackdrop = false
  @Environment(\.dismiss) private var dismiss
  @State private var command: ZoomCommand?
  @State private var source = false

  var body: some View {
    NavigationStack {
      Group {
        if source {
          ScrollView([.horizontal, .vertical]) {
            Text(verbatim: code)
              .font(Typography.mono(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink)
              .lineSpacing(3)
              .fixedSize()
              .padding(16)
              .textSelection(.enabled)
          }
        } else {
          ZoomableImage(image: image, label: String(localized: "Diagram"), command: command)
            .padding(.horizontal, 12)
            .ignoresSafeArea(edges: .bottom)
            .background(paperBackdrop ? Palette.svgPaper : Palette.app)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Palette.app)
      .navigationTitle(title)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close", icon: .close) { dismiss() }
        }
        ToolbarItemGroup(placement: .primaryAction) {
          Button(
            source ? "Show the diagram" : "Show the source", icon: .code
          ) {
            source.toggle()
          }
          ShareLink(item: Image(uiImage: image), preview: SharePreview(title, image: Image(uiImage: image)))
        }
      }
      .overlay(alignment: .bottom) {
        if !source {
          HStack(spacing: 4) {
            zoomButton(.zoomOut, Text("Zoom out"), .zoomOut)
            zoomButton(.zoomIn, Text("Zoom in"), .zoomIn)
            zoomButton(.expand, Text("Fit"), .fit)
          }
          .padding(.horizontal, 8)
          .kettuGlass(in: Capsule())
          .padding(.bottom, 12)
        }
      }
    }
  }

  private func zoomButton(_ icon: ImageResource, _ label: Text, _ action: ZoomCommand.Action) -> some View {
    Button {
      command = ZoomCommand(action: action)
    } label: {
      Image(icon: icon).font(Typography.icon(20)).foregroundStyle(Palette.ink)
        .frame(width: 46, height: 44)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
  }
}

/// A formula on a line of its own: centered and numbered on the right in the message's order. A long press copies its LaTeX; one KaTeX can't read shows as written, red
/// where it stopped.
struct MathBlockView: View {
  let tex: String
  let number: Int
  @Environment(\.colorScheme) private var colorScheme
  @ScaledMetric(relativeTo: .callout) private var size: CGFloat = 16

  private var key: BlockRenderer.Key {
    .init(kind: .math(display: true), source: tex, dark: colorScheme == .dark, size: (size * 1.1).rounded())
  }

  var body: some View {
    WithPerceptionTracking {
      let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
      Group {
        switch BlockRenderer.shared.drawn[key] {
        case .image(let image, let size, _, _):
          let formula = Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
            .padding(.horizontal, 36)
          // Centered when it fits; a wider one scrolls sideways.
          ViewThatFits(in: .horizontal) {
            formula
            ScrollView(.horizontal, showsIndicators: false) { formula }
          }
          .frame(maxWidth: .infinity)
          .accessibilityLabel(Text(verbatim: tex))
        case .failed(_, let start):
          MathSource(tex: tex, start: start).padding(.horizontal, 16)
        case nil:
          Text(verbatim: tex).font(Typography.mono(13, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
            .padding(.horizontal, 16)
        }
      }
      .frame(maxWidth: .infinity, minHeight: 44)
      .padding(.vertical, 4)
      .overlay(alignment: .trailing) {
        Text(verbatim: "(\(number))").font(.system(size: 13, design: .serif)).foregroundStyle(Palette.threadFaint)
          .padding(.trailing, 14)
          .accessibilityHidden(true)
      }
      .contentShape(.contextMenuPreview, shape)
      .contextMenu {
        Button {
          UIPasteboard.general.string = tex
        } label: {
          Label {
            Text("Copy LaTeX")
          } icon: {
            Image(icon: .copy)
          }
        }
      }
      .task(id: key) { await BlockRenderer.shared.keepAlive(key) }
    }
  }
}

/// A formula KaTeX could not read, as written, the part it stopped at in red.
struct MathSource: View {
  let tex: String
  let start: Int

  var body: some View {
    let (fine, wrong) = Self.split(tex, at: start)
    Text("\(Text(verbatim: fine))\(Text(verbatim: wrong).foregroundStyle(Palette.dangerStrong))")
      .font(Typography.mono(13, relativeTo: .footnote))
      .foregroundStyle(Palette.ink)
  }

  /// The source before where KaTeX stopped, and the rest, which is marked red; all of it when it
  /// stopped at the end, waiting for more.
  static func split(_ tex: String, at start: Int) -> (String, String) {
    let characters = Array(tex)
    let from = start >= 0 && start < characters.count ? start : 0
    return (String(characters[..<from]), String(characters[from...]))
  }
}

/// An `svg` block, its picture bare on the thread with tap-to-zoom full screen, dark-mode light
/// paper fallback for dark-ink artwork, and quiet bare icon controls at top right.
struct SvgBlockView: View {
  let code: String
  var title: String?
  @Environment(\.colorScheme) private var colorScheme
  @State private var source = false
  @State private var viewing = false
  @State private var paperOverride: Bool?

  private var key: BlockRenderer.Key { .init(kind: .svg, source: code, dark: false) }

  private var usePaper: Bool {
    guard colorScheme == .dark else { return false }
    return paperOverride ?? SvgBackdrop.needsLightPaper(code)
  }

  var body: some View {
    WithPerceptionTracking {
      let drawn = BlockRenderer.shared.drawn[key]
      Group {
        if case .failed = drawn {
          CodeBlockView(code: code, fence: CodeFence(language: "svg", title: title))
        } else {
          let iconTint = usePaper ? Palette.svgPaperMuted : Palette.threadMuted
          if source {
            SourceBlock(name: "svg", code: code) {
              BlockButton(icon: .image, label: Text("Show the picture")) { source = false }
              share(drawn, tint: Palette.threadMuted)
            }
          } else if case .image(let image, let size, _, _) = drawn {
            let backdropShape = RoundedRectangle(cornerRadius: 12, style: .continuous)
            BareBlock {
              Button {
                viewing = true
              } label: {
                Image(uiImage: image)
                  .resizable()
                  .scaledToFit()
                  .frame(maxWidth: size.width, maxHeight: max(size.height, 1))
                  .padding(.top, 30)
                  .padding(.horizontal, usePaper ? 10 : 0)
                  .padding(.bottom, usePaper ? 10 : 0)
                  .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .accessibilityLabel(Text("SVG image"))
              .accessibilityHint(Text("Opens it full screen"))
            } tools: {
              BlockButton(icon: .expand, label: Text("Open full screen"), tint: iconTint) { viewing = true }
              if colorScheme == .dark {
                BlockButton(
                  icon: usePaper ? .moon : .sun,
                  label: usePaper ? Text("Transparent backdrop") : Text("Light backdrop"),
                  tint: iconTint
                ) {
                  paperOverride = !usePaper
                }
              }
              BlockButton(icon: .sourceCode, label: Text("Show the source"), tint: iconTint) { source = true }
              share(drawn, tint: iconTint)
            }
            .background(usePaper ? Palette.svgPaper : .clear, in: backdropShape)
          } else {
            DiagramStreamingView(kind: "svg", code: code)
          }
        }
      }
      .task(id: key) { await BlockRenderer.shared.keepAlive(key) }
      .fullScreenCover(isPresented: $viewing) {
        WithPerceptionTracking {
          if case .image(let image, _, _, _) = drawn {
            DiagramViewer(
              image: image,
              code: code,
              title: title.map { Text(verbatim: $0) } ?? Text("SVG image"),
              paperBackdrop: usePaper
            )
          }
        }
      }
    }
  }

  private func share(_ drawn: BlockRenderer.Drawn?, tint: Color) -> some View {
    ShareLink(item: SvgFile(code: code, name: fileName(drawn)), preview: SharePreview(fileName(drawn))) {
      Image(icon: .download).font(Typography.icon(15))
        .foregroundStyle(tint)
        .frame(width: 30, height: 30)
    }
    .accessibilityLabel("Share")
  }

  private func fileName(_ drawn: BlockRenderer.Drawn?) -> String {
    var base = "image"
    if let title, !title.isEmpty {
      let name = (title as NSString).lastPathComponent
      if !name.isEmpty {
        base = name.replacingOccurrences(of: #"[^\w.-]+"#, with: "-", options: .regularExpression)
      }
    } else if case .image(_, _, _, let title?) = drawn {
      base = title.replacingOccurrences(of: #"[^\w.-]+"#, with: "-", options: .regularExpression)
    }
    return base.lowercased().hasSuffix(".svg") ? base : base + ".svg"
  }
}

/// An SVG block's text, shared as a file of its own.
private struct SvgFile: Transferable {
  let code: String
  let name: String

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(exportedContentType: .svg) { file in
      SentTransferredFile(try TemporaryFiles.write(Data(file.code.utf8), name: file.name))
    }
  }
}

/// A formula in a line of text, at the text's own baseline: KaTeX's drawing once it is drawn, its
/// source in mono until then, and red where it went wrong when KaTeX can't read it.
enum InlineMath {
  static func key(_ tex: String, size: CGFloat, dark: Bool) -> BlockRenderer.Key {
    .init(kind: .math(display: false), source: tex, dark: dark, size: size.rounded())
  }

  static func text(_ tex: String, size: CGFloat, dark: Bool) -> Text {
    switch BlockRenderer.shared.drawn[key(tex, size: size, dark: dark)] {
    case .image(let image, let drawn, let baseline, _):
      return Text(Image(uiImage: image)).baselineOffset(baseline - drawn.height)
        .accessibilityLabel(Text(verbatim: tex))
    case .failed(_, let start):
      let (fine, wrong) = MathSource.split(tex, at: start)
      return Text("\(Text(verbatim: fine))\(Text(verbatim: wrong).foregroundColor(Palette.dangerStrong))")
        .font(Typography.mono(13.5, relativeTo: .callout))
    case nil:
      return Text(verbatim: tex).font(Typography.mono(13.5, relativeTo: .callout)).foregroundColor(Palette.ink3)
    }
  }

  static func attributed(
    _ tex: String, font: UIFont, base: [NSAttributedString.Key: Any], dark: Bool, lookups: ReplyLookups? = nil
  ) -> NSAttributedString {
    let mono = ReplyType.mono((font.pointSize * 0.9 * 2).rounded() / 2)
    let formula = key(tex, size: font.pointSize, dark: dark)
    lookups?.formulas.append(formula)
    switch BlockRenderer.shared.drawn[formula] {
    case .image(let image, let drawn, let baseline, _):
      // Equal for the same formula, so a text made again with it is not laid out again.
      let attachment = ReplyAttributes.KeyedTextAttachment(
        image: image, cacheKey: "math:\(formula.size):\(dark ? 1 : 0):\(tex)")
      attachment.accessibilityLabel = tex
      attachment.bounds = CGRect(x: 0, y: baseline - drawn.height, width: drawn.width, height: drawn.height)
      return NSAttributedString(attachment: attachment)
    case .failed(_, let start):
      let (fine, wrong) = MathSource.split(tex, at: start)
      let out = NSMutableAttributedString(string: fine, attributes: base.merging([.font: mono]) { $1 })
      out.append(
        NSAttributedString(
          string: wrong,
          attributes: base.merging([.font: mono, .foregroundColor: UIColor(Palette.dangerStrong)]) { $1 }))
      return out
    case nil:
      return NSAttributedString(
        string: tex, attributes: base.merging([.font: mono, .foregroundColor: UIColor(Palette.ink3)]) { $1 })
    }
  }
}
