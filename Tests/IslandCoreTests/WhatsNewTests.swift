import Testing

@testable import IslandCore

struct WhatsNewTests {
  let available = ["0.5.0", "0.6.0", "1.0.0"]

  @Test func anUpdateShowsTheReleasesSinceTheLastSeen() {
    #expect(WhatsNew.unseen(available, lastSeen: "0.5.0", current: "1.0.0") == ["0.6.0", "1.0.0"])
  }

  @Test func someoneFromBeforeNotesSeesEveryReleaseUpToTheirs() {
    #expect(WhatsNew.unseen(available, lastSeen: nil, current: "0.6.0") == ["0.5.0", "0.6.0"])
  }

  @Test func theSameVersionOrAnOlderBuildShowsNothing() {
    #expect(WhatsNew.unseen(available, lastSeen: "0.6.0", current: "0.6.0").isEmpty)
    #expect(WhatsNew.unseen(available, lastSeen: nil, current: "0.3.12").isEmpty)
  }

  @Test func aPatchReleaseWithoutNotesShowsNothing() {
    #expect(WhatsNew.unseen(available, lastSeen: "0.5.0", current: "0.5.3").isEmpty)
  }
}
