import UmlautLanguage

/// The words the keyboard learned, as the app lists them.
struct PersonalWords: LearnedWordsSource {
    var dictionary = PersonalDictionary.standard

    var words: [LearnedWord] {
        dictionary.reloadIfChanged()
        // Read when the app opens. If the keyboard could not tidy up, this does.
        dictionary.save(folding: true)
        return dictionary.allWords.map { LearnedWord(word: $0.word, count: $0.count, lastUsed: $0.lastUsed) }
    }
    func add(_ word: String) { change { $0.add(word) } }
    func remove(_ word: String) { change { $0.remove(word) } }
    func removeAll() { change { $0.removeAll() } }

    /// The keyboard runs in another process: it finds the change on disk.
    private func change(_ edit: (PersonalDictionary) -> Void) {
        edit(dictionary)
        dictionary.save()
    }
}
