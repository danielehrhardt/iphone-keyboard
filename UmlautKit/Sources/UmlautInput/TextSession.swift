import CoreGraphics
import Foundation
import UmlautLanguage
import UmlautLayout
import UmlautServices

/// What the keyboard shows besides its keys.
public struct SessionState: Equatable, Sendable {
    public var layer: KeyboardLayer = .letters
    public var shift: ShiftState = .off
    public var strip: [StripItem] = []
    public var letterPrior: LetterPrior?
    public var tapOffsets: TapMap.Offsets?
}

/// Turns key events into edits: corrections at word ends, glides, shift, smart punctuation, the
/// suggestion strip. One event is one synchronous pass – the text, the next key's hit target
/// and the strip are all up to date when `handle` returns.
public final class TextSession {

    // MARK: Wiring

    public var engine: TypingEngine? { didSet { engineChanged() } }
    public var options = SessionOptions() { didSet { if options != oldValue { engine?.learnsWords = options.learns && options.learnsWords; refresh() } } }
    public var traits = FieldTraits() { didSet { if traits != oldValue { begin() } } }
    /// The keys on screen, set by whoever lays them out.
    public var geometry: KeyboardGeometry? { didSet { geometryChanged() } }
    let tapMap: TapMap?

    public private(set) var state = SessionState()
    /// Called at most once per event, after everything is settled.
    public var onChange: ((SessionState) -> Void)?
    public var onEmoji: (() -> Void)?
    public var onDismiss: (() -> Void)?
    public var onOpenSettings: (() -> Void)?
    public var onGlidePreview: ((String?) -> Void)?
    /// A typed shortcut ("mfg") and what it stands for.
    public var expansion: ((String) -> String?)?
    /// Emoji that go with a word.
    public var emoji: ((String) -> [String])?
    /// For the assistant: a sentence was finished; the cursor rests after a space; anything else.
    public var onSentenceCompleted: ((String) -> Void)?
    public var onWordBoundary: ((String) -> Void)?
    public var onTyping: (() -> Void)?
    /// The host has yet to confirm an edit: call `typingPaused()` after this many seconds, unless
    /// this is called again before.
    public var onEdit: ((TimeInterval) -> Void)?
    var now: () -> TimeInterval {
        get { document.now }
        set { document.now = newValue }
    }

    // MARK: Memory of the last events

    enum Commit: Equatable {
        case glide(text: String, alternates: [String])
        case correction(typed: String, corrected: String, trigger: String)
        case picked
    }

    let document: DocumentMirror
    var lastCommit: Commit?
    /// All readings of the last glide, with their log-probabilities.
    var lastGlide: [(text: String, logProb: Float)] = []
    /// The glided word backspace just took away: whatever the next glide is, it isn't that.
    var deletedGlide: String?
    /// The space at the end was added by a glide or a picked word: punctuation may take its place.
    var autoSpace = false
    private var lastKeyWasSpace = false
    /// The last key was shift, or a space that put a full stop. Its touch may have been meant for a
    /// letter, unless the next one takes its time.
    private var miss: (miss: Miss, time: TimeInterval)?
    private static let missExpires: TimeInterval = 1
    private var shiftTouched = false
    private var shiftIsHeld = false
    /// The symbols were opened with the 123 key: like the system keyboard, a space after a symbol
    /// or an apostrophe goes back to the letters. Not when the field itself asked for them.
    private var returnsToLetters = false
    private var typedSymbol = false

    /// The word as the engine knows it, with the taps behind it.
    var word = ""
    var taps: [Tap] = []
    private var wordContext: TypingContext?
    private var canUnlearnTaps = false
    /// The word a glide or a correction put last. It may still be taken back, so it counts as used
    /// only once the user goes on.
    var guess: [(word: String, context: TypingContext)] = []
    /// What a correction or a shortcut was taken back to: it stays as it is until the word ends.
    private var restored: String?
    /// A word and the full stop after it whose touch may have been meant for the space bar ("die.").
    var doubtfulStop: String?
    /// Corrections taken back while nothing is learned.
    private var takenBack: Set<String> = []
    /// Words a drag on backspace has removed so far, last removed last.
    private var dragged: [String] = []
    /// What the touch-down of the current backspace press removed.
    private var lastDeleted = ""

    public var assistantSentence: (original: String, corrected: String)? { didSet { refresh() } }
    public var assistantContinuations: (context: String, items: [String])? { didSet { refresh() } }
    private var lastSentence: String?

    public init(document: TextDocument, tapMap: TapMap? = nil) {
        self.document = DocumentMirror(document)
        self.tapMap = tapMap
    }

    // MARK: Events

    public func handle(_ event: KeyEvent) {
        if !isDeleting(event) { dragged.removeAll() }
        let last = miss
        miss = nil
        var tap: Tap?
        switch event {
        case .tap(let key, let point):
            tap = press(key.action, key, point)
            // Shift on and off again was no letter.
            if key.action == .shift, last != nil { miss = nil }
            if tap?.point != nil, let last, now() - last.time < Self.missExpires { missBeforeTap = last.miss }
        case .hold(let key): if let action = key.longPressAction { tap = press(action, key, nil) }
        case .alternate(let text, let key): tap = type(text, key: key, at: nil)
        case .shiftSlide(let key):
            guard let c = key.character else { return }
            tap = type(String(c).uppercased(), key: key, at: nil)
        case .glide(let path, let times): glide(path, times)
        case .glideMoved(let path, let times): preview(path, times); return
        case .glideCancelled: onGlidePreview?(nil); return
        case .deleteRepeat(let wordwise): deleteRepeat(wordwise: wordwise)
        case .deleteDrag(let words): dragDelete(to: words)
        case .deleteDragEnded(let words): dragDelete(to: words); dragged.removeAll()
        case .moveCursor(let offset): moveCursor(offset)
        case .shiftDoubleTap: state.shift = .locked; shiftTouched = true
        case .shiftHeld(let down): holdShift(down)
        case .openSettings: onOpenSettings?(); return
        }
        settle(tap)
        missBeforeTap = nil
    }
    private var missBeforeTap: Miss?

    private func isDeleting(_ event: KeyEvent) -> Bool {
        switch event {
        case .deleteRepeat, .deleteDrag, .deleteDragEnded: return true
        default: return false
        }
    }

    /// Returns the tap when it added a character to the word being typed.
    private func press(_ action: KeyAction, _ key: Key, _ point: CGPoint?) -> Tap? {
        switch action {
        case .character(let text): return type(cased(text, key: key), key: key, at: point)
        case .space: space(at: point)
        case .backspace: backspace()
        case .newline: goOn(); finishWord(trigger: "\n"); insert("\n"); lastKeyWasSpace = false; sentenceMayHaveEnded()
        case .shift: toggleShift(at: point)
        case .switchLayer(let layer): open(layer)
        case .emoji: onEmoji?()
        case .dismiss: onDismiss?()
        case .globe: break
        }
        return nil
    }

    /// The host reported a change; returns quickly when it is only catching up with us.
    public func hostTextChanged() {
        guard !document.isEditing else { return document.hostChangedMeanwhile() }
        guard document.hostChanged() else { return }
        // Sent.
        if before.isEmpty, after.isEmpty, !hasSelection { goOn() }
        followHost()
    }

    /// Typing rests: from here on the host's text counts, not what our edits should have made of
    /// it – unless the host is only busy.
    public func typingPaused() {
        if document.hasUnconfirmedEdits { reread() }
    }

    func reread() {
        switch document.reread() {
        case .expected: break
        case .behind(let wait): onEdit?(wait)
        case .news: followHost()
        }
    }

    private func followHost() {
        lastKeyWasSpace = false
        guess.removeAll()
        lastGlide.removeAll()
        switch lastCommit {
        case _ where hasSelection: lastCommit = nil
        case .glide(let text, _) where !before.hasSuffix(text) && !before.hasSuffix(text + " "): lastCommit = nil
        case .correction(_, let corrected, let trigger) where !before.hasSuffix(corrected + trigger): lastCommit = nil
        default: break
        }
        if autoSpace, before.last != " " || hasSelection { autoSpace = false }
        settle(nil)
    }

    /// The keyboard appears, or the field below it changes. The next field may look exactly like the last one.
    public func begin() {
        document.forget()
        forgetLastWord()
        restored = nil
        doubtfulStop = nil
        lastKeyWasSpace = false
        miss = nil
        returnsToLetters = false
        typedSymbol = false
        shiftTouched = false
        shiftIsHeld = false
        state.layer = traits.initialLayer
        state.shift = .off
        settle(nil)
    }

    /// Recomputes everything from the text.
    public func refresh() { update(nil) }

    private func engineChanged() {
        wordContext = nil
        engine?.learnsWords = options.learns && options.learnsWords
        geometryChanged()
    }

    private func geometryChanged() {
        let keyMap = geometry.flatMap { $0.layout.layer == .letters ? KeyMap(geometry: $0) : nil }
        engine?.keyMap = keyMap
        self.keyMap = keyMap
        update(nil)
    }
    private(set) var keyMap: KeyMap?

    // MARK: Text around the cursor

    var before: String { document.state.before }
    var after: String { document.state.after }
    /// What is typed next takes the selection's place, and no word goes on across it.
    var hasSelection: Bool { !document.state.selection.isEmpty }

    /// Quotation marks that open a quote in one language or style and close it in another.
    static let quotes: Set<Character> = ["\"", "“", "”", "‘", "«", "»", "‹", "›"]

    static func isWordCharacter(_ c: Character) -> Bool { c.isLetter || c == "'" || c == "’" || c == "-" }

    var cursorIsInsideWord: Bool {
        guard let next = after.first, Self.isWordCharacter(next) else { return false }
        return before.last.map(Self.isWordCharacter) ?? false
    }

    /// The letters right before the cursor; empty when the cursor stands before or inside a word.
    private func composingWord() -> String {
        if hasSelection { return "" }
        if let next = after.first, Self.isWordCharacter(next) { return "" }
        let text = before
        var start = text.endIndex
        while start > text.startIndex {
            let i = text.index(before: start)
            guard Self.isWordCharacter(text[i]) else { break }
            start = i
        }
        return String(text[start...])
    }

    /// Up to two words before the one being typed, as the language model counts them.
    func context(before text: Substring) -> TypingContext {
        var words: [String] = []
        var end = text.endIndex
        let rules = options.language.rules
        while words.count < 2, end > text.startIndex {
            let i = text.index(before: end)
            let c = text[i]
            if c == " " { end = i; continue }
            if c.isNewline { break }
            if LanguageRules.sentenceTerminators.contains(c) {
                if rules.isSentenceStart(String(text[..<end].suffix(40)) + " ") { break }
                end = i
                continue
            }
            if c == "," { words.append(","); end = i; continue }
            guard Self.isWordCharacter(c) || c.isNumber else {
                if !LanguageRules.openingDelimiters.contains(c) { words.append(TypingContext.other) }
                end = i
                continue
            }
            var start = i
            while start > text.startIndex {
                let p = text.index(before: start)
                guard Self.isWordCharacter(text[p]) || text[p].isNumber else { break }
                start = p
            }
            words.append(String(text[start..<end]))
            end = start
        }
        if words.isEmpty, !isSentenceStart(text) { words = [TypingContext.other] }
        return TypingContext(words.reversed())
    }

    func isSentenceStart(_ text: Substring) -> Bool { options.language.rules.isSentenceStart(String(text.suffix(80))) }

    /// The last word can no longer be undone or replaced.
    func forgetLastWord() {
        lastCommit = nil
        autoSpace = false
        guess.removeAll()
    }

    func insert(_ text: String) { document.insert(text) }
    func delete(_ count: Int) { document.delete(count) }

    // MARK: Typing

    private func cased(_ text: String, key: Key) -> String { key.isLetter && state.shift.isActive ? text.uppercased() : text }

    private func type(_ raw: String, key: Key, at point: CGPoint?) -> Tap? {
        defer { returnToLetters(after: raw) }
        lastKeyWasSpace = false
        let quote = smartQuote(raw), text = quote?.text ?? raw
        if let c = text.first, text.count == 1, LanguageRules.sentenceTerminators.contains(c) || ",;:)]}".contains(c) || Self.quotes.contains(c) {
            if LanguageRules.sentenceTerminators.contains(c) { goOn() }
            // It hugs a glided or picked word: „Hallo “ → „Hallo“.
            if quote?.closes ?? !Self.quotes.contains(c), takeBackAutoSpace() {
                // "usw." was picked with its full stop.
                insert(text == "." && before.last == "." ? " " : text + " ")
                lastCommit = nil
                sentenceMayHaveEnded()
                return nil
            }
            if case .glide = lastCommit { lastCommit = nil }
            autoSpace = false
            let isDoubtful = text == "." && mayHaveMeantSpace(key, at: point)
            finishWord(trigger: text)
            insert(text)
            doubtfulStop = isDoubtful ? LanguageRules.lastToken(of: before) : nil
            return nil
        }
        goOn()
        // The space after the colon was ours: ":(", ";-)".
        if autoSpace, before.hasSuffix(": ") || before.hasSuffix("; "), "(-/\\*|'".contains(text) { _ = takeBackAutoSpace() }
        if case .glide = lastCommit { lastCommit = nil }
        if key.isLetter || !key.isFunction { autoSpace = false }
        insert(text)
        if key.isLetter { shiftConsumed() }
        guard text.count == 1, let c = text.first, Self.isWordCharacter(c) else { return nil }
        return Tap(c, at: point)
    }

    /// The period was hit on the side of the space bar, or after a word that ends no sentence ("die").
    private func mayHaveMeantSpace(_ key: Key, at point: CGPoint?) -> Bool {
        guard let point, state.layer == .letters, correctsWords, !options.justinMode, word.count > 1, word.allSatisfy(\.isLetter),
              let reading = engine?.reading, reading.isKnown || correction != nil, !reading.isAbbreviation,
              !options.language.rules.abbreviations.contains(word.lowercased()),
              let center = geometry?.keyFrame(for: key)?.center else { return false }
        return point.x < center.x || LanguageRules.neverLast.contains(word.lowercased())
    }

    /// `typed` follows a doubtful full stop directly: "die.ukraine". After a real one comes a space.
    private func followsDoubtfulStop(_ typed: String) -> Bool {
        doubtfulStop.map { before.hasSuffix($0 + typed) } ?? false
    }

    /// The full stop before `typed`, which becomes `text`, was a space. Not in an address or a file
    /// name, and a capital by hand starts a sentence unless none can have ended there.
    private func stopWasSpace(before typed: String, becoming text: String) -> Bool {
        guard followsDoubtfulStop(typed), let first = text.split(separator: " ").first, text.count > 1, first.allSatisfy(\.isLetter),
              !LanguageRules.domainEndings.contains(text.lowercased()) else { return false }
        return typed.first?.isUppercase != true || stopIsImpossible
    }
    private var stopIsImpossible: Bool { doubtfulStop.map { LanguageRules.neverLast.contains($0.dropLast().lowercased()) } ?? false }

    /// "solakon.de", "foto.jpg"
    private func isDomainEnding(_ typed: String) -> Bool {
        LanguageRules.domainEndings.contains(typed.lowercased()) && before.hasSuffix("." + typed)
    }

    private func takeBackAutoSpace() -> Bool {
        guard autoSpace, before.last == " " else { return false }
        delete(1)
        return true
    }

    /// „…“ in German, “…” in English; nil keeps the straight quote where corrections are unwelcome.
    /// It closes after a word, or while a quote in the paragraph is still open.
    private func smartQuote(_ raw: String) -> (text: String, closes: Bool)? {
        guard raw == "\"", correctsWords, !options.justinMode else { return nil }
        let (open, close): (Character, Character) = options.language == .german ? ("„", "“") : ("“", "”")
        let text = before
        let followsWord = text.last.map { !($0.isWhitespace || "([{/-–—".contains($0)) } ?? false
        let paragraph = text.split(separator: "\n", omittingEmptySubsequences: false).last ?? ""
        let closes = followsWord || paragraph.filter { $0 == open }.count > paragraph.filter { $0 == close }.count
        return (String(closes ? close : open), closes)
    }

    private func space(at point: CGPoint?) {
        defer { returnToLetters(after: " ") }
        if autoSpace, before.last == " " {
            // The space after a glide or a picked word is already there.
            autoSpace = false
            lastCommit = nil
            lastKeyWasSpace = true
            return
        }
        autoSpace = false
        if options.doubleSpacePeriod, lastKeyWasSpace, before.hasSuffix(" "), let c = before.dropLast().last,
           c.isLetter || c.isNumber || ")\"“”".contains(c) {
            goOn()
            if let point { miss = (Miss(.space, at: point, after: context(before: before[...])), now()) }
            delete(1)
            insert(Self.fullStop)
            lastCommit = nil
            lastKeyWasSpace = false
            sentenceMayHaveEnded()
            return
        }
        if let last = before.last, LanguageRules.sentenceTerminators.contains(last) { goOn() }
        if let point, !word.isEmpty { engine?.endWord(withSpaceAt: point) }
        finishWord(trigger: " ")
        insert(" ")
        lastKeyWasSpace = true
        sentenceMayHaveEnded()
    }

    private func backspace() {
        lastKeyWasSpace = false
        defer { forgetLastWord() }
        switch lastCommit {
        case .glide(let text, _) where before.hasSuffix(text + (autoSpace ? " " : "")):
            lastDeleted = text + (autoSpace ? " " : "")
            delete(lastDeleted.count)
            deletedGlide = text
        case .correction(let typed, let corrected, let trigger) where before.hasSuffix(corrected + trigger):
            lastDeleted = ""
            restore(typed, insteadOf: corrected + trigger)
        case _ where hasSelection:
            // The first step of a drag from here.
            dragged = [document.state.selection]
            lastDeleted = ""
            delete(1)
        default:
            lastDeleted = before.last.map(String.init) ?? ""
            delete(1)
        }
    }

    /// Takes a correction back for good: the typed word is right, and what its taps taught is wrong.
    func restore(_ typed: String, insteadOf text: String) {
        delete(text.count)
        insert(typed)
        doubtfulStop = nil
        // Where only the full stop changed, there is nothing to learn about the word.
        if typed.first != "." || typed.dropFirst() != text.dropFirst().dropLast() {
            rejectCorrection(of: String(typed.drop { $0 == "." || $0 == " " }))
        }
        restored = typed
        guess.removeAll()
        if canUnlearnTaps { tapMap?.undoLastLearning(); canUnlearnTaps = false }
        wordContext = nil
    }

    func rejectCorrection(of typed: String) {
        if options.learns { engine?.rejectCorrection(of: typed) } else { takenBack.insert(typed) }
    }

    private func deleteRepeat(wordwise: Bool) {
        forgetLastWord()
        delete(wordwise && !hasSelection ? max(1, lastWordWithSpace().count) : 1)
    }

    /// The last word with the spaces after it, or the line break: one step of a word-wise deletion.
    private func lastWordWithSpace() -> String {
        let text = before
        if let last = text.last, last.isNewline { return String(last) }
        let words = text.reversed().drop { $0 == " " }.drop { !$0.isWhitespace }
        return String(text.suffix(text.count - words.count))
    }

    private func dragDelete(to words: Int) {
        forgetLastWord()
        if words > 0, dragged.isEmpty, !lastDeleted.isEmpty { insert(lastDeleted); lastDeleted = "" }
        while dragged.count < words {
            let next = lastWordWithSpace()
            guard !next.isEmpty else { break }
            delete(next.count)
            dragged.append(next)
        }
        while dragged.count > words, let last = dragged.popLast() { insert(last) }
    }

    private func moveCursor(_ offset: Int) {
        lastKeyWasSpace = false
        forgetLastWord()
        document.moveCursor(by: offset)
    }

    // MARK: Shift and layers

    private func toggleShift(at point: CGPoint?) {
        if let point { miss = (Miss(.shift, at: point, after: context(before: before.dropLast(word.count))), now()) }
        state.shift = state.shift == .off ? .on : .off
        shiftTouched = true
    }

    private func holdShift(_ down: Bool) {
        guard down != shiftIsHeld else { return }
        shiftIsHeld = down
        shiftTouched = down
        if down, state.shift == .off { state.shift = .on }
        if !down, state.shift == .on { state.shift = .off }
    }

    func shiftConsumed() {
        guard !shiftIsHeld else { return }
        if state.shift == .on { state.shift = .off }
        shiftTouched = false
    }

    private func automaticShift() -> ShiftState {
        if state.shift == .locked { return .locked }
        if shiftIsHeld { return .on }
        if shiftTouched || state.layer != .letters { return state.shift }
        switch traits.capitalization {
        case .all: return .locked
        case .words: return before.last.map(Self.isWordCharacter) ?? false ? .off : .on
        case .sentences: return options.capitalizesSentences && word.isEmpty && isSentenceStart(before[...]) ? .on : .off
        case .none: return .off
        }
    }

    private func open(_ layer: KeyboardLayer) {
        if layer == .letters { returnsToLetters = false } else if state.layer == .letters { returnsToLetters = true }
        typedSymbol = false
        lastKeyWasSpace = false
        shiftTouched = false
        if layer != .letters { state.shift = .off }
        state.layer = layer
    }

    private func returnToLetters(after typed: String) {
        guard returnsToLetters, state.layer != .letters else { return }
        if typed == " " {
            guard typedSymbol else { return }
        } else if typed != "'" && typed != "’" {
            typedSymbol = true
            return
        }
        returnsToLetters = false
        typedSymbol = false
        shiftTouched = false
        state.layer = .letters
    }

    // MARK: Words

    var correctsWords: Bool { options.correctsWords && traits.allowsCorrection }

    /// The shortcut before the cursor: everything since the last space, or the letters alone where
    /// only brackets or quotes open them.
    func typedShortcut() -> (trigger: String, expansion: String)? {
        guard let expansion, !options.justinMode, !hasSelection, !(after.first.map(Self.isWordCharacter) ?? false) else { return nil }
        let text = before
        let token = text[(text.lastIndex(where: \.isWhitespace).map(text.index(after:)) ?? text.startIndex)...]
        guard !token.isEmpty else { return nil }
        if let found = expansion(String(token)), found != token { return (String(token), found) }
        let opening = token.dropLast(word.count)
        guard !word.isEmpty, !opening.isEmpty, opening.allSatisfy(LanguageRules.openingDelimiters.contains),
              let found = expansion(word), found != word else { return nil }
        return (word, found)
    }

    /// A separator ends the word being typed: expand it, correct it, or learn it as it is.
    func finishWord(trigger: String) {
        // The letters a correction would take away may never have arrived: leave the word alone.
        let isStuck = document.isStuck()
        if traits.allowsCorrection, !isStuck, let shortcut = typedShortcut(), shortcut.trigger != restored {
            replace(shortcut.trigger, with: shortcut.expansion)
            lastCommit = .correction(typed: shortcut.trigger, corrected: shortcut.expansion, trigger: trigger)
            canUnlearnTaps = false
            return
        }
        let typed = word
        guard !typed.isEmpty else { return }
        lastCommit = nil
        canUnlearnTaps = false
        if options.justinMode {
            replace(typed, with: Self.justin(like: typed))
            return
        }
        guard traits.allowsSuggestions, let engine else { return }
        let reading = engine.reading
        // An abbreviation: the full stop completes it, or stands for the rest (wahrsch.).
        if trigger == ".", reading.isAbbreviation || correction?.kind == .completion { return }
        if isDomainEnding(typed) { return }
        // "mail.google." goes on with "com".
        if trigger == ".", !stopIsImpossible { doubtfulStop = nil }
        if let correction, reading.literal == typed, correction.text != typed,
           let (old, new) = replacement(of: typed, by: trigger == "." && correction.text.hasSuffix(".") ? String(correction.text.dropLast()) : correction.text) {
            if isStuck { return }
            replace(old, with: new)
            lastCommit = .correction(typed: old, corrected: new, trigger: trigger)
            guess = contexts(of: correction.text)
            canUnlearnTaps = learnTaps(typed: old, meant: correction.text)
        } else if reading.isKnown, reading.literal == typed, stopWasSpace(before: typed, becoming: typed), !isStuck {
            replace("." + typed, with: " " + typed)
            lastCommit = .correction(typed: "." + typed, corrected: " " + typed, trigger: trigger)
            guess = contexts(of: typed)
        } else {
            learn(typed)
            learnTaps(typed: typed, meant: typed)
        }
    }

    /// What a separator would make of the word being typed.
    var correction: Candidate? {
        guard correctsWords, !isDomainEnding(word), let correction = engine?.reading.correction else { return nil }
        return takenBack.contains(replacement(of: word, by: correction.text)?.old ?? word) ? nil : correction
    }

    /// What changes in the text when a word from the engine takes the place of the typed one. That
    /// can go beyond it: to the word before when both turned out to be one, or to the full stop
    /// that was a letter of it. nil when that isn't there.
    func replacement(of typed: String, by text: String) -> (old: String, new: String)? {
        let reading = engine?.reading
        let candidate = reading?.correction?.text == text ? reading?.correction : reading?.candidates.first { $0.text == text }
        switch candidate?.kind {
        case .joined:
            guard let previous = wordContext?.words.last, before.hasSuffix(previous + " " + typed) else { return nil }
            return (previous + " " + typed, text)
        case .continued:
            return before.hasSuffix(Self.fullStop + typed) ? (Self.fullStop + typed, " " + text) : nil
        default: return stopWasSpace(before: typed, becoming: text) ? ("." + typed, " " + text) : (typed, text)
        }
    }
    /// What the second of two spaces makes of the first.
    static let fullStop = ". "

    func replace(_ old: String, with new: String) {
        guard old != new else { return }
        // Only the part that differs goes through the host: "Wahrscheinlcih" keeps its beginning.
        let common = new.commonPrefix(with: old, options: .literal).count
        delete(old.count - common)
        insert(String(new.dropFirst(common)))
    }

    /// Tells the engine that the user means what now ends the text.
    func learn(_ text: String, endingWithSpace: Bool = false) {
        for (word, context) in contexts(of: text, endingWithSpace: endingWithSpace) { engine?.commit(word, after: context) }
    }

    /// The next word starts or the sentence ends: the last guess was right.
    func goOn() {
        for (word, context) in guess { engine?.commit(word, after: context) }
        guess.removeAll()
    }

    /// What now ends the text, word by word (a split or a glide can be several); empty where nothing is learned.
    func contexts(of text: String, endingWithSpace: Bool = false) -> [(word: String, context: TypingContext)] {
        guard traits.allowsCorrection, !options.justinMode else { return [] }
        var context = context(before: before.dropLast(text.count + (endingWithSpace ? 1 : 0)))
        return text.split(separator: " ").map { part in
            defer { context = TypingContext(context.words + [String(part)]) }
            return (String(part), context)
        }
    }

    @discardableResult
    func learnTaps(typed: String, meant: String) -> Bool {
        guard options.learns, options.usesTapMap, let tapMap, let keyMap, traits.allowsCorrection, taps.count == typed.count else { return false }
        let points = taps.map { $0.point ?? CGPoint(x: CGFloat.nan, y: CGFloat.nan) }
        let samples = TapMap.samples(taps: points, typed: typed, committed: meant, keyMap: keyMap)
        guard !samples.isEmpty else { return false }
        tapMap.learn(samples, keyMap: keyMap)
        return true
    }

    static func justin(like typed: String) -> String {
        let letters = typed.filter(\.isLetter)
        return letters.count > 1 && letters.allSatisfy(\.isUppercase) ? "JUSTIN" : "Justin"
    }

    private func sentenceMayHaveEnded() {
        guard let onSentenceCompleted, traits.allowsCorrection, !options.justinMode,
              let found = AIText.lastSentence(in: before), found.sentence != lastSentence else { return }
        lastSentence = found.sentence
        onSentenceCompleted(found.sentence)
    }

    // MARK: After every event

    /// The last step of every event. The assistant hears of nothing else: its answers come in through `refresh()`.
    func settle(_ tap: Tap?) {
        update(tap)
        if word.isEmpty, lastKeyWasSpace || autoSpace, traits.allowsCorrection { onWordBoundary?(before) } else { onTyping?() }
        if document.hasUnconfirmedEdits { onEdit?(DocumentMirror.answerTime) }
    }

    /// Brings the engine, shift and strip in line with the text and reports once.
    private func update(_ tap: Tap?) {
        let old = reported
        if restored != nil, before.last?.isWhitespace ?? true { restored = nil }
        follow(composingWord(), tap)
        state.shift = automaticShift()
        let helps = traits.allowsSuggestions && state.layer == .letters && !options.justinMode
        state.letterPrior = helps && !cursorIsInsideWord ? engine?.letterPrior : nil
        state.tapOffsets = options.usesTapMap && state.layer == .letters ? keyMap.flatMap { tapMap?.offsets(for: $0) } : nil
        if state.layer == .letters { engine?.tapOffsets = state.tapOffsets }
        state.strip = strip()
        if state != old { reported = state; onChange?(state) }
    }
    private var reported: SessionState?

    /// Keeps the engine on the word before the cursor, incrementally where it can.
    private func follow(_ composing: String, _ tap: Tap?) {
        guard traits.allowsSuggestions else { word = composing; taps.removeAll(); wordContext = nil; return }
        let context = followsDoubtfulStop(composing)
            ? context(before: before.dropLast(composing.count + 1) + " ")
            : context(before: before.dropLast(composing.count))
        defer { word = composing; wordContext = context }
        if context == wordContext {
            if composing == word { return }
            if let tap, composing.count == word.count + 1, composing.last == tap.character, composing.hasPrefix(word) {
                if let missBeforeTap { engine?.mayHaveMissed(missBeforeTap) }
                engine?.append(tap)
                taps.append(tap)
                return
            }
            if composing.count == word.count - 1, word.hasPrefix(composing), !composing.isEmpty {
                engine?.removeLast()
                if !taps.isEmpty { taps.removeLast() }
                return
            }
        }
        if composing.isEmpty {
            taps.removeAll()
            engine?.beginWord(context)
        } else if let tap, composing.count == 1 {
            taps = [tap]
            engine?.beginWord(context)
            if let missBeforeTap { engine?.mayHaveMissed(missBeforeTap) }
            engine?.append(tap)
        } else {
            taps = composing.map { Tap($0) }
            engine?.resumeWord(composing, context)
        }
    }
}
