import CoreGraphics
import Foundation
import UmlautLanguage
import UmlautLayout
import UmlautServices

extension TextSession {

    // MARK: Glides

    func glide(_ path: [CGPoint], _ times: [TimeInterval]) {
        onGlidePreview?(nil)
        guard traits.allowsGlide, options.glides, let engine, !cursorIsInsideWord else { typeLastKey(of: path); return }
        // A half-typed word is finished the way a space would.
        if let last = before.last, !last.isWhitespace {
            finishWord(trigger: " ")
            settle(nil)
        }
        let joined = needsSpaceBeforeNextWord, openWord = openGlide()
        if openWord.isEmpty { goOn() }
        var contexts: [(context: TypingContext, logProb: Float)] = openWord.map { ($0.context, $0.logProb) }
        if contexts.isEmpty { contexts = [(context(before: (joined ? before + " " : before)[...]), 0)] }
        let (index, candidates) = engine.glide(path, times: times.count == path.count ? times : nil, after: contexts, limit: 4)
        guard let best = candidates.first else { goOn(); typeLastKey(of: path); return }
        if index > 0 {
            replace(openWord[0].text + " ", with: openWord[index].text + " ")
            guess = self.contexts(of: openWord[index].text, endingWithSpace: true)
        }
        goOn()
        if joined { insert(" ") }
        let text = options.justinMode ? shifted("Justin") : shifted(best.text)
        insert(text + " ")
        lastCommit = .glide(text: text, alternates: options.justinMode ? [] : candidates.dropFirst().map { shifted($0.text) })
        lastGlide = candidates.map { (shifted($0.text), log($0.confidence)) }.filter { $0.0 == text || $0.0 != deletedGlide }
        deletedGlide = nil
        autoSpace = true
        guess = self.contexts(of: text, endingWithSpace: true)
        shiftConsumed()
    }

    /// What the glide right before the cursor may have been, as long as nobody has touched the word:
    /// the next one may show that it was something else.
    private func openGlide() -> [(text: String, context: TypingContext, logProb: Float)] {
        guard correctsWords, !options.justinMode, autoSpace, case .glide(let text, _) = lastCommit, lastGlide.count > 1, lastGlide[0].text == text,
              before.hasSuffix(text + " "), !document.isStuck() else { return [] }
        let start = before.dropLast(text.count + 1)
        return lastGlide.map { ($0.text, context(before: (start + $0.text + " ")[...]), $0.logProb) }
    }

    /// A new word can't follow the text directly ("Hallo|", "Hallo,|", "„Hallo“|"), unlike after a bracket or slash.
    private var needsSpaceBeforeNextWord: Bool {
        // What stands before a quotation mark tells whether it opens or closes.
        guard let last = before.last(where: { !Self.quotes.contains($0) }) else { return false }
        return !last.isWhitespace && !"([{„‚'/-#@".contains(last)
    }

    /// Only a key that types: a glide that ends on return must not send the message.
    private func typeLastKey(of path: [CGPoint]) {
        guard let end = path.last, let key = geometry?.keyFrame(at: end)?.key, key.isTyping || key.action == .space else { return }
        handle(.tap(key, at: nil))
    }

    func preview(_ path: [CGPoint], _ times: [TimeInterval]) {
        guard traits.allowsGlide, options.glides, let engine, !cursorIsInsideWord else { return }
        let context = context(before: (needsSpaceBeforeNextWord ? before + " " : before)[...])
        guard let best = engine.glide(path, times: times.count == path.count ? times : nil, context: context, limit: 1).first else { return }
        onGlidePreview?(options.justinMode ? shifted("Justin") : shifted(best.text))
    }

    /// Shift as the user set it on top of the engine's own casing.
    private func shifted(_ text: String) -> String {
        switch state.shift {
        case .locked: return text.uppercased()
        case .on: return text.capitalizedFirst
        case .off: return text
        }
    }

    // MARK: Strip

    func strip() -> [StripItem] {
        guard traits.allowsSuggestions, state.layer == .letters else { return [] }
        if options.justinMode { return [StripItem(Self.justin(like: word), word.isEmpty ? .prediction : .primary)] }
        guard let engine else { return [] }
        let items = word.isEmpty ? stripBetweenWords(engine) : stripWhileTyping(engine)
        // Where nothing may change by itself, a shortcut is one tap away.
        guard !traits.allowsCorrection, let shortcut = typedShortcut() else { return items }
        return [StripItem(shortcut.expansion, .alternate)] + items.prefix(2)
    }

    private func stripWhileTyping(_ engine: TypingEngine) -> [StripItem] {
        let reading = engine.reading
        let correction = correction
        let primary = correction?.text ?? word
        var others = reading.candidates.map(\.text).filter { $0.lowercased() != primary.lowercased() }
        if !options.suggestsWords { others.removeAll { $0.count > word.count + 1 } }
        var items = [StripItem(primary, .primary)]
        if correction != nil {
            items.insert(StripItem(word, .literal), at: 0)
        } else if !others.isEmpty {
            items.insert(StripItem(others.removeFirst(), .alternate), at: 0)
        }
        if let symbol = emojiItems(for: primary, limit: 1).first { items.append(symbol) }
        else if let next = others.first { items.append(StripItem(next, .alternate)) }
        return items
    }

    private func stripBetweenWords(_ engine: TypingEngine) -> [StripItem] {
        if case .glide(let text, let alternates) = lastCommit {
            var items = [StripItem(text, .primary)]
            if let first = alternates.first { items.insert(StripItem(first, .alternate), at: 0) }
            if let second = alternates.dropFirst().first { items.append(StripItem(second, .alternate)) }
            return items
        }
        if let assistant = assistantItems() {
            if assistant.fills { return assistant.items }
            return Array((assistant.items + predictions(engine)).prefix(3))
        }
        // The word a correction replaced stays one tap away for as long as it is the last thing typed.
        if case .correction(let typed, let corrected, let trigger) = lastCommit, before.hasSuffix(corrected + trigger) {
            return Array(([StripItem(typed, .literal)] + predictions(engine)).prefix(3))
        }
        let symbols = options.suggestsWords && before.last == " " ? emojiItems(for: lastWord(), limit: 1) : []
        return Array(predictions(engine).prefix(3 - symbols.count)) + symbols
    }

    private func predictions(_ engine: TypingEngine) -> [StripItem] {
        guard options.suggestsWords, !cursorIsInsideWord else { return [] }
        return engine.predictions(after: context(before: before[...]), limit: 3).map { StripItem($0.text, .prediction) }
    }

    private func emojiItems(for word: String, limit: Int) -> [StripItem] {
        guard options.suggestsEmoji, !word.isEmpty, let emoji else { return [] }
        return emoji(word).prefix(limit).map { StripItem($0, .emoji) }
    }

    private func lastWord() -> String { context(before: before[...]).words.last ?? "" }

    private func assistantItems() -> (items: [StripItem], fills: Bool)? {
        if hasSelection { return nil }
        if let sentence = assistantSentence, AIText.lastSentence(in: before)?.sentence == sentence.original {
            return ([StripItem(sentence.corrected, .assistant)], true)
        }
        guard let continuations = assistantContinuations, continuations.context == before else { return nil }
        return (continuations.items.prefix(2).map { StripItem($0, .assistant) }, false)
    }

    // MARK: Picking from the strip

    /// Whether a letter still held down when `item` is picked goes on with the word it replaces.
    /// Otherwise the item is about the word before, and the letter starts the next one.
    public func heldLettersBelong(to item: StripItem) -> Bool { !word.isEmpty || item.kind == .prediction }

    public func pick(_ item: StripItem) {
        let typed = word
        switch item.kind {
        case .assistant:
            if assistantSentence?.corrected == item.text { applyAssistantSentence() } else { insertAssistantText(item.text) }
            return
        case .emoji:
            // While typing the emoji takes the word's place; after the space it joins it.
            goOn()
            if !typed.isEmpty { delete(typed.count) }
            insert(item.text + " ")
            lastCommit = .picked
        case .literal:
            doubtfulStop = nil
            if typed.isEmpty, case .correction(let original, let corrected, let trigger) = lastCommit {
                restore(original, insteadOf: corrected + trigger)
                insert(trigger)
            } else {
                let correction = engine?.reading.correction
                rejectCorrection(of: correction?.kind == .joined ? replacement(of: typed, by: correction?.text ?? typed)?.old ?? typed : typed)
                learn(typed)
                learnTaps(typed: typed, meant: typed)
                insert(" ")
            }
            lastCommit = nil
        default:
            if !traits.allowsCorrection, let shortcut = typedShortcut(), shortcut.expansion == item.text {
                replace(shortcut.trigger, with: item.text)
                insert(" ")
                lastCommit = .picked
            } else if typed.isEmpty, case .glide(let text, let alternates) = lastCommit, before.hasSuffix(text + (autoSpace ? " " : "")) {
                delete(text.count + (autoSpace ? 1 : 0))
                insert(item.text + " ")
                lastCommit = .glide(text: item.text, alternates: [text] + alternates.filter { $0 != item.text })
                lastGlide.removeAll()
                guess = contexts(of: item.text, endingWithSpace: true)
            } else {
                let text = options.justinMode ? Self.justin(like: typed) : item.text
                let (old, new) = typed.isEmpty ? (typed, text) : replacement(of: typed, by: text) ?? (typed, text)
                learnTaps(typed: old, meant: text)
                goOn()
                if typed.isEmpty, needsSpaceBeforeNextWord { insert(" ") }
                replace(old, with: new)
                insert(" ")
                learn(text, endingWithSpace: true)
                lastCommit = .picked
            }
        }
        autoSpace = before.last == " "
        shiftConsumed()
        settle(nil)
    }

    // MARK: Emoji and assistant panels

    public func insertFromPanel(_ text: String) {
        goOn()
        forgetLastWord()
        insert(text)
        settle(nil)
    }

    public func deleteFromPanel() {
        forgetLastWord()
        delete(1)
        settle(nil)
    }

    public var textBeforeCursor: String { before }
    public var selectedText: String? { document.selectedText }

    /// Replaces `source` at the end of the text; false when the text no longer ends with it.
    @discardableResult
    public func replaceEnding(_ source: String, with replacement: String) -> Bool {
        guard !hasSelection, before.hasSuffix(source) else { return false }
        forgetAssistant()
        replace(source, with: replacement)
        settle(nil)
        return true
    }

    /// Replaces `source` if it is still what is selected.
    public func replaceSelection(_ source: String, with replacement: String) -> Bool {
        reread()
        guard document.state.selection == source else { return false }
        forgetAssistant()
        insert(replacement)
        settle(nil)
        return true
    }

    /// Inserts a continuation with the spaces it needs; returns exactly what went in, for undo.
    @discardableResult
    public func insertAssistantText(_ text: String) -> String {
        goOn()
        let trailing = text.last?.isWhitespace == true ? "" : " "
        let inserted = AIText.joiner(before: before, continuation: text) + text + trailing
        forgetAssistant()
        insert(inserted)
        lastCommit = .picked
        autoSpace = !trailing.isEmpty
        shiftConsumed()
        settle(nil)
        return inserted
    }

    private func applyAssistantSentence() {
        guard let sentence = assistantSentence, let found = AIText.lastSentence(in: before), found.sentence == sentence.original else {
            assistantSentence = nil
            return
        }
        forgetAssistant()
        replace(found.sentence + found.trailing, with: sentence.corrected + found.trailing)
        settle(nil)
    }

    private func forgetAssistant() {
        forgetLastWord()
        if assistantSentence != nil { assistantSentence = nil }
        if assistantContinuations != nil { assistantContinuations = nil }
    }
}
