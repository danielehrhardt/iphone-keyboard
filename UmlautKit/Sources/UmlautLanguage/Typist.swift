import CoreGraphics
import Foundation
import UmlautLayout

/// The language side of the keyboard: decodes taps and glides against every enabled language and the
/// personal dictionary at once, corrects, completes, predicts and learns. Not thread-safe, like
/// the keyboard it serves; the packs and the personal dictionary may be shared.
public final class Typist: TypingEngine {

    public let packs: [LanguagePack]
    public let personal: PersonalDictionary
    public var parameters: Parameters {
        didSet {
            for d in [decoder, joinDecoder] { d.parameters = parameters }
            replay()
        }
    }

    /// nil on layers without letters. A word begun before goes on with the keys it was typed on.
    public var keyMap: KeyMap? { didSet { if let keyMap { move(to: keyMap) } } }
    private var lastKeyMap: KeyMap?
    public var tapOffsets: TapMap.Offsets? { didSet { if tapOffsets != oldValue { keysChanged() } } }
    public var learnsWords = true

    private(set) var decoder: TapDecoder
    /// Reads the word before and this one as one, with a letter for the space between them (the two
    /// decoders change places when that begins), or this word with a letter for a slip.
    private var joinDecoder: TapDecoder
    private var join: Join?
    private var endedWord: EndedWord?
    private var slip: Slip?
    private let glideDecoder: GlideDecoder
    private let glideKnowledge = GlideKnowledge()
    private(set) var context = TypingContext()
    private(set) var literal = ""
    private var taps: [Tap] = []
    /// Characters of the word that no key stands for (digits, other scripts): it is left alone.
    private var foreign = 0
    private var cachedReading: WordReading?
    private var cachedPrior: LetterPrior??
    private var words = TapDecoder.Best(limit: 12)
    private var completions = TapDecoder.Best(limit: 8)

    /// How much better each pack explains the recent words, relative to the best one.
    private var languageScores: [Float]
    private var hasWeighedLanguages = false

    private var personalEpoch = -1
    private var personalCount = 0
    /// Ids in the decoder's trie of the learned words, by their position in the dictionary; −1 for
    /// those that aren't in it.
    private var personalIDs: [Int32] = []
    private var supplementary: [String] = []
    private static let supplementaryLogProb: Float = -12.5

    /// `packs`: every enabled language, the user's main one first.
    public init(packs: [LanguagePack], personal: PersonalDictionary, parameters: Parameters = Parameters()) {
        self.packs = packs
        self.personal = personal
        self.parameters = parameters
        decoder = TapDecoder(packs: packs, parameters: parameters)
        joinDecoder = TapDecoder(packs: packs, parameters: parameters)
        glideDecoder = GlideDecoder(packs: packs, personal: glideKnowledge, weights: { [glideKnowledge] in glideKnowledge.languageWeights })
        // Until something is typed, the first language is the likely one.
        languageScores = packs.indices.map { $0 == 0 ? 0 : -parameters.otherLanguagesAtFirst }
        beginWord(TypingContext())
    }

    // MARK: The word being typed

    public func beginWord(_ context: TypingContext) {
        beginJoin(after: context)
        self.context = context
        taps.removeAll(keepingCapacity: true)
        restart()
    }

    public func resumeWord(_ word: String, _ context: TypingContext) {
        join = nil
        slip = nil
        endedWord = nil
        self.context = context
        taps = word.map { Tap($0) }
        restart()
    }

    public func append(_ tap: Tap) {
        taps.append(tap)
        type(tap)
    }

    public func removeLast() {
        guard let tap = taps.popLast() else { return }
        literal.removeLast()
        forget()
        if foreign > 0, isForeign(tap, at: taps.count) { foreign -= 1 }
        else if KeyAlphabet.code(for: tap.character) != nil {
            decoder.removeLast()
            if join != nil || slip != nil { joinDecoder.removeLast() }
        }
        if let slip, taps.count <= slip.position { self.slip = nil }
    }

    /// `again`: the second decoder has it already.
    private func type(_ tap: Tap, again: Bool = false) {
        let startsWord = tap.character.isUppercase && literal.last?.isLowercase == true
        literal.append(tap.character)
        forget()
        if isForeign(tap, at: literal.count - 1) { foreign += 1; join = nil; slip = nil }
        else if foreign == 0, let code = KeyAlphabet.code(for: tap.character) {
            decoder.append(code, at: tap.point, startsWord: startsWord)
            guard !again, join != nil || slip != nil else { return }
            if tap.character.isLowercase || slip?.position == literal.count - 1, joinDecoder.count < TapDecoder.maxLetters {
                joinDecoder.append(code, at: tap.point)
            } else {
                join = nil
                slip = nil
            }
        }
    }

    /// Hyphens and apostrophes belong to words but have no key of their own.
    private func isForeign(_ tap: Tap, at position: Int) -> Bool {
        foreign > 0 || position >= TapDecoder.maxLetters
            || (KeyAlphabet.code(for: tap.character) == nil && !Self.joiners.contains(tap.character))
    }

    private static let joiners: Set<Character> = ["-", "'", "’"]

    private func forget() { cachedReading = nil; cachedPrior = nil }

    private func keysChanged() {
        for d in [decoder, joinDecoder] { d.setKeys(lastKeyMap, offsets: tapOffsets) }
        replay()
    }

    /// The touches so far keep their distance from the keys they hit.
    private func move(to new: KeyMap) {
        defer { lastKeyMap = new }
        guard let old = lastKeyMap else { lastKeyMap = new; return keysChanged() }
        guard old.centers != new.centers || old.pitchX != new.pitchX || old.pitchY != new.pitchY else { return }
        for i in taps.indices {
            guard let p = taps[i].point, let code = KeyAlphabet.code(for: taps[i].character) else { continue }
            let from = old.centers[Int(code)], to = new.centers[Int(code)]
            taps[i].point = CGPoint(x: to.x + (p.x - from.x) / old.pitchX * new.pitchX, y: to.y + (p.y - from.y) / old.pitchY * new.pitchY)
        }
        lastKeyMap = new
        keysChanged()
    }

    private func replay() { if !taps.isEmpty { join = nil; slip = nil; restart() } }

    private func restart() {
        followPersonalWords()
        prepare(decoder, context)
        literal = ""
        foreign = 0
        forget()
        for tap in taps { type(tap, again: true) }
    }

    private func prepare(_ decoder: TapDecoder, _ context: TypingContext) {
        for (i, weight) in languageWeights.enumerated() { decoder.sources[i].weight = weight }
        let known = personal.followers(of: normalized(context))
        let followers = hasCurrentWords ? known.compactMap { f in personalID(f.index).map { (id: $0, probability: f.probability) } } : []
        decoder.begin(contexts: packs.map { $0.context(after: context) }, alternatives: packs.map { alternative(context, in: $0) }, followers: followers)
    }

    // MARK: Two words that are one

    /// A word the space bar ended with a touch that may have been meant for a letter.
    private struct EndedWord {
        var point: CGPoint
        var context: TypingContext
        /// The word as corrected and as typed, with the probability of either.
        var readings: [(text: String, score: Float)]
        var spaceCost: Float
        /// It begins with a slip: the second decoder has its letters already.
        var hasSlip: Bool
    }

    private struct Join {
        /// The word before as it stands in the text, and the context it was typed in.
        var text: String
        var context: TypingContext
        /// Probability of that word and the space.
        var score: Float
    }

    public func endWord(withSpaceAt point: CGPoint) {
        endedWord = nil
        guard foreign == 0, decoder.count > 0 else { return }
        let correction = reading.correction, slip = slipWins ? slip : nil, decoder = slip == nil ? decoder : joinDecoder
        guard correction?.kind != .split, correction?.kind != .joined, decoder.count + 1 < TapDecoder.maxLetters,
              let costs = decoder.spaceCosts(at: point), costs.letter < parameters.spaceReach else { return }
        var readings = correction.map { [($0.text, correctionScore - (slip?.bonus ?? 0))] } ?? []
        if slip == nil { readings.append((literal, literalScore)) }
        endedWord = EndedWord(point: point, context: slip?.miss.context ?? context, readings: readings, spaceCost: costs.space, hasSlip: slip != nil)
    }

    private func beginJoin(after next: TypingContext) {
        join = nil
        slip = nil
        guard let ended = endedWord else { return }
        endedWord = nil
        guard let last = next.words.last, let word = ended.readings.first(where: { $0.text == last }) else { return }
        join = Join(text: last, context: ended.context, score: word.score - ended.spaceCost)
        if !ended.hasSlip {
            swap(&decoder, &joinDecoder)
            decoder.personalWords = joinDecoder.personalWords
        }
        joinDecoder.appendAsLetter(at: ended.point)
    }

    /// The best single word for both words' taps, if it is clearly more likely than the two.
    private func joinedWord(insteadOf score: Float, _ words: inout TapDecoder.Best) -> Candidate? {
        guard let join, !personal.isRejected(join.text + " " + literal) else { return nil }
        let form = TypedForm(join.text)
        guard !form.isAllCaps, !form.hasInnerCapital else { return nil }
        words.removeAll()
        joinDecoder.collectWords(into: &words)
        let options = words.results.filter { !$0.edits.contains(.split) }.compactMap { option(for: $0, form, joinDecoder, isSentenceStart: join.context.isSentenceStart) }
        guard let best = options.max(by: { $0.score < $1.score }), best.score - join.score - score > parameters.joinMargin else { return nil }
        return Candidate(best.text, kind: .joined, confidence: 1 / (1 + exp(join.score + score - best.score)))
    }

    // MARK: Letters that hit another key

    /// A touch on shift or the space bar that may have been a letter of this word.
    private struct Slip {
        var miss: Miss
        /// Where in the word it came; the letter there is a capital only because of it.
        var position: Int
        /// What puts words read with that letter on a par with the others.
        var bonus: Float
    }
    /// The last reading's correction has that letter.
    private var slipWins = false

    public func mayHaveMissed(_ miss: Miss) {
        guard foreign == 0, taps.count + 1 < TapDecoder.maxLetters, let costs = joinDecoder.costs(of: miss), costs.letter < parameters.spaceReach else { return }
        join = nil
        joinDecoder.personalWords = decoder.personalWords
        prepare(joinDecoder, miss.context)
        for tap in taps { if let code = KeyAlphabet.code(for: tap.character) { joinDecoder.append(code, at: tap.point) } }
        joinDecoder.appendAsLetter(at: miss.point)
        slip = Slip(miss: miss, position: taps.count, bonus: costs.key - (miss.key == .shift ? parameters.letterOnShift : parameters.letterAfterSpace))
    }

    /// The words that have a letter for the slip, and the longer ones they may become.
    private func readSlip() -> (words: [Option], longer: [Option]) {
        guard let slip, literal.count > slip.position, !personal.isRejected(literal) else { return ([], []) }
        let i = literal.index(literal.startIndex, offsetBy: slip.position)
        let form = TypedForm(literal[..<i] + literal[i].lowercased() + literal[literal.index(after: i)...])
        guard !form.hasInnerCapital else { return ([], []) }
        func options(_ results: [TapDecoder.Result]) -> [Option] {
            results.filter { !$0.edits.contains(.split) }.compactMap {
                guard var option = option(for: $0, form, joinDecoder, isSentenceStart: slip.miss.context.isSentenceStart), option.text != literal else { return nil }
                option.score += slip.bonus
                if slip.miss.key == .space { option.kind = .continued }
                return option
            }
        }
        words.removeAll()
        completions.removeAll()
        joinDecoder.collectWords(into: &words)
        joinDecoder.collectCompletions(into: &completions)
        return (options(words.results), options(completions.results))
    }

    /// "Sie" at the start of a sentence is she or a polite you: what follows tells, so both count.
    private func alternative(_ context: TypingContext, in pack: LanguagePack) -> TapDecoder.Alternative? {
        guard context.words.count == 1, let word = context.words.first, word.first?.isUppercase == true else { return nil }
        let casings = pack.casings(of: word), start = pack.context()
        guard casings.count > 1 else { return nil }
        let first = exp(pack.logProb(casings[0], in: start)), second = exp(pack.logProb(casings[1], in: start))
        let share = second / (first + second)
        return share > 0.03 ? TapDecoder.Alternative(context: pack.context(previous: casings[1]), share: share) : nil
    }

    // MARK: Readings

    public var reading: WordReading {
        if let cachedReading { return cachedReading }
        let reading = makeReading()
        cachedReading = reading
        return reading
    }

    public var letterPrior: LetterPrior? {
        if let cachedPrior { return cachedPrior }
        let prior = foreign > 0 ? nil : decoder.letterPrior()
        cachedPrior = .some(prior)
        return prior
    }

    private struct Option {
        var text: String
        var kind: Candidate.Kind
        var score: Float
        /// Only casing, umlaut spelling or accents differ from the literal.
        var isVariant: Bool
        var source = -1
    }

    private func makeReading() -> WordReading {
        guard !literal.isEmpty, foreign == 0, decoder.count > 0 else { return WordReading(literal: literal) }
        let form = TypedForm(literal)
        words.removeAll()
        completions.removeAll()
        decoder.collectWords(into: &words)
        decoder.collectCompletions(into: &completions)

        var typed = judge(form)
        var options: [Option] = []
        options.reserveCapacity(words.results.count + completions.results.count)
        for result in words.results {
            guard let option = option(for: result, form, decoder, isSentenceStart: context.isSentenceStart) else { continue }
            if result.part >= 0, !result.edits.contains(.split), result.edits.isEmpty {
                // The literal is itself a compound of known parts.
                typed.isKnown = true
                if option.text == literal { typed.isExact = true; typed.score = max(typed.score, option.score); typed.capitalScore = max(typed.capitalScore, option.score) }
            }
            if option.text != literal { options.append(option) }
        }
        if let split = splitAtCapital(form) { options.append(split) }
        let best = options.max { $0.score < $1.score }
        let longer = completions.results.compactMap { option(for: $0, form, decoder, isSentenceStart: context.isSentenceStart) }
        let corrected = best.flatMap { best in
            replaces(typed, form, best) && !longer.contains { $0.text != best.text && $0.score > best.score + (goesOn($0.text) ? parameters.completionVeto : parameters.slippedCompletionVeto) } ? best : nil
        }
        literalScore = typed.score
        let finished = corrected == nil ? finishedWord(typed, form, besides: best, longer) : nil
        correctionScore = (corrected ?? finished)?.score ?? typed.score
        var correction = joinedWord(insteadOf: max(typed.score, best?.score ?? typed.score), &words)
            ?? corrected.map { candidate($0, among: options, typed) } ?? finished.map { candidate($0, among: options + longer, typed) }
        let slips = readSlip(), slipped = slips.words.max { $0.score < $1.score }
        options += slips.words
        slipWins = false
        if let slipped, slipped.score > max(slip?.miss.key == .shift ? typed.capitalScore : typed.score, best?.score ?? typed.score) {
            slipWins = true
            correctionScore = slipped.score
            correction = candidate(slipped, among: options, typed)
        }
        options += longer.filter { $0.text != literal } + slips.longer
        options.sort { $0.score > $1.score }

        let top = max(typed.score, options.first?.score ?? -.infinity)
        let total = options.reduce(exp(typed.score - top)) { $0 + exp($1.score - top) }
        var candidates = correction.map { [$0] } ?? []
        var seen = Set(candidates.map { $0.text.lowercased() })
        for o in options where candidates.count < 8 {
            let confidence = exp(o.score - top) / total
            if typed.isKnown, correction == nil, confidence < leastConfidence(besideAWord: o.text) { continue }
            if seen.insert(o.text.lowercased()).inserted { candidates.append(Candidate(o.text, kind: o.kind, confidence: confidence)) }
        }
        if typed.isKnown, correction == nil, let longer = candidates.firstIndex(where: { $0.kind == .completion && goesOn($0.text) }) {
            // The word is complete: going on is what the strip can still help with.
            candidates.insert(candidates.remove(at: longer), at: 0)
        }
        return WordReading(literal: literal, candidates: candidates, correction: correction, isKnown: typed.isKnown, isAbbreviation: typed.needsFullStop)
    }

    private func goesOn(_ text: String) -> Bool { text.count > literal.count && text.lowercased().hasPrefix(literal.lowercased()) }

    /// Next to a finished word: "geht's" for "geht" but not "ist's" for "ist", "derzeit" for "der"
    /// but not "Sunday" for "sind".
    private func leastConfidence(besideAWord text: String) -> Float {
        text.contains("'") ? parameters.leastContraction : goesOn(text) ? parameters.leastContinuation : parameters.leastOther
    }

    /// The best word that ends here, with its share among all of them.
    private func candidate(_ best: Option, among words: [Option], _ typed: Literal) -> Candidate {
        let total = words.reduce(exp(typed.score - best.score)) { $0 + exp($1.score - best.score) }
        return Candidate(best.text, kind: best.kind, confidence: 1 / total)
    }

    /// "derKübra": a capital starts a second word even if no dictionary has it.
    private func splitAtCapital(_ form: TypedForm) -> Option? {
        guard form.hasInnerCapital, !form.hasJoiner, let i = literal.dropFirst().firstIndex(where: \.isUppercase) else { return nil }
        let first = String(literal[..<i]), second = String(literal[i...])
        guard first.count > 1, second.count > 1, !second.dropFirst().contains(where: \.isUppercase) else { return nil }
        let start = TypedForm(first), codes = KeyAlphabet.codes(first)
        var score = -Float.infinity
        for (s, pack) in packs.enumerated() {
            guard let node = pack.node(for: codes) else { continue }
            decoder.sources[s].trie.forEachTerminal(of: node) { entry in
                guard entry & PackFormat.modifierTerminal == 0 else { return }
                let id = Int32(bitPattern: entry & PackFormat.terminalIndex)
                guard start.isExactly(pack.word(id)) else { return }
                score = max(score, decoder.sources[s].weight + decoder.logProb(s, id) + pack.logProb(ReservedWord.unknown, in: pack.context(previous: id))
                    + spellingLogProb(decoder.literalCodes.dropFirst(codes.count), pack))
            }
        }
        guard score > -.infinity else { return nil }
        let p = parameters
        return Option(text: start.cased(first, isSentenceStart: context.isSentenceStart) + " " + second, kind: .split,
                      score: score * p.languageModelWeight - p.unknownWord + p.unknownCapitalized - p.capitalSpace - decoder.literalCost, isVariant: false)
    }

    /// The literal as a hypothesis of its own.
    private struct Literal {
        var score: Float
        /// As a word that somebody pressed shift for.
        var capitalScore: Float
        /// Known in some casing.
        var isKnown = false
        /// Known exactly as typed.
        var isExact = false
        var isAbbreviation = false
        /// It lacks only its full stop.
        var needsFullStop = false
        /// The dictionary behind the score.
        var source = -1
    }

    /// Scores behind the last reading.
    private var literalScore: Float = 0
    private var correctionScore: Float = 0

    private func judge(_ form: TypedForm) -> Literal {
        let p = parameters
        let unknown = unknownScore(form)
        var out = Literal(score: unknown, capitalScore: unknown)
        for s in 0..<decoder.sourceCount {
            guard let node = decoder.literalNode(s) else { continue }
            decoder.sources[s].trie.forEachTerminal(of: node) { entry in
                guard entry & PackFormat.modifierTerminal == 0 else { return }
                let id = Int32(bitPattern: entry & PackFormat.terminalIndex)
                let word = decoder.word(s, id)
                if word.hasSuffix("."), form.isExactly(String(word.dropLast())), decoder.flags(s, id).contains(.abbreviation) { out.needsFullStop = true }
                guard form.matches(word) else { return }
                out.isKnown = true
                guard form.isExactly(word), s != decoder.personal || !isName(word) else { return }
                out.isExact = true
                if decoder.flags(s, id).contains(.abbreviation) { out.isAbbreviation = true }
                let score = decoder.sources[s].weight + p.languageModelWeight * decoder.logProb(s, id) - decoder.literalCost
                if score > out.score { out.score = score; out.source = s }
                let isNeedless = form.isCapitalized && !context.isSentenceStart && word.first?.isLowercase == true
                out.capitalScore = max(out.capitalScore, isNeedless ? score - p.needlessCapital : score + p.properCapital)
            }
        }
        return out
    }

    private func unknownScore(_ form: TypedForm) -> Float {
        let p = parameters
        var score = -Float.infinity
        for (s, pack) in packs.enumerated() {
            let unknown = decoder.sources[s].weight + pack.logProb(ReservedWord.unknown, in: decoder.contexts[s])
            score = max(score, unknown + spellingLogProb(decoder.literalCodes, pack))
        }
        let name = form.isCapitalized && !context.isSentenceStart ? p.unknownCapitalized : 0
        return score * p.languageModelWeight - p.unknownWord + name - decoder.literalCost - (form.hasInnerCapital ? p.innerCapital : 0)
    }

    /// How much an unknown word looks like a word of the language.
    private func spellingLogProb(_ codes: some Collection<UInt8>, _ pack: LanguagePack) -> Float {
        max(parameters.characterModelWeight * pack.characterLogProb(codes), -parameters.randomLetters - log(Float(KeyAlphabet.count + 1)) * Float(codes.count + 1))
    }

    private func option(for r: TapDecoder.Result, _ form: TypedForm, _ decoder: TapDecoder, isSentenceStart: Bool) -> Option? {
        let p = parameters
        let last = decoder.word(r.source, r.id)
        var text = last, kind = r.source == decoder.personal ? Candidate.Kind.learned : .word
        var score = r.score
        if r.part >= 0 {
            let part = decoder.part(r.part), index = Int32(bitPattern: part.entry & PackFormat.terminalIndex)
            if r.edits.contains(.split) {
                // The capital that starts the second word was typed: OneNote → One Note.
                text = decoder.word(r.source, index) + " " + (form.hasInnerCapital ? last.capitalizedFirst : last)
                kind = .split
            } else {
                text = compound(ending: last, in: packs[r.source], from: r.part, decoder)
                kind = .compound
            }
        }
        if r.isCompletion { kind = .completion } else { score -= spellingCost(text, r.edits, form) }
        // The word has a capital inside itself.
        if form.hasInnerCapital, r.part < 0, last.dropFirst().contains(where: \.isUppercase) { score += p.innerCapital }
        // A hyphen or apostrophe was typed on purpose.
        if form.hasJoiner, !form.joinersAppear(in: text) { return nil }
        let isVariant = r.edits.isDisjoint(with: [.letter, .shape, .split]) && !r.isCompletion
        if isVariant, !form.isCapitalized, text.first?.isUppercase == true { score -= p.casing }
        if form.isCapitalized, !form.isAllCaps, !isSentenceStart, !isVariant, text.first?.isLowercase == true { score -= p.needlessCapital }
        if kind == .split, !form.hasInnerCapital, last.first?.isUppercase == true { score -= p.smallSecond }
        return Option(text: form.cased(text, isSentenceStart: isSentenceStart), kind: kind, score: score, isVariant: isVariant, source: r.source)
    }

    private func compound(ending head: String, in pack: LanguagePack, from last: Int32, _ decoder: TapDecoder) -> String {
        var modifiers: [String] = [], part = last
        while part >= 0 {
            modifiers.append(pack.modifier(Int(decoder.part(part).entry & PackFormat.terminalIndex)))
            part = decoder.part(part).previous
        }
        let text = modifiers.reversed().joined() + head.lowercased()
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// What the keys don't show: ß, accents, apostrophes.
    private func spellingCost(_ text: String, _ edits: TapDecoder.Edits, _ form: TypedForm) -> Float {
        guard !text.utf8.allSatisfy({ $0 < 0x80 && $0 != 0x27 && $0 != 0x2D }) || form.hasSharpS else { return 0 }
        let p = parameters
        var cost: Float = 0, hasSharpS = false
        for c in text {
            if c == "ß" { hasSharpS = true }
            else if Self.joiners.contains(c) { cost += form.hasJoiner ? 0 : p.accent }
            else if KeyAlphabet.isFoldedLetter(c) { cost += form.hasAccent ? 0 : p.accent }
        }
        if hasSharpS, !form.hasSharpS { cost += edits.contains(.sharpS) ? p.sharpS : p.plainS }
        if form.hasSharpS, !hasSharpS { cost += p.accent }
        return cost
    }

    /// A word with its last letter drawn out (sooo, jaaa, heyyy), unless two of them make a word (solll).
    private func isDrawnOut(insteadOf best: String) -> Bool {
        let typed = literal.lowercased()
        guard let last = typed.last, typed.hasSuffix(String(repeating: last, count: 3)) else { return false }
        let word = typed.prefix(typed.count - typed.reversed().prefix { $0 == last }.count + 1)
        return word.count > 1 && packs.contains { !$0.casings(of: String(word)).isEmpty } && KeyAlphabet.codes(best) != KeyAlphabet.codes(word + String(last))
    }

    /// Whether `best` is so much more likely than the literal that a separator puts it in its place.
    private func replaces(_ typed: Literal, _ form: TypedForm, _ best: Option) -> Bool {
        let p = parameters
        guard !form.isAllCaps, !form.hasAccent, !(typed.isExact && typed.isAbbreviation) else { return false }
        let sameLetters = best.text.lowercased() == literal.lowercased()
        // iPhone, GmbH: a capital inside means a missed space or is meant.
        guard !form.hasInnerCapital || (best.kind == .split && best.text.split(separator: " ").allSatisfy { $0.count > 1 }) else { return false }
        guard literal.count > 1 || sameLetters, !personal.isRejected(literal) else { return false }
        guard sameLetters || !isDrawnOut(insteadOf: best.text) else { return false }
        let isVariant = sameLetters || best.isVariant
        // "der account": the word is English, but in German it is a noun.
        let isBorrowed = sameLetters && typed.isExact && writes(in: best.source, ratherThanIn: typed.source)
            && followsArticle(in: best.source) && !isAdjective(literal, in: packs[typed.source])
        let margin = isBorrowed ? p.borrowedMargin : typed.isExact ? (isVariant ? p.knownVariantMargin : p.knownMargin) : (isVariant ? p.variantMargin : p.unknownMargin)
        return best.score - typed.score > margin
    }

    private func writes(in language: Int, ratherThanIn other: Int) -> Bool {
        packs.indices.contains(language) && packs.indices.contains(other) && decoder.sources[language].weight - decoder.sources[other].weight > parameters.borrowedLead
    }

    private func followsArticle(in language: Int) -> Bool {
        context.words.last.map { packs[language].language.rules.articles.contains($0.lowercased()) } ?? false
    }

    private func isAdjective(_ word: String, in pack: LanguagePack) -> Bool {
        func id(_ word: String) -> Int32? { pack.casings(of: word).first { pack.word($0) == word } }
        guard let intensifier = pack.language.rules.intensifier.flatMap(id), let word = id(word) else { return false }
        return pack.logProb(word, in: pack.context(previous: intensifier)) - pack.logProb(word) > -1
    }

    /// The typist left a word unfinished that can only go on one way (tomorr → tomorrow).
    private func finishedWord(_ typed: Literal, _ form: TypedForm, besides best: Option?, _ longer: [Option]) -> Option? {
        let p = parameters
        // Seba, Alexa: a short name with a capital of its own is one.
        let isName = form.isCapitalized && !context.isSentenceStart
        guard !typed.isKnown, literal.count >= (isName ? p.unfinishedName : p.unfinishedLetters), !form.isAllCaps, !form.hasAccent, !form.hasInnerCapital, !form.hasJoiner, !personal.isRejected(literal),
              let word = longer.max(by: { $0.score < $1.score }), goesOn(word.text),
              word.score - typed.score > p.unfinishedMargin, best.map({ word.score - $0.score > p.slippedCompletionVeto }) ?? true else { return nil }
        let others = longer.reduce(0) { $0 + ($1.text == word.text ? 0 : exp($1.score - word.score)) }
        return others < p.unfinishedDoubt ? word : nil
    }

    // MARK: Next words

    public func predictions(after context: TypingContext, limit: Int) -> [Candidate] {
        guard limit > 0 else { return [] }
        let interrupts = context != self.context || !taps.isEmpty
        if interrupts { followPersonalWords(); prepare(decoder, context) }
        var out: [Candidate] = [], seen: Set<String> = []
        func offer(_ word: String, _ kind: Candidate.Kind, _ confidence: Float) {
            let text = context.isSentenceStart ? word.capitalizedFirst : word
            if out.count < limit, seen.insert(text.lowercased()).inserted { out.append(Candidate(text, kind: kind, confidence: confidence)) }
        }
        for w in decoder.expectedWords(limit: limit * 3) {
            offer(decoder.word(w.source, w.id), w.source == decoder.personal ? .learned : .word, w.probability)
        }
        let byWeight = packs.indices.sorted { decoder.sources[$0].weight > decoder.sources[$1].weight }
        for i in byWeight {
            let rules = packs[i].language.rules
            for w in context.isSentenceStart ? rules.coldStartWords : rules.commonWords { offer(w, .word, 0) }
        }
        if interrupts { restart() }
        return out
    }

    public func glide(_ path: [CGPoint], times: [TimeInterval]?, context: TypingContext, limit: Int) -> [Candidate] {
        guard let keyMap, limit > 0 else { return [] }
        if followPersonalWords() { restart() }
        glideKnowledge.setWeights(languageWeights)
        return glideDecoder.glide(path, times: times, keyMap: keyMap, context: context, limit: limit, spaceBar: keyMap.spaceBar)
    }

    // MARK: Learning

    public func commit(_ word: String, after context: TypingContext) {
        if packs.count > 1 { weighLanguages(word, context) }
        guard learnsWords, !(context.isSentenceStart && hasTwoCasings(word)) else { return }
        let text = truecased(word, isFirst: context.isSentenceStart)
        personal.learn(text, after: normalized(context))
        if followPersonalWords() { restart() }
        if let known = personal.learnedWord(text), hasCurrentWords, let id = personalID(known.index) {
            decoder.personalWords.update(id, logProb: known.logProb)
            glideKnowledge.update(id, logProb: known.logProb)
        }
    }

    public func rejectCorrection(of typed: String) {
        personal.rejectCorrection(of: typed, learning: learnsWords)
        forget()
    }

    /// Words that count as known without being learned or saved, such as the names in the
    /// contacts. Replaces the ones set before.
    public func setSupplementaryWords(_ words: [String]) {
        var seen: Set<String> = []
        supplementary = words.flatMap { $0.split(whereSeparator: \.isWhitespace).map(String.init) }
            .filter { PersonalDictionary.isLearnable($0) && seen.insert($0).inserted }
        personalEpoch = -1
        restart()
    }

    /// Brings the decoder's copy of the personal words up to date. Its hypotheses point into that
    /// copy: when this returns true, the word has to be started again.
    @discardableResult
    private func followPersonalWords() -> Bool {
        let news = personal.learnedWords(from: personalCount, epoch: personalEpoch)
        guard news.epoch != personalEpoch || !news.words.isEmpty else { return false }
        if news.epoch != personalEpoch {
            decoder.personalWords = WordTrie()
            glideKnowledge.removeAll()
            personalIDs.removeAll()
            personalCount = 0
            for word in supplementary { insert(word, codes: KeyAlphabet.codes(word), logProb: Self.supplementaryLogProb) }
        }
        for word in news.words { personalIDs.append(Self.isSpelledByLetters(word.text) ? insert(word.text, codes: word.codes, logProb: word.logProb) : -1) }
        personalEpoch = news.epoch
        personalCount += news.words.count
        joinDecoder.personalWordsGrew()
        return true
    }

    /// Whether positions in the dictionary's list, asked for just before, are those of
    /// `personalIDs`: it may have loaded another file in the meantime.
    private var hasCurrentWords: Bool { personal.learnedWords(from: personalCount, epoch: personalEpoch).epoch == personalEpoch }

    /// nil for a word that takes no part in typing, or that is too new.
    private func personalID(_ index: Int) -> Int32? {
        index < personalIDs.count && personalIDs[index] >= 0 ? personalIDs[index] : nil
    }

    /// Words the letters alone spell: "mp" is not MP3.
    private static func isSpelledByLetters(_ word: String) -> Bool {
        word.allSatisfy { KeyAlphabet.code(for: $0) != nil || joiners.contains($0) }
    }

    @discardableResult
    private func insert(_ word: String, codes: [UInt8], logProb: Float) -> Int32 {
        glideKnowledge.append(GlideWord(word, codes: codes, logProb: logProb))
        return decoder.personalWords.insert(word, codes: codes, logProb: logProb)
    }

    /// Whether a dictionary has it with and without a capital, neither of them rare next to the
    /// other: the start of a sentence doesn't tell then which one it was.
    private func hasTwoCasings(_ word: String) -> Bool {
        packs.contains { pack in
            guard let small = pack.id(of: word.lowercased()), let capital = pack.id(of: word.lowercased().capitalizedFirst) else { return false }
            return abs(pack.logProb(small) - pack.logProb(capital)) < 3
        }
    }

    /// The word as it is spelled in mid-sentence, as far as a dictionary tells.
    private func truecased(_ word: String, isFirst: Bool) -> String {
        guard let first = word.first, first.isUppercase else { return word }
        let form = TypedForm(word)
        guard isFirst || form.isAllCaps, !form.hasInnerCapital || form.isAllCaps else { return word }
        var best: (text: String, score: Float) = (word, -.infinity)
        for (i, pack) in packs.enumerated() {
            guard let id = pack.casings(of: word).first, pack.logProb(id) + languageScores[i] > best.score else { continue }
            best = (pack.word(id), pack.logProb(id) + languageScores[i])
        }
        guard best.score == -.infinity, !form.isAllCaps else { return best.text }
        return personal.isLearned(word) || supplementary.contains(word) ? word : word.lowercased()
    }

    /// The user writes it with a capital. Learned in small letters too, it was from sentence
    /// starts, before that was known.
    private func isName(_ word: String) -> Bool {
        word.first?.isLowercase == true && (personal.isLearned(word.capitalizedFirst) || supplementary.contains(word.capitalizedFirst))
    }

    /// The context as pairs and triples are stored.
    private func normalized(_ context: TypingContext) -> [String] {
        guard let first = context.words.first else { return [] }
        return [truecased(first, isFirst: context.words.count == 1)] + context.words.dropFirst()
    }

    // MARK: Languages

    /// Log of how much each language is expected.
    private var languageWeights: [Float] {
        let total = log(languageScores.reduce(0) { $0 + exp($1) })
        return languageScores.map { $0 - total }
    }

    private func weighLanguages(_ word: String, _ context: TypingContext) {
        let form = TypedForm(word), codes = KeyAlphabet.codes(word)
        guard !codes.isEmpty else { return }
        var scores: [Float] = [], known = false
        for (i, pack) in packs.enumerated() {
            let model = context == self.context ? decoder.contexts[i] : pack.context(after: context)
            var score = -Float.infinity
            for id in pack.casings(of: word) where form.isExactly(pack.word(id)) || form.isAllCaps { score = max(score, pack.logProb(id, in: model)) }
            if score > -.infinity { known = true } else { score = pack.logProb(ReservedWord.unknown, in: model) + pack.characterLogProb(codes) }
            scores.append(score)
        }
        // A name says nothing about the language around it.
        guard known, let best = scores.max() else { return }
        let p = parameters
        if !hasWeighedLanguages {
            hasWeighedLanguages = true
            for i in packs.indices { languageScores[i] = 0 }
        }
        for i in packs.indices { languageScores[i] = p.languageDecay * languageScores[i] + max(scores[i] - best, -p.languageStep) }
        let top = languageScores.max()!
        for i in packs.indices { languageScores[i] = max(languageScores[i] - top, -p.languageBound) }
    }
}

extension StringProtocol {
    /// As at the start of a sentence. A first word like iPhone or eBay stays as it is there too.
    public var capitalizedFirst: String {
        guard let first, first.isLowercase, !prefix(while: { $0 != " " }).contains(where: \.isUppercase) else { return String(self) }
        return first.uppercased() + dropFirst()
    }
}
