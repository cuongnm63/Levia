import Foundation
import Testing
@testable import VibeDiff
@testable import VibeDiffCore

struct ChatNoticesTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func works() -> ChatStatus { ChatStatus(kind: .works, text: "Working", since: start) }

    @Test func aLongTurnIsSaidOnceWhenItIsDone() {
        var tracker = NoticeTracker()
        #expect(tracker.next(works(), isSeen: false, at: start) == nil)
        let done = ChatStatus(kind: .done, text: "Done", since: start + 40)
        #expect(tracker.next(done, isSeen: false, at: start + 41) == .done)
        #expect(tracker.next(done, isSeen: false, at: start + 43) == nil)
    }

    @Test func aShortTurnOrAnInterruptedOneIsNot() {
        var tracker = NoticeTracker()
        _ = tracker.next(works(), isSeen: false, at: start)
        #expect(tracker.next(ChatStatus(kind: .done, since: start + 10), isSeen: false, at: start + 60) == nil)
        _ = tracker.next(works(), isSeen: false, at: start)
        #expect(tracker.next(ChatStatus(), isSeen: false, at: start + 60) == nil && tracker.began == nil)
    }

    @Test func aQuestionWaitsUntilNobodyLooks() {
        var tracker = NoticeTracker()
        let asks = ChatStatus(kind: .asks, text: "Run it?")
        _ = tracker.next(works(), isSeen: true, at: start)
        #expect(tracker.next(asks, isSeen: true, at: start + 2) == nil)
        #expect(tracker.next(asks, isSeen: false, at: start + 70) == .asks)
        #expect(tracker.next(asks, isSeen: false, at: start + 72) == nil)
        // The next question is another one.
        _ = tracker.next(works(), isSeen: false, at: start + 80)
        #expect(tracker.next(asks, isSeen: false, at: start + 90) == .asks)
        #expect(tracker.next(ChatStatus(kind: .done, since: start + 95), isSeen: true, at: start + 95) == nil)
    }

    @MainActor @Test func theyAreOnUntilTurnedOff() {
        let storage = MemoryStorage(), notices = ChatNotices(storage: storage)
        #expect(notices.isOn)
        notices.isOn = false
        #expect(!ChatNotices(storage: storage).isOn)
    }
}
