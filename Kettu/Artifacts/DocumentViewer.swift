import ImageIO
import KettuKit
import SwiftUI

// The document type drawn natively, as the desktop's viewer draws it with its chat's Markdown: the
// same renderer as the agent's replies, in a reading column, with the document's tables and its
// pictures, which are files of the version. Read-only, as the phone shows artifacts.

/// A document's Markdown on a sheet of paper that scrolls under the bar: its line of kind, version,
/// author and time first, then the text in the serif face.
struct DocumentViewer: View {
  let markdown: String
  let version: Int
  let files: ArtifactSchemeHandler
  var byline: String?
  /// How far the page moved down since the last call; up is negative.
  var onScroll: ((CGFloat) -> Void)?
  @State private var blocks: [DocumentBlock] = []

  var body: some View {
    ScrollView {
      let (title, rest) = DocumentBlock.title(blocks)
      VStack(alignment: .leading, spacing: 0) {
        if let title {
          Text(title)
            .font(Typography.prose(23, relativeTo: .title2).weight(.semibold))
            .foregroundStyle(Palette.ink)
            .accessibilityAddTraits(.isHeader)
            .padding(.bottom, 4)
        }
        if let byline {
          Text(verbatim: byline).font(.system(size: 12)).foregroundStyle(Palette.ink3).padding(.bottom, 16)
        }
        DocumentContent(
          blocks: rest, version: version, files: files, font: Typography.prose(15.5, relativeTo: .callout))
      }
      .padding(.horizontal, 22)
      .padding(.top, 26)
      .padding(.bottom, 48)
      .frame(maxWidth: 672, alignment: .leading)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(DocumentPaper())
      .padding(.horizontal, 12)
      .padding(.bottom, 24)
      .frame(maxWidth: .infinity)
    }
    .kettuOnScrollGeometryChange(for: CGFloat.self) {
      $0.contentOffset.y + $0.contentInsets.top
    } action: { old, new in
      guard new >= 0 else { return }
      onScroll?(new - old)
    }
    .background(Palette.desk)
    .task(id: markdown) {
      let source = markdown
      // 在后台线程解析长文档 Markdown，避免打开文档时阻塞主线程。
      let parsed = await Task.detached(priority: .userInitiated) {
        DocumentBlock.parse(source)
      }.value
      guard !Task.isCancelled else { return }
      blocks = parsed
    }
  }
}

/// The white sheet a document is printed on.
private struct DocumentPaper: View {
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
    shape.fill(Color(light: 0xFFFFFF, dark: 0x1D1E22))
      .shadow(color: .black.opacity(0.1), radius: 10, y: 6)
      .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
  }
}

/// A document's blocks one under another: runs of the reply's Markdown and pictures.
struct DocumentContent: View {
  let blocks: [DocumentBlock]
  let version: Int
  let files: ArtifactSchemeHandler
  /// The body's face, where it is not the reply's.
  var font: Font?
  /// 缩略图等非交互预览关闭文本选择，避免卡片网格中实例化大量活体 UITextView。
  var selectsText = true

  var body: some View {
    LazyVStack(alignment: .leading, spacing: 10) {
      ForEach(blocks) { block in
        switch block.kind {
        case .text(let blocks):
          MarkdownText(markdown: "", font: font, blocks: blocks, selectsText: selectsText)
        case .image(let path, let alt):
          ArtifactImage(path: path, alt: alt, version: version, files: files)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
      }
    }
  }
}

/// A block of a document: a run of the reply's Markdown blocks, or a picture on its own.
nonisolated struct DocumentBlock: Identifiable, Sendable {
  enum Kind: Sendable {
    case text([MarkdownBlock])
    case image(path: String, alt: String)
  }

  let id: Int
  let kind: Kind

  /// The document's title, its leading top-level heading, and the blocks after it.
  static func title(_ blocks: [DocumentBlock]) -> (String?, [DocumentBlock]) {
    guard case .text(let text)? = blocks.first?.kind, let first = text.first, first.kind == .heading(1) else {
      return (nil, blocks)
    }
    let rest = Array(text.dropFirst())
    let head = rest.isEmpty ? [] : [DocumentBlock(id: blocks[0].id, kind: .text(rest))]
    return (String(first.text.characters), head + blocks.dropFirst())
  }

  static func parse(_ markdown: String) -> [DocumentBlock] {
    let prepared = MediaReferences.prepareMarkdown(markdown)
    let options = AttributedString.MarkdownParsingOptions(
      interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
    guard let parsed = try? AttributedString(markdown: prepared, options: options) else {
      return [DocumentBlock(id: 0, kind: .text(MarkdownBlock.parse(markdown)))]
    }
    return splitImages(MarkdownBlock.blocks(in: parsed)).enumerated().map {
      DocumentBlock(id: $0.offset, kind: $0.element)
    }
  }

  /// A paragraph's pictures stand apart from its text, each as a picture of its own.
  private static func splitImages(_ blocks: [MarkdownBlock]) -> [Kind] {
    var kinds: [Kind] = []
    var text: [MarkdownBlock] = []
    func flushText() {
      if !text.isEmpty { kinds.append(.text(text)) }
      text = []
    }
    for block in blocks {
      guard block.kind == .paragraph, block.text.runs.contains(where: { $0.imageURL != nil }) else {
        text.append(MarkdownBlock(id: text.count, kind: block.kind, text: block.text))
        continue
      }
      var piece = AttributedString()
      for run in block.text.runs {
        guard let url = run.imageURL else {
          piece.append(block.text[run.range])
          continue
        }
        if !piece.characters.allSatisfy(\.isWhitespace) {
          text.append(MarkdownBlock(id: text.count, kind: .paragraph, text: piece))
        }
        piece = AttributedString()
        flushText()
        kinds.append(.image(path: imagePath(url) ?? "", alt: String(block.text[run.range].characters)))
      }
      if !piece.characters.allSatisfy(\.isWhitespace) {
        text.append(MarkdownBlock(id: text.count, kind: .paragraph, text: piece))
      }
    }
    flushText()
    return kinds
  }

  /// A picture's file in the version, by its path relative to the document; nil for an address
  /// elsewhere, which the phone does not load.
  static func imagePath(_ url: URL) -> String? {
    guard url.scheme == nil else { return nil }
    var path = url.relativeString.removingPercentEncoding ?? url.relativeString
    while path.hasPrefix("./") { path.removeFirst(2) }
    return path.isEmpty || path.hasPrefix("/") ? nil : path
  }
}

nonisolated struct DocumentTable: Equatable, Sendable {
  var header: [AttributedString]
  var rows: [[AttributedString]]
}

/// A clean editorial Markdown table without an outer box: horizontal rules only, right-aligned
/// numeric columns, sideways scroll when wide, and a quiet copy action outside the bottom rule.
struct DocumentTableView: View {
  let table: DocumentTable
  @State private var copied = false

  private var numericColumns: Set<Int> {
    guard !table.rows.isEmpty else { return [] }
    let columnCount = max(table.header.count, table.rows.map(\.count).max() ?? 0)
    var numeric: Set<Int> = []
    for col in 0..<columnCount {
      var sawValue = false
      var allNumeric = true
      for row in table.rows {
        let raw = col < row.count ? String(row[col].characters).trimmingCharacters(in: .whitespacesAndNewlines) : ""
        if raw.isEmpty || raw == "-" || raw == "—" || raw == "N/A" { continue }
        sawValue = true
        if !Self.isNumericCell(raw) {
          allNumeric = false
          break
        }
      }
      if sawValue && allNumeric { numeric.insert(col) }
    }
    return numeric
  }

  var body: some View {
    let numeric = numericColumns
    VStack(alignment: .trailing, spacing: 2) {
      ScrollView(.horizontal, showsIndicators: false) {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
          GridRow {
            ForEach(Array(table.header.enumerated()), id: \.offset) { col, cell in
              let isNum = numeric.contains(col)
              Text(Self.linked(cell))
                .font(.footnote.weight(.medium))
                .foregroundStyle(Palette.ink3)
                .multilineTextAlignment(isNum ? .trailing : .leading)
                .modifier(TableCell(isFirst: col == 0, alignment: isNum ? .trailing : .leading))
                .gridColumnAlignment(isNum ? .trailing : .leading)
            }
          }
          Rectangle()
            .fill(Palette.line)
            .frame(height: 1)
            .gridCellUnsizedAxes(.horizontal)
          ForEach(Array(table.rows.enumerated()), id: \.offset) { rowIndex, row in
            if rowIndex > 0 {
              Rectangle()
                .fill(Palette.lineSubtle)
                .frame(height: 0.5)
                .gridCellUnsizedAxes(.horizontal)
            }
            GridRow {
              ForEach(Array(row.enumerated()), id: \.offset) { col, cell in
                let isNum = numeric.contains(col)
                Text(Self.linked(cell))
                  .foregroundStyle(Palette.prose)
                  .monospacedDigit()
                  .multilineTextAlignment(isNum ? .trailing : .leading)
                  .modifier(TableCell(isFirst: col == 0, alignment: isNum ? .trailing : .leading))
              }
            }
          }
        }
        .font(.subheadline)
      }
      .textSelection(.enabled)
      Button {
        UIPasteboard.general.string = Self.markdown(table)
        copied = true
      } label: {
        Image(icon: copied ? .check : .copy)
          .font(Typography.icon(12))
          .foregroundStyle(copied ? Palette.ok : Palette.threadFaint)
          .frame(width: 28, height: 24)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(copied ? "Copied" : "Copy table")
      .kettuSensoryFeedback(.selection, trigger: copied)
    }
  }

  private static let numericRegex = try? NSRegularExpression(
    pattern: #"^[~≈±+\-$€£¥]?\d[\d,_.\s]*(?:[%kKmMbBgGtT]|ms|s|px|pt|dp|KB|MB|GB|TB|GiB|MiB)?(?:\s*/\s*\w+)?$"#
  )

  private static func isNumericCell(_ raw: String) -> Bool {
    guard let numericRegex else { return false }
    let range = NSRange(raw.startIndex..., in: raw)
    return numericRegex.firstMatch(in: raw, range: range) != nil
  }

  private static func markdown(_ table: DocumentTable) -> String {
    func escape(_ cell: AttributedString) -> String {
      String(cell.characters).replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ")
    }
    let header = "| " + table.header.map(escape).joined(separator: " | ") + " |"
    let sep = "| " + table.header.map { _ in "---" }.joined(separator: " | ") + " |"
    let body = table.rows.map { row in "| " + row.map(escape).joined(separator: " | ") + " |" }
    return ([header, sep] + body).joined(separator: "\n")
  }

  /// Wraps local file links inside table cells with the internal `kettu-file` scheme so SwiftUI's
  /// `Text` reliably routes taps through `openURL` even for schemeless relative and POSIX paths.
  private static func linked(_ cell: AttributedString) -> AttributedString {
    var out = cell
    for run in out.runs {
      if let url = run.link, let wrapped = LocalFileLink.wrap(url) {
        out[run.range].link = wrapped
      } else if let imageURL = run.imageURL {
        if let wrapped = LocalFileLink.wrap(imageURL) {
          out[run.range].link = wrapped
        } else if imageURL.scheme == "http" || imageURL.scheme == "https" {
          out[run.range].link = imageURL
        }
      }
    }
    return out
  }

  private struct TableCell: ViewModifier {
    var isFirst = false
    var alignment: Alignment = .leading

    func body(content: Content) -> some View {
      CellWidth(max: 280) {
        content.frame(maxWidth: .infinity, alignment: alignment)
      }
      .padding(.leading, isFirst ? 0 : 14)
      .padding(.trailing, 10)
      .padding(.vertical, 8)
    }
  }

  /// A cell at most `max` wide, as tall as its text wrapped at that width. The sideways scroll
  /// measures cells without a width, where a capped frame reports one line's height and the
  /// wrapped text then spills over the rows around it.
  private struct CellWidth: Layout {
    let max: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
      guard let cell = subviews.first else { return .zero }
      let cap = GeometrySafety.nonNegativeFinite(max)
      let rawWidth =
        GeometrySafety.proposalWidth(proposal.width)
        ?? GeometrySafety.nonNegativeFinite(cell.sizeThatFits(.unspecified).width)
      let width = GeometrySafety.clamped(rawWidth, min: 0, max: cap)
      let height = GeometrySafety.nonNegativeFinite(
        cell.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
      )
      return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
      subviews.first?.place(
        at: bounds.origin,
        proposal: ProposedViewSize(width: GeometrySafety.nonNegativeFinite(bounds.width), height: nil)
      )
    }
  }
}

/// A picture that is a file of the version, read from the host; its description while it loads
/// or when it cannot.
struct ArtifactImage: View {
  let path: String
  let alt: String
  let version: Int
  let files: ArtifactSchemeHandler
  var fit = false
  @State private var image: UIImage?
  @State private var failed = false

  /// 缓存已解码的产物图片，避免滚动复用或切换视图时重复解码。
  private static let cache: NSCache<NSString, UIImage> = {
    let cache = NSCache<NSString, UIImage>()
    cache.totalCostLimit = 48 * 1024 * 1024
    return cache
  }()

  private nonisolated static func decode(_ data: Data) -> UIImage? {
    // 大图在后台按最大边 2048px 降采样解码，兼顾高清与内存/帧率。
    let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
    if let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) {
      let thumbOptions: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: 2048,
      ]
      if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) {
        return UIImage(cgImage: cg)
      }
    }
    return UIImage(data: data)?.preparingForDisplay()
  }

  var body: some View {
    WithPerceptionTracking {
      Group {
        if let image {
          Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: fit ? .infinity : image.size.width, maxHeight: fit ? .infinity : nil)
            .accessibilityLabel(alt)
        } else {
          VStack(spacing: 6) {
            if failed {
              Image(icon: .image).font(Typography.icon(16)).accessibilityHidden(true)
            } else {
              ProgressView()
            }
            if !alt.isEmpty { Text(alt).font(.caption).multilineTextAlignment(.center) }
          }
          .foregroundStyle(Palette.ink3)
          .frame(maxWidth: .infinity, minHeight: 120)
          .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
      }
      .task(id: "\(files.cacheScope)/\(version)/\(path)") {
        let key = "\(files.cacheScope)/\(version)/\(path)" as NSString
        if let cached = Self.cache.object(forKey: key) {
          image = cached
          return
        }
        guard !path.isEmpty, let data = try? await files.file(version, path: path) else {
          failed = true
          return
        }
        let decoded: UIImage?
        if path.lowercased().hasSuffix(".svg"), let svg = String(data: data, encoding: .utf8),
          svg.range(of: "<svg", options: .caseInsensitive) != nil
        {
          decoded = await BlockRenderer.shared.renderSvg(svg)?.image
        } else {
          decoded = await Task.detached(priority: .userInitiated) { Self.decode(data) }.value
        }
        guard !Task.isCancelled else { return }
        guard let decoded else {
          failed = true
          return
        }
        let rawCost =
          Double(decoded.size.width) * Double(decoded.size.height) * Double(decoded.scale) * Double(decoded.scale) * 4
        let cost = GeometrySafety.safeInt(rawCost, rounding: .towardZero, in: 0...Int.max)
        Self.cache.setObject(decoded, forKey: key, cost: cost)
        image = decoded
      }
    }
  }
}
