import Foundation

/// The host's text as the keyboard reaches it: `UITextDocumentProxy` in the extension, a text
/// view in the app, a string in tests.
public protocol TextDocument: AnyObject {
    var textBefore: String { get }
    var textAfter: String { get }
    var selectedText: String? { get }
    func insert(_ text: String)
    func deleteBackward()
    func moveCursor(by offset: Int)
}

extension TextDocument {
    /// `offset` characters from the cursor in the UTF-16 units UIKit counts text positions in, so a
    /// step never ends inside an emoji.
    public func utf16Offset(_ offset: Int) -> Int {
        offset < 0 ? -textBefore.suffix(-offset).utf16.count : ((selectedText ?? "") + textAfter).prefix(offset).utf16.count
    }
}

/// The keyboard's own view of the text around the cursor or the selection.
///
/// Reading the host is a round trip to another process: it blocks while the host is busy, and
/// right after an edit it may still return the text from before. So a key press never reads.
/// Every edit is applied here and sent to the host; the host is only read when it reports a
/// change, and then the report is matched against the states our own edits went through, or when
/// typing pauses. A host that still shows one of those states is busy, unless it takes too long:
/// then it has refused the rest.
/// A class: a text view in the same process reports back while our edit is still being applied.
final class DocumentMirror {

    struct State: Equatable {
        var before: String
        /// Only the host selects; an edit of ours replaces or removes the selection.
        var selection = ""
        var after: String

        /// Whether the host shows this state. Hosts may hand out a shorter or longer window of a
        /// long text, so a long enough common ending counts as the same text.
        func matches(_ host: State) -> Bool {
            guard after == host.after, selection == host.selection else { return false }
            if before == host.before { return true }
            let (short, long) = before.utf8.count < host.before.utf8.count ? (before, host.before) : (host.before, before)
            return short.utf8.count >= 24 && long.hasSuffix(short)
        }
    }

    /// What the host showed when typing paused.
    enum Reading {
        /// What our edits should have made of its text, as far as it tells.
        case expected
        /// A state from before some of them: ask again after this time.
        case behind(TimeInterval)
        /// Something else, and that is right.
        case news
    }

    private let document: TextDocument
    /// The state last read from the host, then one per edit since and when that was sent. A slow
    /// host works through them in order and reports several keystrokes late.
    private var history: [(state: State, sent: TimeInterval)] = []
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// When the host last reported to have taken an edit; nil while it never has.
    private var lastTaken: TimeInterval?
    /// Some hosts never tell what their text is. Until one has shown some, our own copy is the best there is.
    private var hasShownText = false
    private var isSilent: Bool { !hasShownText && lastTaken == nil }
    /// A host answers within this time, unless it hangs or has refused the edit.
    static let answerTime: TimeInterval = 0.3
    /// A host that hangs takes the edits after all, usually within a second. After this time it has refused them.
    private static let patience: TimeInterval = 1.2
    /// Room for a long word-wise delete or a replaced paragraph the host is still working through.
    private static let limit = 512
    /// An edit of ours is being applied; a host that reports it synchronously is not news.
    private(set) var isEditing = false

    init(_ document: TextDocument) { self.document = document }

    var state: State {
        if let last = history.last { return last.state }
        let read = read()
        history = [(read, now())]
        return read
    }

    /// Whether the host has yet to report some of our edits.
    var hasUnconfirmedEdits: Bool { history.count > 1 }

    /// Whether the host leaves edits unanswered for longer than it should: they may never arrive.
    /// No report is no answer yet: iOS shows our own edits right away without reporting them.
    func isStuck() -> Bool {
        guard isOverdue else { return false }
        let shown = read()
        if isSilent { return false }
        _ = confirm(shown)
        return !(history.last?.state.matches(shown) ?? true)
    }

    private var isOverdue: Bool {
        hasUnconfirmedEdits && now() - max(lastTaken ?? 0, history[1].sent) > Self.answerTime
    }

    private func read() -> State {
        let read = State(before: document.textBefore, selection: document.selectedText ?? "", after: document.textAfter)
        if read != State(before: "", after: "") { hasShownText = true }
        return read
    }

    var selectedText: String? { document.selectedText }

    /// The next access reads the host: a new field may look exactly like the last one.
    func forget() {
        history.removeAll(keepingCapacity: true)
        hasShownText = false
        lastTaken = nil
    }

    /// The host reports a change while our edit is being applied. When it shows that one, it has them all.
    func hostChangedMeanwhile() {
        let read = read()
        guard let last = history.last, last.state.matches(read) else { return }
        history = [(read, now())]
        lastTaken = now()
    }

    /// The host reported a change. Returns true when the text is not one of ours, i.e. somebody
    /// else edited it or moved the cursor. A state that occurs twice ("ab", "abc", ⌫, "ab") is
    /// taken for the older one: the host cannot be ahead of the edits in between.
    func hostChanged() -> Bool {
        let read = read()
        if isSilent || confirm(read) { return false }
        history = [(read, now())]
        return true
    }

    /// Whether the host shows one of our states. The edits up to there have arrived.
    private func confirm(_ read: State) -> Bool {
        guard let i = history.firstIndex(where: { $0.state.matches(read) }) else { return false }
        if i > 0 { lastTaken = now() }
        history.removeFirst(i)
        return true
    }

    /// Reads the host again, without a report. A state that occurs twice may be the older one here too.
    func reread() -> Reading {
        let read = read()
        if isSilent || confirm(read), hasUnconfirmedEdits, let last = history.last {
            let waited = now() - last.sent
            if waited < Self.patience - 0.01 { return .behind(max(Self.answerTime, min(waited, Self.patience - waited))) }
        }
        if isSilent { return .expected }
        let isExpected = history.last?.state.matches(read) ?? false
        history = [(read, now())]
        return isExpected ? .expected : .news
    }

    /// Takes the place of the selection, if there is one.
    func insert(_ text: String) {
        guard !text.isEmpty else { return }
        var next = state
        next.before += text
        next.selection = ""
        apply(next) { $0.insert(text) }
    }

    /// One state per character: a host that catches up reports each of them. A selection counts as
    /// one character, that is how the host deletes it.
    func delete(_ count: Int) {
        for _ in 0..<count {
            var next = state
            if !next.selection.isEmpty { next.selection = "" }
            else if next.before.popLast() == nil { document.deleteBackward(); return }
            apply(next) { $0.deleteBackward() }
        }
    }

    /// Counts from the start of a selection.
    func moveCursor(by offset: Int) {
        var next = state
        next.after = next.selection + next.after
        next.selection = ""
        if offset > 0 {
            let moved = next.after.prefix(offset)
            next.before += moved
            next.after.removeFirst(moved.count)
        } else {
            let moved = String(next.before.suffix(-offset))
            next.before.removeLast(moved.count)
            next.after = moved + next.after
        }
        apply(next) { $0.moveCursor(by: offset) }
    }

    private func apply(_ next: State, _ edit: (TextDocument) -> Void) {
        history.append((next, now()))
        if history.count > Self.limit { history.removeFirst(history.count - Self.limit) }
        isEditing = true
        edit(document)
        isEditing = false
        // A message may be sent before the first pause: know by then that this host shows its text.
        if !hasShownText, history.count == 2 { _ = read() }
    }
}
