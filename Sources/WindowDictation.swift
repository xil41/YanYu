import AppKit

/// A single recording owns its draft and floating controls. The keyboard
/// editor can deactivate, start a different composition or disappear without
/// redirecting the recording to the next IMK client.
@MainActor final class WindowDictation: NSObject {
    let session: Session
    private let destination: () -> Bool
    private let present: (Session) -> Void
    private let dismiss: () -> Void
    private var watch: Task<Void,Never>?
    private var started = false
    private var closed = false
    private var refreshing = false
    private var dirty = false

    init(session: Session, destination: @escaping () -> Bool,
         insert: @escaping (String) -> Bool,
         present: @escaping (Session) -> Void, dismiss: @escaping () -> Void) {
        self.session = session
        self.destination = destination
        self.present = present
        self.dismiss = dismiss
        super.init()
        session.keepsLongVoice = true
        session.canAccept = { [weak self] in self?.atOrigin() == true }
        session.canStartLongVoice = session.canAccept
        session.canCommitLongVoice = session.canAccept
        session.commitLongVoice = { [weak self] text in
            guard let self, self.atOrigin(), !self.session.longVoiceAway else {return false}
            return insert(text)
        }
        session.onPick = { [weak session] index in
            guard let session, session.confirmingLongVoice, index == 0 else {return}
            session.select(index)
        }
        session.onUpdate = { [weak self] in self?.refresh() }
    }

    private func atOrigin() -> Bool {
        guard !closed, destination() else {return false}
        return !closed // IMK may synchronously release the client.
    }

    func start() {
        guard !started, !closed else {return}
        started = true
        guard atOrigin(), Options.shared.longVoice, Options.shared.online else {close();return}
        #if !OFFLINE_CHECKS
        let notifications = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.willSleepNotification] {
            notifications.addObserver(self, selector:#selector(suspendCapture), name:name, object:nil)
        }
        DistributedNotificationCenter.default().addObserver(self, selector:#selector(suspendCapture),
            name:Notification.Name("com.apple.screenIsLocked"), object:nil)
        #endif
        session.voiceButton()
        refresh()
        guard !closed else {return}
        // A review has no caption updates to signal a return to the old
        // selection. Refresh only on a transition, never poll when idle.
        watch = Task { [weak self] in
            while !Task.isCancelled {
                do {try await Task.sleep(for:.milliseconds(500))} catch {return}
                guard let self, !self.closed else {return}
                self.focusChanged()
            }
        }
    }

    @objc private func suspendCapture() {
        if session.longVoiceRecording {session.longVoiceAction(.stop)}
        else if session.speech.isBusy && !session.speech.awaitingVerification {cancel()}
    }

    func focusChanged() {
        guard !closed, session.longVoiceVisible else {return}
        let away = !atOrigin()
        if away != session.longVoiceAway {refresh()}
    }

    func refresh() {
        guard started, !closed else {return}
        guard !refreshing else {dirty = true;return}
        refreshing = true
        defer {
            refreshing = false
            if dirty && !closed {
                dirty = false
                DispatchQueue.main.async { [weak self] in self?.refresh() }
            }
        }
        guard session.longVoiceVisible else {close();return}
        let away = !atOrigin()
        guard !closed,session.longVoiceVisible else {close();return}
        session.setLongVoiceAway(away)
        present(session)
    }

    // nil leaves the new editor free to process its own keystrokes. No
    // global keyboard hook. The explicit stop shortcut can never start a
    // second recording, resume the draft or insert into a different app.
    func route(_ event: NSEvent) -> Bool? {
        guard !closed, session.longVoiceVisible else {return nil}
        let origin = atOrigin()
        guard !closed,session.longVoiceVisible else {return nil}
        if origin == session.longVoiceAway {refresh()}
        guard origin, !session.longVoiceAway else {
            let mods = event.modifierFlags.intersection([.control,.option,.command,.shift])
            if (event.keyCode == 38 && mods == [.control]) ||
               (event.keyCode == 9 && mods == [.control,.shift]) {
                if !event.isARepeat {stopOrResume()}
                return true
            }
            return nil
        }
        return session.handle(event)
    }

    func stopOrResume() {
        guard !closed,session.longVoiceVisible else {return}
        if session.longVoiceRecording {session.longVoiceAction(.stop)}
        else if atOrigin() && session.longVoiceCanResume {session.longVoiceAction(.resume)}
        else {refresh()}
    }

    func cancel() {
        guard !closed else {return}
        session.stop()
        close()
    }

    private func close() {
        guard !closed else {return}
        closed = true
        watch?.cancel()
        watch = nil
        #if !OFFLINE_CHECKS
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        #endif
        dismiss()
    }
}
