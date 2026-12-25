import Foundation

/// The personal dictionary on disk, shared by the keyboard and the app: a file with everything,
/// and next to it a small journal with the sum of the changes since then, so that learning a word
/// doesn't cost the whole file. The file names its journal; one with another name is left over from
/// a process that was killed before it could remove it, and doesn't count. Either is replaced as a
/// whole, never written in place.
struct PersonalFiles: Sendable {

    /// Another one means that somebody wrote.
    struct Position: Equatable {
        /// Of the main file.
        var date: Date?
        var journalDate: Date?
        var journalSize = 0
    }

    let main: URL
    private var journal: URL { main.deletingPathExtension().appendingPathExtension("journal") }
    private var lock: URL { main.deletingPathExtension().appendingPathExtension("lock") }
    private var unfinished: URL { main.deletingPathExtension().appendingPathExtension("tmp") }

    init(main: URL) { self.main = main }

    var position: Position {
        func attributes(_ url: URL) -> [FileAttributeKey: Any] { (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:] }
        let journal = attributes(journal)
        return Position(date: attributes(main)[.modificationDate] as? Date, journalDate: journal[.modificationDate] as? Date,
                        journalSize: journal[.size] as? Int ?? 0)
    }

    /// Empty without a journal; nil when there is one but it can't be read now.
    func journalData() -> Data? {
        FileManager.default.fileExists(atPath: journal.path) ? try? Data(contentsOf: journal) : Data()
    }

    /// Replaces the journal by what `change` makes of it. nil: nothing was written, either because
    /// the main file isn't the one from `date` any more or because it can't be now.
    func changeJournal(of date: Date?, _ change: (Data) -> Data?) -> (before: Position, after: Position)? {
        exclusively {
            let before = position
            guard before.date == date, let old = journalData(), let new = change(old) else { return nil }
            try write(new, to: journal)
            return (before, position)
        }
    }

    /// Writes everything anew, unless somebody wrote since `position` was taken.
    func replace(_ position: Position, with data: Data) -> Position? {
        exclusively {
            guard self.position == position else { return nil }
            try write(data, to: main)
            try? FileManager.default.removeItem(at: journal)
            return self.position
        }
    }

    /// Moves a file with this damaged content out of the way, to where it can be looked at.
    func setAside(_ content: Data) -> Bool {
        exclusively { () -> Bool? in
            // The other process may have been faster.
            guard try Data(contentsOf: main) == content else { return false }
            let aside = main.appendingPathExtension("damaged")
            try? FileManager.default.removeItem(at: aside)
            try FileManager.default.moveItem(at: main, to: aside)
            return true
        } ?? false
    }

    /// All of it or nothing. What a killed process leaves unfinished is overwritten the next time;
    /// `Data.write(options: .atomic)` would leave a new file full of words behind each time.
    private func write(_ data: Data, to url: URL) throws {
        try data.write(to: unfinished)
        guard rename(unfinished.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    /// Keeps the other process out while `body` runs, which must be brief: iOS ends a process
    /// that holds a lock in the shared container when it is suspended. nil when the other one
    /// doesn't let go, or nothing can be written here.
    private func exclusively<T>(_ body: () throws -> T?) -> T? {
        let file = open(lock.path, O_RDWR | O_CREAT, 0o600)
        guard file >= 0 else { return nil }
        defer { close(file) }
        for _ in 0..<100 {
            if flock(file, LOCK_EX | LOCK_NB) == 0 { return try? body() }
            usleep(5000)
        }
        return nil
    }
}
