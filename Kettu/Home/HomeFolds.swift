import Foundation
import KettuKit

/// Which parents on Home the user folded or unfolded, kept on this device alone by computer and
/// parent. Without a choice a task is folded and a session opens while something under it runs or
/// waits; a choice stays whatever happens under it.
@Perceptible
final class HomeFolds {
  private static let key = "homeFolds"
  /// Enough for every parent a person folds by hand; the oldest choices go first.
  private static let kept = 400

  /// The choices, the latest last.
  private var choices: [Choice] {
    didSet { index = Self.index(choices) }
  }
  /// Each parent's choice by its key, which Home asks for every node on every draw.
  @PerceptionIgnored private var index: [String: Bool] = [:]

  private struct Choice: Codable {
    var key: String
    var open: Bool
  }

  init() {
    let saved = UserDefaults.standard.data(forKey: Self.key)
    choices = saved.flatMap { try? JSONDecoder().decode([Choice].self, from: $0) } ?? []
    index = Self.index(choices)
  }

  private static func index(_ choices: [Choice]) -> [String: Bool] {
    Dictionary(choices.map { ($0.key, $0.open) }) { _, latest in latest }
  }

  func isOpen(_ node: HomeNode) -> Bool {
    isOpen(key: node.id, defaultOpen: node.opensByItself)
  }

  func set(_ node: HomeNode, open: Bool) {
    set(key: node.id, open: open)
  }

  /// Returns whether a parent identified by `key` is unfolded, falling back to `defaultOpen`
  /// when the user has not explicitly folded or unfolded it yet.
  func isOpen(key: String, defaultOpen: Bool) -> Bool {
    // Read so a change to the choices still redraws what asked.
    _ = choices.count
    return index[key] ?? defaultOpen
  }

  /// Persists the user's fold choice for a parent identified by `key`.
  func set(key: String, open: Bool) {
    choices.removeAll { $0.key == key }
    choices.append(Choice(key: key, open: open))
    if choices.count > Self.kept { choices.removeFirst(choices.count - Self.kept) }
    if let data = try? JSONEncoder().encode(choices) { UserDefaults.standard.set(data, forKey: Self.key) }
  }
}
