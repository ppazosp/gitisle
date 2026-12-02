import Foundation

/// Which releases' notes to show once GitIsle has updated.
public enum WhatsNew {
  /// The versions among `available` that came after the one last seen, up to the one
  /// running, oldest first. Someone who last ran a version before notes existed has seen
  /// none, so every version up to the running one shows.
  public static func unseen(_ available: [String], lastSeen: String?, current: String)
    -> [String]
  {
    available
      .filter { !AppRelease.isNewer($0, than: current) }
      .filter { version in lastSeen.map { AppRelease.isNewer(version, than: $0) } ?? true }
      .sorted { AppRelease.isNewer($1, than: $0) }
  }
}
