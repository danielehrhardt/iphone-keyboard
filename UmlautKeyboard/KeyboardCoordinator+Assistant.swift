import UIKit
import UmlautInput
import UmlautServices

/// What a request works on: the selection, or the text before the cursor.
struct AssistantSource {
    let text: String
    let isSelection: Bool
}

extension KeyboardCoordinator: AIPanelDelegate {

    func openAssistant() {
        view.panel = .assistant
        guard let panel = view.aiPanel else { return }
        assistantSource = currentSource()
        panel.open(source: assistantSource?.text, isSelection: assistantSource?.isSelection ?? false,
                   tone: settings.aiRewriteTone, target: settings.aiTranslationTarget)
        panel.modelTitle = settings.aiDefaultModel?.title
        panel.canUndo = canUndoAssistant
        if let error = setupError() { panel.set(phase: .failed(error)) }
    }

    /// Whatever keeps every feature from running, so the panel says it at once.
    private func setupError() -> AIError? {
        guard settings.aiEnabled else { return .disabled }
        guard !session.traits.isSecure else { return .secureField }
        guard hasFullAccess else { return .needsFullAccess }
        guard let model = settings.aiDefaultModel else { return .noModel }
        return assistant.keys.hasKey(for: model.provider) ? nil : .missingKey(model.provider)
    }

    private func currentSource() -> AssistantSource? {
        guard !session.traits.isSecure else { return nil }
        if let selected = session.selectedText, !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return AssistantSource(text: selected, isSelection: true)
        }
        let before = AIText.source(before: session.textBeforeCursor)
        return before.isEmpty ? nil : AssistantSource(text: before, isSelection: false)
    }

    var canUndoAssistant: Bool { lastAssistantEdit.map { session.textBeforeCursor.hasSuffix($0.inserted) } ?? false }

    // MARK: In the strip

    private var answersQuietly: Bool { settings.aiEnabled && hasFullAccess && session.traits.allowsCorrection }

    /// A finished sentence is proofread; a better version shows up in the strip.
    func checkSentence(_ sentence: String) {
        guard answersQuietly, settings.aiAutocorrect else { return }
        assistant.checkSentence(sentence, language: settings.currentLanguage) { [weak self] corrected in
            guard let self, let corrected else { return }
            session.assistantSentence = (sentence, corrected)
        }
    }

    /// The cursor rests after a space: a short pause later, ask how the text could go on.
    func continueText(_ text: String) {
        guard answersQuietly, settings.aiSuggestions else { return }
        assistant.continuations(after: text, language: settings.currentLanguage) { [weak self] items in
            guard let self, !items.isEmpty else { return }
            session.assistantContinuations = (text, items)
        }
    }

    func updateAssistantButton() {
        guard view.strip.assistantState != .busy else { return }
        view.strip.assistantState = session.state.strip.contains { $0.kind == .assistant } ? .ready : .idle
    }

    private func finishRequest() {
        view.strip.assistantState = .idle
        updateAssistantButton()
    }

    // MARK: Panel

    func aiPanel(_ panel: AIPanelView, didRequest feature: AIFeature, tone: AIRewriteTone, target: AITranslationTarget) {
        settings.aiRewriteTone = tone
        settings.aiTranslationTarget = target
        panel.modelTitle = settings.aiModel(for: feature)?.title
        if let error = setupError() { panel.set(phase: .failed(error)); return }
        assistantSource = currentSource()
        guard let source = assistantSource else { panel.set(phase: .failed(.emptySource)); return }
        panel.set(phase: .loading)
        view.strip.assistantState = .busy
        let request = AIRequestSpec(feature: feature, text: source.text, language: settings.currentLanguage, tone: tone, target: target)
        assistant.run(request) { [weak self] result in
            guard let self else { return }
            finishRequest()
            guard view.panel == .assistant, let panel = view.aiPanel, panel.feature == feature else { return }
            switch result {
            case .success(let items):
                panel.set(phase: .results(items))
                feedback.play(.tick)
            case .failure(.cancelled): break
            case .failure(let error): panel.set(phase: .failed(error))
            }
        }
    }

    func aiPanel(_ panel: AIPanelView, didPick result: String) {
        guard let feature = panel.feature else { return }
        if !feature.replacesSource {
            lastAssistantEdit = (session.insertAssistantText(result), "")
        } else {
            guard let source = assistantSource else { panel.set(phase: .failed(.emptySource)); return }
            let replaced = source.isSelection ? session.replaceSelection(source.text, with: result) : session.replaceEnding(source.text, with: result)
            guard replaced else { panel.set(phase: .failed(.textChanged)); return }
            lastAssistantEdit = (result, source.text)
        }
        feedback.play(.glide)
        closePanel()
    }

    func aiPanelDidTapLetters(_ panel: AIPanelView) {
        assistant.cancel()
        finishRequest()
        closePanel()
    }

    func aiPanelDidTapUndo(_ panel: AIPanelView) {
        panel.canUndo = false
        guard let last = lastAssistantEdit, session.replaceEnding(last.inserted, with: last.original) else { return }
        lastAssistantEdit = nil
        feedback.play(.delete)
        closePanel()
    }

    func aiPanelDidTapSettings(_ panel: AIPanelView) { onOpenSettings?() }
}
