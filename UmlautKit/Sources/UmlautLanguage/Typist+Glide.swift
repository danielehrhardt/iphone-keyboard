import Foundation

/// What the typist tells the glide decoder: the user's own words and the balance between the
/// languages. A decoder may be used from any thread, hence the lock.
final class GlideKnowledge: GlideVocabulary, @unchecked Sendable {
    private let lock = NSLock()
    private var words: [GlideWord] = []
    private var weights: [Float] = []

    var glideWords: [GlideWord] { lock.withLock { words } }
    /// Log of how much each pack's language is expected.
    var languageWeights: [Float] { lock.withLock { weights } }

    func removeAll() { lock.withLock { words.removeAll() } }
    /// Words arrive in the order of their ids in the tap decoder's trie.
    func append(_ word: GlideWord) { lock.withLock { words.append(word) } }
    func update(_ id: Int32, logProb: Float) { lock.withLock { words[Int(id)].logProb = logProb } }
    func setWeights(_ new: [Float]) { lock.withLock { weights = new } }
}
