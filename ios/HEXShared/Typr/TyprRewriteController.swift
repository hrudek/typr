import UIKit

/// Typr: one rewrite at a time (Rewrite with AI in the Hex key's menu), from reading the text
/// to Undo rewrite. While it reads or waits for the provider the strip says what it rewrites
/// and offers Cancel; while it moves the cursor and edits (reading, replacing, undoing) the
/// keys wait (`holdsKeys`), since a key typed in between would land where the next step doesn't
/// expect it. A failure leaves the text as it was and says why for `messageDuration`; when the
/// original can't be put back in the field, the strip keeps it with Copy original until that
/// or ✕ is tapped. A rewrite of the cursor's paragraph only (the field couldn't be read whole)
/// says so with Undo before the strip's Undo rewrite takes over.
@MainActor
final class TyprRewriteController {
    typealias Rewrite = @MainActor (String) async -> TyprRewriter.Outcome

    static let messageDuration: Duration = .seconds(4)

    enum Phase: Equatable {
        case idle
        case reading
        case waiting
        case replacing
        case undoing
    }

    enum NoticeAction: Equatable {
        case cancel
        case undo
        case dismiss
        case copyOriginal
    }

    private(set) var phase = Phase.idle
    private(set) var notice: KeyboardStripNotice?
    private(set) var noticeAction: NoticeAction?
    /// What Undo rewrite puts back; nil once anything else is typed (`forgetUndo`).
    private(set) var undo: TyprRewriteUndo?
    /// The notice, Undo or the phase changed.
    var onChange: (() -> Void)?
    /// The rewrite or its undo changed the text.
    var onEdit: (() -> Void)?
    /// Where Copy original puts the original.
    var copy: (String) -> Void = { UIPasteboard.general.string = $0 }
    /// The text Copy original offers, while its notice shows.
    private(set) var original: String?

    private var task: Task<Void, Never>?
    private var noticeTimer: Task<Void, Never>?

    /// The keys and the Typr key wait while the rewrite moves the cursor or edits.
    var holdsKeys: Bool { phase == .reading || phase == .replacing || phase == .undoing }

    /// Starts a rewrite of the selection or the field; nil when none starts (one is running,
    /// the field takes none, or `rewrite` is nil for want of an API key).
    @discardableResult
    func start(target: KeyboardTextTarget, rewrite: Rewrite?) -> Task<Void, Never>? {
        guard phase == .idle else { return nil }
        if let refusal = TyprRewrite.refusal(
            isSecure: target.isSecureTextEntry,
            keyboardType: target.keyboardType,
            textContentType: target.textContentType
        ) {
            showMessage(refusal)
            return nil
        }
        guard let rewrite else {
            showMessage(TyprRewrite.Message.noKey)
            return nil
        }
        undo = nil
        phase = .reading
        show(TyprRewrite.Message.rewriting, detail: "", action: .cancel)
        let task = Task { await run(target: target, rewrite: rewrite) }
        self.task = task
        return task
    }

    /// Stops a rewrite before it edits anything; the text stays as it was.
    func cancel() {
        guard phase == .reading || phase == .waiting else { return }
        task?.cancel()
        hideNotice()
    }

    /// The notice's chip or ✕ was tapped; false when the strip shows no notice of ours.
    func noticeTapped(target: KeyboardTextTarget, dismiss: Bool = false) -> Bool {
        guard notice != nil, let action = noticeAction else { return false }
        switch action {
        case _ where dismiss, .dismiss:
            hideNotice()
        case .cancel:
            cancel()
        case .undo:
            undoRewrite(target: target)
        case .copyOriginal:
            if let original { copy(original) }
            showMessage(TyprRewrite.Message.copied)
        }
        return true
    }

    /// Puts the original text back; nil when there is nothing to undo or a rewrite is running.
    @discardableResult
    func undoRewrite(target: KeyboardTextTarget) -> Task<Bool, Never>? {
        guard phase == .idle, let undo else { return nil }
        self.undo = nil
        phase = .undoing
        show(TyprRewrite.Message.undoing, detail: "", action: nil)
        return Task {
            let done = await TyprRewriteEditor(target: target).undo(undo)
            phase = .idle
            onEdit?()
            if done {
                hideNotice()
            } else {
                offerOriginal(undo.original, TyprRewrite.Message.undoFailed)
            }
            return done
        }
    }

    /// Something else was typed or dictated: Undo rewrite would take back the wrong text.
    func forgetUndo() {
        guard undo != nil else { return }
        undo = nil
        if noticeAction == .undo { hideNotice() } else { onChange?() }
    }

    private func run(target: KeyboardTextTarget, rewrite: Rewrite) async {
        defer {
            phase = .idle
            task = nil
            onChange?()
        }
        let read = await TyprRewriteReader(target: target).read()
        guard !Task.isCancelled else { return }
        guard case .scope(let scope) = read else {
            if case .refused(let reason) = read { showMessage(reason) }
            return
        }
        let detail = switch scope.kind {
        case .selection: TyprRewrite.Message.selection
        case .field: TyprRewrite.Message.wholeText
        case .paragraph(let reason): reason
        }
        phase = .waiting
        show(TyprRewrite.Message.rewriting, detail: detail, action: .cancel)
        let outcome = await rewrite(scope.text)
        guard !Task.isCancelled else { return }
        let rewritten: String
        switch outcome {
        case .failed(let reason):
            return showMessage(reason)
        case .rewritten(let text):
            rewritten = text
        }
        guard rewritten != scope.text else { return showMessage(TyprRewrite.Message.unchanged) }
        phase = .replacing
        show(TyprRewrite.Message.rewriting, detail: TyprRewrite.Message.puttingIn, action: nil)
        switch await TyprRewriteEditor(target: target).replace(scope, with: rewritten) {
        case .changed:
            showMessage(TyprRewrite.Message.changed)
        case .cursorMoved:
            showMessage(TyprRewrite.Message.cursorMoved)
        case .cursorLost:
            showMessage(TyprRewrite.Message.cursorLost)
        case .restored:
            onEdit?()
            showMessage(TyprRewrite.Message.restored)
        case .partial:
            onEdit?()
            offerOriginal(scope.text, TyprRewrite.Message.partial)
        case .done(let done):
            undo = done
            onEdit?()
            if case .paragraph = scope.kind {
                show(TyprRewrite.Message.rewroteParagraph, detail: "", action: .undo)
                hideNotice(after: Self.messageDuration)
            } else {
                hideNotice()
            }
        }
    }

    private func show(_ title: String, detail: String, action: NoticeAction?) {
        noticeTimer?.cancel()
        let button = switch action {
        case .cancel: TyprRewrite.Message.cancel
        case .undo: TyprRewrite.Message.undo
        case .copyOriginal: TyprRewrite.Message.copyOriginal
        case .dismiss, nil: ""
        }
        original = nil
        notice = KeyboardStripNotice(title: title, detail: detail, button: button, dismissible: action == .dismiss || action == .copyOriginal)
        noticeAction = action
        onChange?()
    }

    /// Stays until Copy original or ✕: the original is the only copy left.
    private func offerOriginal(_ text: String, _ detail: String) {
        show(TyprRewrite.Message.failed, detail: detail, action: .copyOriginal)
        original = text
    }

    private func showMessage(_ detail: String) {
        show(TyprRewrite.Message.failed, detail: detail, action: .dismiss)
        hideNotice(after: Self.messageDuration)
    }

    private func hideNotice(after delay: Duration? = nil) {
        noticeTimer?.cancel()
        guard let delay else {
            notice = nil
            noticeAction = nil
            original = nil
            onChange?()
            return
        }
        let shown = notice
        noticeTimer = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.notice == shown, self.phase == .idle else { return }
            self.hideNotice()
        }
    }
}

@MainActor
extension FullKeyboardView {
    /// Hooks the rewrite to the strip and the Hex key's VoiceOver actions, once at setup.
    func typrInstallRewrite() {
        typrRewrite.onChange = { [weak self] in self?.typrRewriteChanged() }
        typrRewrite.onEdit = { [weak self] in
            guard let self else { return }
            self.engine.forgetTextAroundKeys()
            self.engine.textDidChange()
            self.refreshReturnKey()
        }
        hexKey.accessibilityCustomActions = (hexKey.accessibilityCustomActions ?? []) + [
            UIAccessibilityCustomAction(name: TyprRewrite.Message.rewriteAction) { [weak self] _ in
                guard let self, self.model.hasFullAccess else { return false }
                self.typrStartRewrite()
                return true
            },
        ]
    }

    /// The menu's Rewrite with AI: nil (no row) without Full Access, which the provider's
    /// network call needs. Picking it closes the menu and rewrites.
    func typrMenuRewrite() -> (() -> Void)? {
        guard model.hasFullAccess else { return nil }
        return { [weak self] in
            self?.dismissStyleMenu()
            self?.typrStartRewrite()
        }
    }

    /// Rewrite with AI in the menu, or the Hex key's VoiceOver action.
    func typrStartRewrite() {
        guard typrRewrite.phase == .idle else { return }
        engine.commitHangulComposition()
        let rewrite: TyprRewriteController.Rewrite? = TyprRewriter.credentials().map { credentials in
            let known = TyprKnownWords.current()
            return { text in
                await TyprRewriter.live.rewrite(
                    text, provider: credentials.provider, model: credentials.model, apiKey: credentials.key, known: known
                )
            }
        }
        hideUndo()
        if typrRewrite.start(target: engine.target, rewrite: rewrite) != nil { typrVoiceLockFeedback() }
    }

    /// Undo in the strip: true when it was Undo rewrite.
    func typrUndoRewrite() -> Bool {
        typrRewrite.undoRewrite(target: engine.target) != nil
    }

    func typrRewriteNoticeTapped(dismiss: Bool = false) -> Bool {
        typrRewrite.noticeTapped(target: engine.target, dismiss: dismiss)
    }

    private func typrRewriteChanged() {
        let holds = typrRewrite.holdsKeys
        if holds, plane.isUserInteractionEnabled { plane.cancelAllTouches() }
        plane.isUserInteractionEnabled = !holds
        hexKey.isUserInteractionEnabled = !holds
        stripView.typrUndoTitle = typrRewrite.undo != nil ? TyprRewrite.Message.undoRewrite : String(localized: "Undo dictation")
        refreshStrip()
    }
}

@MainActor
extension KeyboardStripView {
    /// Undo dictation, or Undo rewrite after a rewrite.
    var typrUndoTitle: String {
        get { undoChip.configuration?.title ?? "" }
        set {
            guard undoChip.configuration?.title != newValue else { return }
            var chip = undoChip.configuration
            chip?.title = newValue
            undoChip.configuration = chip
            setNeedsLayout()
        }
    }
}
