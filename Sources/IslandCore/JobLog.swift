import Foundation

/// A GitHub Actions job's log, read for what went wrong: timestamps, colour codes and the
/// setup blocks around each step (its command and environment) go, and each step starts with
/// its name.
public struct JobLog: Equatable, Sendable {
  public struct Line: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
      /// Output from a step.
      case output
      /// Where a step starts, such as "Run swift test".
      case step
      /// An error the runner or a tool reported.
      case error
    }

    public var text: String
    public var kind: Kind

    public init(_ text: String, _ kind: Kind = .output) {
      self.text = text
      self.kind = kind
    }
  }

  /// The whole log, tidied, up to its last few thousand lines.
  public var lines: [Line]
  /// Where the last error is in `lines`; nil for a log without one.
  public var errorIndex: Int?

  public static let maxLines = 4000

  public init(raw: String) {
    var lines: [Line] = []
    var inSetup = false
    for rawLine in raw.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      let text = Self.clean(String(rawLine))
      if text.hasPrefix("##[group]") {
        // A step's setup: its command and environment, noise when reading a failure.
        lines.append(Line(String(text.dropFirst("##[group]".count)), .step))
        inSetup = true
        continue
      }
      if text.hasPrefix("##[endgroup]") {
        inSetup = false
        continue
      }
      if inSetup { continue }
      if text.hasPrefix("##[error]") {
        lines.append(Line(String(text.dropFirst("##[error]".count)), .error))
      } else if text.hasPrefix("##[") {
        // Warnings, notices and debug lines keep their text without the marker.
        if let end = text.firstIndex(of: "]") {
          let rest = String(text[text.index(after: end)...])
          if !rest.trimmingCharacters(in: .whitespaces).isEmpty { lines.append(Line(rest)) }
        }
      } else if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        lines.append(Line(text, Self.looksLikeError(text) ? .error : .output))
      }
    }
    if lines.count > Self.maxLines { lines = Array(lines.suffix(Self.maxLines)) }
    self.lines = lines
    errorIndex =
      lines.lastIndex { $0.kind == .error && !$0.text.hasPrefix("Process completed") }
      ?? lines.lastIndex { $0.kind == .error }
  }

  /// The lines that lead to the failure: up to `count` lines ending at the first error the
  /// runner reported, or the end of the log without one. Steps that printed nothing are left
  /// out, except the one that failed, so a failing step that only exits shows the output above
  /// it that explains why.
  public func tail(_ count: Int = 12) -> [Line] {
    let firstRunnerError = lines.firstIndex {
      $0.kind == .error && $0.text.hasPrefix("Process completed")
    }
    let end = min((firstRunnerError ?? errorIndex ?? lines.count - 1) + 1, lines.count)
    guard end > 0 else { return [] }
    let lead = lines[..<end]
    let lastStep = lead.lastIndex { $0.kind == .step }
    let kept = lead.indices.filter { index in
      guard lead[index].kind == .step, index != lastStep else { return true }
      let next = index + 1
      return next < end && lead[next].kind != .step
    }
    return kept.suffix(count).map { lead[$0] }
  }

  /// The log as plain text, for copying.
  public var text: String {
    lines.map { $0.kind == .step ? "▸ \($0.text)" : $0.text }.joined(separator: "\n")
  }

  /// Without the timestamp GitHub puts first and the terminal's colour codes.
  static func clean(_ line: String) -> String {
    var text = line
    if let match = text.range(
      of: #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?Z ?"#, options: .regularExpression)
    {
      text.removeSubrange(match)
    }
    return text.replacingOccurrences(
      of: "\u{1B}\\[[0-9;?]*[A-Za-z]|\u{1B}\\][^\u{07}]*\u{07}", with: "",
      options: .regularExpression
    )
    // Carriage returns and other control characters draw as blank space.
    .replacingOccurrences(
      of: "[\u{00}-\u{08}\u{0B}-\u{1F}\u{7F}]", with: "", options: .regularExpression)
  }

  /// Output a tool marked as failing, such as "error:", "✘" or "FAIL".
  static func looksLikeError(_ text: String) -> Bool {
    text.range(
      of: #"(^|\s)(error|ERROR|Error)(\[|:|\s)|✘|✗|^\s*FAIL(ED)?\b|\bfailed\b"#,
      options: .regularExpression) != nil
  }
}
