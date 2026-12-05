import UIKit

/// Typr: one swipe-left rewrite at a time, from reading the text to Undo rewrite. While it
/// runs the strip says what it rewrites and offers Cancel; a failure leaves the text as it
/// was and says why for `messageDuration`. A rewrite of the cursor's paragraph only (the field
/// couldn't be read whole) says so with Undo before the strip's Undo rewrite takes over.
@MainActor
final class TyprRewriteController {
    typealias Rewrite = @MainActor (String) async -> TyprRewriter.Outcome

    static let messageDuration: Duration = .seconds(4)

    enum NoticeAction: Equatable {
        case cancel
        case undo
        case dismiss
    }

    private enum Phase {
        case idle
        case running
        /// Cancel can't stop the edit any more.
        case replacing
    }

    private(set) var notice: KeyboardStripNotice?
    private(set) var noticeAction: NoticeAction?
    /// What Undo rewrite puts back; nil once anything else is typed (`forgetUndo`).
    private(set) var undo: TyprRewriteUndo?
    /// The last rewrite's milliseconds: reading the text, the provider, replacing it.
    private(set) var timings: (read: Int, cloud: Int, replace: Int)?
    var isRunning: Bool { phase != .idle }
    var messageDuration = TyprRewriteController.messageDuration
    /// The notice or Undo changed.
    var onChange: (() -> Void)?
    /// The rewrite or its undo changed the text.
    var onEdit: (() -> Void)?

    private var phase = Phase.idle
    private var task: Task<Void, Never>?
    private var noticeTimer: Task<Void, Never>?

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
        phase = .running
        show(TyprRewrite.Message.rewriting, detail: "", action: .cancel)
        let task = Task { await run(target: target, rewrite: rewrite) }
        self.task = task
        return task
    }

    /// Stops a running rewrite before it edits anything; the text stays as it was.
    func cancel() {
        guard phase == .running else { return }
        task?.cancel()
        notice = nil
        noticeAction = nil
        onChange?()
    }

    /// The notice's chip or ✕ was tapped; false when the strip shows no notice of ours.
    func noticeTapped(target: KeyboardTextTarget, dismiss: Bool = false) -> Bool {
        guard notice != nil, let action = noticeAction else { return false }
        if dismiss || action == .dismiss {
            hideNotice()
        } else if action == .cancel {
            cancel()
        } else {
            undoRewrite(target: target)
        }
        return true
    }

    /// Puts the original text back; nil when there is nothing to undo.
    @discardableResult
    func undoRewrite(target: KeyboardTextTarget) -> Task<Bool, Never>? {
        guard let undo else { return nil }
        self.undo = nil
        notice = nil
        noticeAction = nil
        onChange?()
        return Task {
            let done = await TyprRewriteEditor(target: target).undo(undo)
            if done { onEdit?() } else { showMessage(TyprRewrite.Message.undoFailed) }
            return done
        }
    }

    /// Something else was typed or dictated: Undo rewrite would take back the wrong text.
    func forgetUndo() {
        guard undo != nil else { return }
        undo = nil
        if noticeAction == .undo {
            notice = nil
            noticeAction = nil
        }
        onChange?()
    }

    private func run(target: KeyboardTextTarget, rewrite: Rewrite) async {
        defer {
            phase = .idle
            task = nil
        }
        let clock = ContinuousClock()
        let started = clock.now
        let read = await TyprRewriteReader(target: target).read()
        guard !Task.isCancelled else { return }
        guard case .scope(let scope) = read else {
            if case .refused(let reason) = read { showMessage(reason) }
            return
        }
        let readAt = clock.now
        let detail = switch scope.kind {
        case .selection: TyprRewrite.Message.selection
        case .field: TyprRewrite.Message.wholeText
        case .paragraph(let reason): reason
        }
        show(TyprRewrite.Message.rewriting, detail: detail, action: .cancel)
        let outcome = await rewrite(scope.text)
        guard !Task.isCancelled else { return }
        let answeredAt = clock.now
        let rewritten: String
        switch outcome {
        case .failed(let reason):
            return showMessage(reason)
        case .rewritten(let text):
            rewritten = text
        }
        guard rewritten != scope.text else { return showMessage(TyprRewrite.Message.unchanged) }
        phase = .replacing
        let undo: TyprRewriteUndo
        switch await TyprRewriteEditor(target: target).replace(scope, with: rewritten) {
        case .failure(.changed):
            return showMessage(TyprRewrite.Message.changed)
        case .failure(.partial):
            onEdit?()
            return showMessage(TyprRewrite.Message.partial)
        case .success(let done):
            undo = done
        }
        timings = (Self.ms(started, readAt), Self.ms(readAt, answeredAt), Self.ms(answeredAt, clock.now))
        self.undo = undo
        onEdit?()
        if case .paragraph = scope.kind {
            show(TyprRewrite.Message.rewroteParagraph, detail: "", action: .undo)
            hideNotice(after: messageDuration)
        } else {
            notice = nil
            noticeAction = nil
        }
        onChange?()
    }

    private static func ms(_ from: ContinuousClock.Instant, _ to: ContinuousClock.Instant) -> Int {
        let duration = to - from
        return Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000)
    }

    private func show(_ title: String, detail: String, action: NoticeAction) {
        noticeTimer?.cancel()
        let button = switch action {
        case .cancel: TyprRewrite.Message.cancel
        case .undo: TyprRewrite.Message.undo
        case .dismiss: ""
        }
        notice = KeyboardStripNotice(title: title, detail: detail, button: button, dismissible: action == .dismiss)
        noticeAction = action
        onChange?()
    }

    private func showMessage(_ detail: String) {
        show(TyprRewrite.Message.failed, detail: detail, action: .dismiss)
        hideNotice(after: messageDuration)
    }

    private func hideNotice(after delay: Duration? = nil) {
        noticeTimer?.cancel()
        guard let delay else {
            notice = nil
            noticeAction = nil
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
    /// Hooks the rewrite to the Hex key's swipe left and VoiceOver actions, once at setup.
    func typrInstallRewrite() {
        hexKey.onTyprSwipeLeft = { [weak self] in self?.typrStartRewrite() }
        typrRewrite.onChange = { [weak self] in self?.typrRewriteChanged() }
        typrRewrite.onEdit = { [weak self] in
            guard let self else { return }
            self.engine.forgetTextAroundKeys()
            self.engine.textDidChange()
            self.refreshReturnKey()
        }
        hexKey.accessibilityCustomActions = (hexKey.accessibilityCustomActions ?? []) + [
            UIAccessibilityCustomAction(name: TyprRewrite.Message.rewriteAction) { [weak self] _ in
                guard let self, self.hexKey.typrJoinsSpace, self.model.hasFullAccess else { return false }
                self.typrStartRewrite()
                return true
            },
        ]
    }

    /// A swipe left on the joined Typr key.
    func typrStartRewrite() {
        engine.commitHangulComposition()
        let rewrite: TyprRewriteController.Rewrite? = TyprRewriter.credentials().map { credentials in
            let known = TyprKnownWords.current()
            return { text in
                await TyprRewriter.live.rewrite(
                    text, provider: credentials.provider, model: credentials.model, apiKey: credentials.key, known: known
                )
            }
        }
        // A dictation's Undo would take back the wrong text afterwards.
        hideUndo()
        typrRewrite.start(target: engine.target, rewrite: rewrite)
        typrVoiceLockFeedback()
    }

    /// Undo in the strip: true when it was Undo rewrite.
    func typrUndoRewrite() -> Bool {
        typrRewrite.undoRewrite(target: engine.target) != nil
    }

    func typrRewriteNoticeTapped(dismiss: Bool = false) -> Bool {
        typrRewrite.noticeTapped(target: engine.target, dismiss: dismiss)
    }

    private func typrRewriteChanged() {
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
