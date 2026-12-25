import Foundation
import UmlautLayout

/// Words, pairs and triples of words this user writes, one dictionary for all languages in the app
/// group container. The keyboard and the app each hold an instance: changes are kept apart until
/// they are on disk, so those the other process made in between are merged rather than overwritten.
/// The files don't know in which order the words were typed, nor what followed what only once:
/// whole sentences can't be put together from them. Thread-safe.
public final class PersonalDictionary: @unchecked Sendable {

    public struct Entry: Codable, Hashable, Sendable {
        public var word: String
        public var count: Int
        public var lastUsed: Date
        /// Uses, each worth half as much after `Tuning.halfLife`. Files from Umlaut 1 have none.
        var weight: Double?
    }

    public enum Tuning {
        /// A word joins the vocabulary the second time it is left in a text: typos rarely repeat.
        public static let learnThreshold = 2
        public static let maxWords = 5000
        /// Pairs, and as many triples.
        static let maxFollowers = 16_000
        /// Of those that were used once.
        static let maxSeen = 2 * maxFollowers
        /// Bytes after which the journal goes into the main file.
        static let maxJournal = 64 << 10
        static let halfLife: TimeInterval = 120 * 24 * 3600
        /// Uses that count as the rest of the language: a word used twice is as likely as a rare
        /// dictionary word, one used daily as a common one.
        static let backgroundUses = 200_000.0
        /// Occurrences of a context after which its personal followers count half.
        static let pairDoubt = 6.0
        static let tripleDoubt = 2.0
    }

    /// What is in the main file.
    fileprivate struct Store: Codable {
        /// Of the fingerprints. Without one everything is as typed: in the memory for a moment, and
        /// in files from before there were any.
        var key: Data?
        var words: [String: Entry] = [:]
        /// What followed a word, and ("a b") two words, at least twice.
        var bigrams: [String: [String: Double]] = [:]
        var trigrams: [String: [String: Double]] = [:]
        /// The pairs and triples used once.
        var seen = Fingerprints()
        /// Removed by the user: never learned again.
        var blocked = Fingerprints()
        /// The same in a file without a key.
        var oldBlocked: Set<String> = []
        /// Never corrected: in lowercase what was corrected and the correction taken back, as
        /// spelled what was added by hand ("codext" still becomes Codext).
        var rejected: Set<String> = []
        /// Other files whose words are already in here.
        var imported: Set<String> = []
        /// The moment the weights are true for.
        var agedAt: Date?
        /// The name of the journal with the changes since; in a journal its own.
        var journal: String?

        private enum CodingKeys: String, CodingKey {
            case key, words, bigrams, trigrams, seen, blocked = "deleted", rejected, imported, agedAt, journal
        }

        private enum OldKeys: CodingKey { case blocked }

        init(key: Data? = nil) { self.key = key }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            key = try c.decodeIfPresent(Data.self, forKey: .key)
            words = try c.decode([String: Entry].self, forKey: .words)
            bigrams = try c.decodeIfPresent([String: [String: Double]].self, forKey: .bigrams) ?? [:]
            trigrams = try c.decodeIfPresent([String: [String: Double]].self, forKey: .trigrams) ?? [:]
            seen = try c.decodeIfPresent(Fingerprints.self, forKey: .seen) ?? Fingerprints()
            blocked = try c.decodeIfPresent(Fingerprints.self, forKey: .blocked) ?? Fingerprints()
            oldBlocked = try decoder.container(keyedBy: OldKeys.self).decodeIfPresent(Set<String>.self, forKey: .blocked) ?? []
            rejected = try c.decodeIfPresent(Set<String>.self, forKey: .rejected) ?? []
            imported = try c.decodeIfPresent(Set<String>.self, forKey: .imported) ?? []
            agedAt = try c.decodeIfPresent(Date.self, forKey: .agedAt)
            journal = try c.decodeIfPresent(String.self, forKey: .journal)
        }
    }

    /// Changes added up, not one after the other: a journal of them must not tell what was typed.
    fileprivate struct Changes: Codable {
        /// Goes first: nothing from before counts.
        var forgetsAll = false
        /// Then these words are forgotten and blocked,
        var removed: Set<String> = []
        /// (the same in the journal)
        var deleted = Fingerprints()
        /// these no longer blocked,
        var added: Set<String> = []
        /// and these uses and rejections come on top.
        var store = Store()

        private enum CodingKeys: CodingKey { case forgetsAll, deleted, added, store }
        private enum OldKeys: CodingKey { case removed }

        init(forgetsAll: Bool = false, removed: Set<String> = []) {
            self.forgetsAll = forgetsAll
            self.removed = removed
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            forgetsAll = try c.decode(Bool.self, forKey: .forgetsAll)
            deleted = try c.decodeIfPresent(Fingerprints.self, forKey: .deleted) ?? Fingerprints()
            removed = try decoder.container(keyedBy: OldKeys.self).decodeIfPresent(Set<String>.self, forKey: .removed) ?? []
            added = try c.decode(Set<String>.self, forKey: .added)
            store = try c.decode(Store.self, forKey: .store)
        }

        /// Added by hand, or taken back from a correction: known at once.
        mutating func add(_ word: String) {
            store.words[word] = Entry(word: word, count: Tuning.learnThreshold, lastUsed: Date(), weight: Double(Tuning.learnThreshold))
            added.insert(word)
        }
    }

    private let files: PersonalFiles?
    private let legacyURLs: [URL]
    private let packs: @Sendable () -> [LanguagePack]
    private let lock = NSLock()
    /// Held while files are read and written; never taken while `lock` is held.
    private let fileLock = NSLock()
    private var contents = Contents()
    /// Changes that are not in the files yet.
    private var pending = Changes()
    /// What was read of the files.
    private var position = PersonalFiles.Position()
    private var saveScheduled = false

    /// `legacy`: files from Umlaut 1 (one per language) whose words are taken over once.
    /// `packs`: tells which of those words are in no dictionary.
    /// `inBackground`: returns at once; the words are there a moment later.
    public init(fileURL: URL?, importing legacy: [URL] = [], packs: @escaping @Sendable () -> [LanguagePack] = { [] }, inBackground: Bool = false) {
        files = fileURL.map(PersonalFiles.init)
        legacyURLs = legacy
        self.packs = packs
        if inBackground {
            DispatchQueue.global(qos: .userInitiated).async { self.synchronize() }
        } else {
            synchronize()
        }
    }

    public static func shared(appGroup: String) -> PersonalDictionary {
        let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
        let main = KeyboardLanguage.german.userLexiconFileName
        let others = KeyboardLanguage.allCases.map(\.userLexiconFileName).filter { $0 != main }
        return PersonalDictionary(fileURL: directory?.appendingPathComponent(main),
                                  importing: others.compactMap { directory?.appendingPathComponent($0) },
                                  packs: { KeyboardLanguage.allCases.compactMap { try? LanguagePack.bundled($0) } }, inBackground: true)
    }

    /// The process-wide instance backed by the app group.
    public static let standard = PersonalDictionary.shared(appGroup: AppGroup.identifier)

    // MARK: The word list

    /// Every word seen so far, most used first; `isLearned` tells which ones take part in typing.
    public var allWords: [Entry] {
        locked { contents.store.words.values.sorted { ($0.count, $0.lastUsed, $1.word) > ($1.count, $1.lastUsed, $0.word) } }
    }

    /// Pairs and triples.
    var followerCounts: [Int] { locked { contents.followers } }
    var seenCount: Int { locked { contents.store.seen.values.count } }

    public func isLearned(_ word: String) -> Bool { locked { contents.index[word] != nil } }

    /// Whether the user removed the word from the dictionary.
    public func isBlocked(_ word: String) -> Bool { locked { contents.store.isBlocked(word) } }

    /// Whether the user took back a correction of this word, or added it.
    public func isRejected(_ word: String) -> Bool {
        let key = word.lowercased()
        return locked { contents.store.rejected.contains(key) || contents.store.rejected.contains(word) }
    }

    /// Learns a word at once; it is never corrected.
    public func add(_ word: String) {
        var changes = Changes()
        changes.add(word)
        changes.store.rejected = [word]
        perform(changes)
    }

    /// Forgets a word for good.
    public func remove(_ word: String) { perform(Changes(removed: [word])) }

    public func removeAll() { perform(Changes(forgetsAll: true)) }

    // MARK: Learning

    /// The user left `word` in a text after `previous` (up to two words, oldest first).
    public func learn(_ word: String, after previous: [String] = []) {
        guard Self.isLearnable(word), !isBlocked(word) else { return }
        var changes = Changes()
        changes.store.words[word] = Entry(word: word, count: 1, lastUsed: Date(), weight: 1)
        // Back to what may not be learned, such as a password.
        let context = previous.suffix(2).reversed().prefix { Self.isContext($0) && !isBlocked($0) }.reversed()
        if let last = context.last { changes.store.bigrams[last] = [word: 1] }
        if context.count > 1 { changes.store.trigrams[context.joined(separator: " ")] = [word: 1] }
        perform(changes)
    }

    /// The user took back a correction: `typed` is right. It is only added to the words while
    /// `learning`.
    public func rejectCorrection(of typed: String, learning: Bool = true) {
        var changes = Changes()
        if learning, Self.isLearnable(typed) { changes.add(typed) }
        changes.store.rejected = [typed.lowercased()]
        perform(changes)
    }

    static func isLearnable(_ word: String) -> Bool {
        guard (2...40).contains(word.count), word.allSatisfy({ $0.isLetter || $0 == "-" || $0 == "'" || $0 == "’" }) else { return false }
        // Long mixed-case runs look like passwords and identifiers.
        let capitals = word.filter(\.isUppercase).count
        return word.count <= 8 || capitals <= 2 || capitals == word.count
    }

    /// Also a comma, and a letter: "I am", "à Paris".
    fileprivate static func isContext(_ word: String) -> Bool {
        word == "," || isLearnable(word) || word.count == 1 && word.allSatisfy(\.isLetter)
    }

    // MARK: For the decoders

    /// A learned word as the decoders need it.
    public struct LearnedWord: Sendable {
        public let text: String
        /// One key code per letter.
        public let codes: [UInt8]
        public let logProb: Float
    }

    /// Words learned since the caller last asked: from `index` on while `epoch` is the current one,
    /// else all of them. Pass the returned epoch and the new total the next time.
    public func learnedWords(from index: Int = 0, epoch known: Int = -1) -> (epoch: Int, words: [LearnedWord]) {
        locked {
            let start = known == contents.epoch ? min(index, contents.learned.count) : 0
            return (contents.epoch, contents.learned[start...].map { LearnedWord(text: $0, codes: KeyAlphabet.codes($0), logProb: logProb($0)) })
        }
    }

    /// Learned words that followed these words before, by position in the learned words, with
    /// P(word | context) as far as this user's own texts tell. A file loaded in the meantime puts
    /// the words in another order: check the epoch afterwards.
    func followers(of previous: [String]) -> [(index: Int, probability: Float)] {
        guard let last = previous.last else { return [] }
        return locked {
            var out: [Int: Double] = [:]
            func add(_ list: [String: Double]?, doubt: Double) {
                guard let list else { return }
                let total = list.values.reduce(0, +) + doubt
                for (word, weight) in list { if let i = contents.index[word] { out[i, default: 0] += 0.5 * weight / total } }
            }
            add(contents.store.bigrams[last], doubt: Tuning.pairDoubt)
            if previous.count > 1 { add(contents.store.trigrams[previous.suffix(2).joined(separator: " ")], doubt: Tuning.tripleDoubt) }
            return out.map { ($0.key, Float($0.value)) }
        }
    }

    /// Position and current log-probability of a learned word.
    func learnedWord(_ word: String) -> (index: Int, logProb: Float)? {
        locked { contents.index[word].map { ($0, logProb(word)) } }
    }

    /// Caller holds the lock.
    private func logProb(_ word: String) -> Float {
        Float(log(max(contents.store.words[word]?.weight ?? 1, 0.5) / (contents.totalWeight + Tuning.backgroundUses)))
    }

    // MARK: Changes

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    private func perform(_ changes: Changes) {
        lock.lock()
        contents.add(changes)
        if files != nil { pending.add(changes) }
        let schedules = files != nil && !saveScheduled
        if schedules { saveScheduled = true }
        lock.unlock()
        guard schedules else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) { [weak self] in self?.save() }
    }

    /// Takes the pending changes to write them; what comes in from now on is kept apart.
    private func takePending() -> Changes {
        locked {
            defer { pending = Changes() }
            return pending
        }
    }

    /// They could not be written.
    private func putBack(_ changes: Changes) {
        var changes = changes
        locked {
            changes.add(pending)
            pending = changes
        }
    }

    /// The words, and what is worked out from them.
    private struct Contents {
        var store = Store()
        /// Learned words in the order they were learned; only grows as long as `epoch` stays the same.
        private(set) var learned: [String] = []
        private(set) var index: [String: Int] = [:]
        private(set) var totalWeight = 0.0
        /// How many pairs and triples there are.
        private(set) var followers = [0, 0]
        private static let tables = [\Store.bigrams, \Store.trigrams]
        var epoch = 0

        init(_ store: Store = Store(key: Fingerprints.newKey())) {
            self.store = store
            rebuild()
        }

        mutating func add(_ changes: Changes) {
            func followers(_ table: KeyPath<Store, [String: [String: Double]]>) -> Int {
                changes.store[keyPath: table].keys.reduce(0) { $0 + (store[keyPath: table][$1]?.count ?? 0) }
            }
            let before = Self.tables.map(followers)
            store.add(changes)
            guard !changes.forgetsAll, changes.removed.isEmpty else { return rebuild() }
            for (i, table) in Self.tables.enumerated() { self.followers[i] += followers(table) - before[i] }
            for (word, use) in changes.store.words {
                guard let e = store.words[word] else { continue }
                totalWeight += use.weight ?? 0
                if e.count >= Tuning.learnThreshold, index[word] == nil {
                    index[word] = learned.count
                    learned.append(word)
                }
            }
            prune()
        }

        private mutating func rebuild() {
            learned = store.words.values.filter { $0.count >= Tuning.learnThreshold }.sorted { ($0.count, $1.word) > ($1.count, $0.word) }.map(\.word)
            index = Dictionary(uniqueKeysWithValues: learned.enumerated().map { ($1, $0) })
            totalWeight = store.words.values.reduce(0) { $0 + ($1.weight ?? 0) }
            followers = Self.tables.map { store[keyPath: $0].values.reduce(0) { $0 + $1.count } }
            epoch += 1
        }

        /// Drops the least used quarter of whatever outgrew its bound.
        mutating func prune() {
            if store.seen.values.count > Tuning.maxSeen { store.seen.values = Set(store.seen.values.prefix(Tuning.maxSeen * 3 / 4)) }
            if store.words.count > Tuning.maxWords {
                let kept = store.words.values.sorted { ($0.weight ?? 0, $0.lastUsed) > ($1.weight ?? 0, $1.lastUsed) }.prefix(Tuning.maxWords * 3 / 4)
                store.words = Dictionary(uniqueKeysWithValues: kept.map { ($0.word, $0) })
                rebuild()
            }
            for (i, table) in Self.tables.enumerated() where followers[i] > Tuning.maxFollowers {
                let weights = store[keyPath: table].values.flatMap(\.values).sorted(by: >)
                let kept = Tuning.maxFollowers * 3 / 4, last = weights[kept - 1]
                var equals = kept - weights.firstIndex(of: last)!
                store[keyPath: table] = store[keyPath: table].compactMapValues { list in
                    let rest = list.filter {
                        if $0.value == last { equals -= 1 }
                        return $0.value > last || $0.value == last && equals >= 0
                    }
                    return rest.isEmpty ? nil : rest
                }
                followers[i] = kept
            }
        }
    }

    // MARK: Files

    /// nil when there is a file but it can't be read now (a locked phone): it must not be replaced.
    private static func read(_ url: URL) -> Store? {
        guard FileManager.default.fileExists(atPath: url.path) else { return Store() }
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        if let store = try? decoder.decode(Store.self, from: data) { return store }
        // Damaged: start over, but leave the bytes where they can be looked at.
        return PersonalFiles(main: url).setAside(data) ? Store() : nil
    }

    /// Sorted, and without a time finer than the day: the files tell which words this user writes,
    /// not when or one after the other.
    private static func encode(_ value: some Encodable) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.day.timeIntervalSince1970)
        }
        return try? encoder.encode(value)
    }

    /// The changes in a journal, if it is the one with this name.
    private static func changes(in data: Data, name: String?) -> Changes? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let name, let changes = try? decoder.decode(Changes.self, from: data), changes.store.journal == name else { return nil }
        return changes
    }

    /// Takes over what is in the files, plus the changes that are not in them yet. Typing goes on
    /// meanwhile: `lock` is only held to change places. `rewriting`: everything goes into a new main
    /// file, and the journal goes away; so it does without being asked when there is no file with a
    /// key yet. False when the files can't be read or written at the moment.
    @discardableResult
    private func load(rewriting: Bool = false) -> Bool {
        guard let files else { return true }
        let waiting = takePending()
        var isWritten = false
        defer { if !isWritten { putBack(waiting) } }
        for _ in 0..<5 {
            var position = files.position
            guard var store = Self.read(files.main), let journal = files.journalData() else { return false }
            // Written anew between one file and the other.
            guard files.position.date == position.date else { continue }
            let isKnown = locked { position == self.position }
            let isOld = store.key == nil
            let key = store.key ?? locked { contents.store.key! }
            if isOld { store.clean(key) }
            for url in legacyURLs where !store.imported.contains(url.lastPathComponent) {
                guard FileManager.default.fileExists(atPath: url.path), var other = Self.read(url) else { continue }
                other.clean(key)
                store.merge(other)
                store.imported.insert(url.lastPathComponent)
            }
            store.protectOldWords(packs)
            store.age(to: Date().day)
            if var changes = Self.changes(in: journal, name: store.journal) {
                if isOld { changes.store.clean(key) }
                store.add(changes)
            }
            store.add(waiting)
            var fresh = Contents(consume store)
            fresh.prune()
            if rewriting || isOld {
                fresh.store.journal = UUID().uuidString
                if let data = Self.encode(fresh.store), let new = files.replace(position, with: data) {
                    position = new
                    isWritten = true
                    for url in legacyURLs where fresh.store.imported.contains(url.lastPathComponent) { try? FileManager.default.removeItem(at: url) }
                } else if files.position != position {
                    continue
                } else if rewriting {
                    return false
                } else {
                    fresh.store.journal = nil
                }
            }
            locked {
                self.position = position
                // The engine would have to take in all words again for nothing.
                if rewriting, isKnown, !isOld { return contents.store.journal = fresh.store.journal }
                fresh.add(pending)
                fresh.epoch = contents.epoch + 1
                swap(&contents, &fresh)
            }
            return true
        }
        return false
    }

    private func synchronize() {
        fileLock.lock(); defer { fileLock.unlock() }
        load()
    }

    /// Picks up what the other process (app ↔ keyboard) wrote. Costs two file attribute lookups
    /// when nothing changed. `inBackground`: returns at once; until the files are read, the words
    /// known so far do.
    public func reloadIfChanged(inBackground: Bool = false) {
        guard let files else { return }
        guard !inBackground else { return DispatchQueue.global(qos: .userInitiated).async { self.reloadIfChanged() } }
        fileLock.lock(); defer { fileLock.unlock() }
        if files.position != locked({ position }) { load() }
    }

    /// Writes pending changes in the background, also when the process is about to be suspended.
    /// Happens by itself a second after a change. `folding`: see `saveNow`.
    public func save(folding: Bool = false) {
        #if os(iOS)
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Personal words") { expired in
            // No time left: the next change or the next save takes them along.
            if expired { self.locked { self.saveScheduled = false } } else { self.saveNow(folding: folding) }
        }
        #else
        DispatchQueue.global(qos: .utility).async { self.saveNow(folding: folding) }
        #endif
    }

    /// Writes pending changes and returns when they are on disk. `folding`: also puts the journal
    /// into the main file, so that what was just typed doesn't stay by itself.
    public func saveNow(folding: Bool = false) {
        guard let files else { return }
        fileLock.lock(); defer { fileLock.unlock() }
        locked { saveScheduled = false }
        writeChanges(files)
        if folding, files.position.journalSize > 0 { load(rewriting: true) }
    }

    private func writeChanges(_ files: PersonalFiles) {
        for _ in 0..<5 {
            let (all, known, waiting) = locked { () -> (Store, PersonalFiles.Position, Changes) in
                defer { pending = Changes() }
                return (contents.store.excerpt(for: pending), position, pending)
            }
            guard !waiting.isEmpty else { return }
            guard let name = all.journal, files.position.journalSize < Tuning.maxJournal, !waiting.forgetsAll else {
                putBack(waiting)
                if load(rewriting: true), waiting.forgetsAll { removeOldFiles() }
                return
            }
            let written = files.changeJournal(of: known.date) { old in
                var changes = Self.changes(in: old, name: name) ?? Changes()
                changes.store.key = all.key
                changes.add(waiting, knowing: all)
                changes.store.journal = name
                return Self.encode(changes)
            }
            if let (before, after) = written {
                let isKnown = locked {
                    guard position == before else { return false }
                    position = after
                    return true
                }
                // Else the other process wrote something, too.
                if !isKnown { load() }
                return
            }
            putBack(waiting)
            guard files.position.date != known.date, load() else { return }
        }
    }

    private func removeOldFiles() {
        guard let files else { return }
        for url in legacyURLs + ([files.main] + legacyURLs).map({ $0.appendingPathExtension("damaged") }) {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

private extension Date {
    /// The start of the day (UTC).
    var day: Date { Date(timeIntervalSince1970: (timeIntervalSince1970 / 86_400).rounded(.down) * 86_400) }
}

private extension PersonalDictionary.Changes {

    var isEmpty: Bool { !forgetsAll && removed.isEmpty && store.words.isEmpty && store.rejected.isEmpty }

    /// `all`: what is known from elsewhere, when these are the changes for the journal.
    mutating func add(_ later: Self, knowing all: PersonalDictionary.Store? = nil) {
        guard !later.forgetsAll else { self = later; return }
        if store.key == nil { removed.formUnion(later.removed) } else { deleted.values.formUnion(later.removed.map { store.fingerprint($0) }) }
        added.subtract(later.removed)
        added.formUnion(later.added)
        store.add(later, knowing: all)
    }
}

private extension PersonalDictionary.Store {

    func fingerprint(_ word: String, after context: String? = nil) -> UInt32 {
        Fingerprints.value(of: context.map { $0 + "\n" + word } ?? word, key: key ?? Data())
    }

    func isBlocked(_ word: String) -> Bool { !blocked.values.isEmpty && blocked.values.contains(fingerprint(word)) }

    /// What there is about the pairs and triples in `changes`. With a copy of everything at hand,
    /// the next key press would have to make one, too.
    func excerpt(for changes: PersonalDictionary.Changes) -> Self {
        var excerpt = Self(key: key)
        excerpt.journal = journal
        for table in [\Self.bigrams, \Self.trigrams] {
            for context in changes.store[keyPath: table].keys { excerpt[keyPath: table][context] = self[keyPath: table][context] }
        }
        return excerpt
    }

    mutating func add(_ changes: PersonalDictionary.Changes, knowing all: Self? = nil) {
        if changes.forgetsAll {
            let old = self
            self = Self(key: old.key)
            imported = old.imported
            journal = old.journal
            agedAt = Date().day
        }
        if !changes.removed.isEmpty {
            forget { changes.removed.contains($0) }
            rejected.subtract(changes.removed.flatMap { [$0, $0.lowercased()] })
            if key != nil { blocked.values.formUnion(changes.removed.map { fingerprint($0) }) }
        }
        if !changes.deleted.values.isEmpty {
            let key = key ?? Data()
            forget { changes.deleted.values.contains(Fingerprints.value(of: $0, key: key)) }
            blocked.values.formUnion(changes.deleted.values)
        }
        if !blocked.values.isEmpty { blocked.values.subtract(changes.added.map { fingerprint($0) }) }
        rejected.formUnion(changes.store.rejected)
        for (word, use) in changes.store.words where !isBlocked(word) {
            var e = words[word] ?? PersonalDictionary.Entry(word: word, count: 0, lastUsed: use.lastUsed, weight: 0)
            e.count += use.count
            e.weight = (e.weight ?? 0) + (use.weight ?? 0)
            e.lastUsed = max(e.lastUsed, use.lastUsed)
            words[word] = e
        }
        for table in [\Self.bigrams, \Self.trigrams] {
            for (context, list) in changes.store[keyPath: table] {
                for (word, uses) in list where !isBlocked(word) {
                    var uses = uses
                    if key != nil {
                        let fingerprint = fingerprint(word, after: context)
                        let isSeen = seen.values.remove(fingerprint) != nil
                        guard isSeen || uses > 1 || self[keyPath: table][context]?[word] != nil || all?[keyPath: table][context]?[word] != nil else {
                            seen.values.insert(fingerprint)
                            continue
                        }
                        if isSeen { uses += 1 }
                    }
                    self[keyPath: table][context, default: [:]][word, default: 0] += uses
                }
            }
        }
        seen.values.formUnion(changes.store.seen.values)
    }

    private mutating func forget(where isForgotten: (String) -> Bool) {
        var known: [String: Bool] = [:]
        func isGone(_ word: String) -> Bool {
            if let known = known[word] { return known }
            let gone = isForgotten(word)
            known[word] = gone
            return gone
        }
        let gone = words.keys.filter(isGone) + rejected.filter(isGone)
        for word in gone { words[word] = nil }
        rejected.subtract(gone.flatMap { [$0, $0.lowercased()] })
        filterFollowers { context, word, _ in !isGone(word) && !context.contains(where: isGone) }
    }

    /// Keeps the pairs and triples that pass: the words before, the word, the weight.
    private mutating func filterFollowers(_ isKept: ([String], String, Double) -> Bool) {
        for table in [\Self.bigrams, \Self.trigrams] {
            for (key, list) in self[keyPath: table] {
                let context = key.split(separator: " ").map(String.init), kept = list.filter { isKept(context, $0.key, $0.value) }
                if kept.count < list.count { self[keyPath: table][key] = kept.isEmpty ? nil : kept }
            }
        }
    }

    /// Makes of a file from before there were fingerprints what it would be with them.
    mutating func clean(_ key: Data) {
        self.key = key
        self.blocked.values.formUnion(oldBlocked.map { fingerprint($0) })
        let blocked = oldBlocked
        oldBlocked = []
        var once: Set<UInt32> = []
        filterFollowers { context, word, weight in
            guard context.allSatisfy({ PersonalDictionary.isContext($0) && !blocked.contains($0) }), !blocked.contains(word) else { return false }
            if weight < 1.5 { once.insert(Fingerprints.value(of: context.joined(separator: " ") + "\n" + word, key: key)) }
            return weight >= 1.5
        }
        seen.values.formUnion(once)
    }

    mutating func merge(_ other: Self) {
        words.merge(other.words) { a, b in
            PersonalDictionary.Entry(word: a.word, count: a.count + b.count, lastUsed: max(a.lastUsed, b.lastUsed),
                                     weight: a.weight.flatMap { x in b.weight.map { x + $0 } })
        }
        bigrams.merge(other.bigrams) { $0.merging($1, uniquingKeysWith: +) }
        trigrams.merge(other.trigrams) { $0.merging($1, uniquingKeysWith: +) }
        seen.values.formUnion(other.seen.values)
        blocked.values.formUnion(other.blocked.values)
        if !blocked.values.isEmpty { blocked.values.subtract(words.keys.map { fingerprint($0) }) }
        rejected.formUnion(other.rejected)
    }

    /// Umlaut 1 never corrected a word it had learned, and kept no other note of the corrections the
    /// user took back: words that are in no dictionary stay as they are typed.
    mutating func protectOldWords(_ packs: () -> [LanguagePack]) {
        let old = words.values.filter { $0.weight == nil && $0.count >= PersonalDictionary.Tuning.learnThreshold }.map(\.word)
        guard !old.isEmpty else { return }
        let packs = packs()
        rejected.formUnion(old.filter { word in packs.allSatisfy { $0.casings(of: word).isEmpty } })
    }

    /// Lets the weights fade since they were last brought up to date.
    mutating func age(to now: Date) {
        func fade(since date: Date) -> Double { exp2(-max(0, now.timeIntervalSince(date)) / PersonalDictionary.Tuning.halfLife) }
        for (word, e) in words where e.weight == nil { words[word]!.weight = Double(e.count) * fade(since: e.lastUsed) }
        guard let since = agedAt else { agedAt = now; return }
        guard now.timeIntervalSince(since) > 24 * 3600 else { return }
        agedAt = now
        let factor = fade(since: since)
        for word in words.keys { words[word]!.weight! *= factor }
        bigrams = bigrams.mapValues { $0.mapValues { $0 * factor }.filter { $0.value > 0.2 } }.filter { !$0.value.isEmpty }
        trigrams = trigrams.mapValues { $0.mapValues { $0 * factor }.filter { $0.value > 0.2 } }.filter { !$0.value.isEmpty }
    }
}
