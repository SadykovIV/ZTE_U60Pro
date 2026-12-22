import Foundation

@MainActor extension AppModel {
    var canCheckCapabilities: Bool {
        canReadModem && hasSelectedSSHSession && capabilityCheck == nil
    }

    func checkCapabilities() {
        let config = connection, root = storage, assets = resources
        runCapabilityCheck { session, token, update in
            try ModemCapabilities.collect(root: root, resources: assets, connection: config, session: session,
                                          cancellation: token, progress: update)
        }
    }

    func runCapabilityCheck(_ collect: @escaping @Sendable (ReadOnlyChannelSession, ResearchCancellation,
                                   @escaping @Sendable (Double) -> Void) throws -> ModemCapabilities) {
        guard canCheckCapabilities, let session = channelSession else { return }
        let config = connection, token = ResearchCancellation()
        capabilities = nil
        capabilityMessage = ""
        capabilityCheck = token
        busy = true
        progress = 0
        append(L10n.text("Проверяю возможности модема по SSH…", "Checking modem capabilities over SSH…"))
        operationTask = Task { [weak self] in
            guard let self else { return }
            defer {
                capabilityCheck = nil
                busy = false
                operationTask = nil
            }
            do {
                let snapshot = try await withTaskCancellationHandler {
                    try await Task.detached(priority: .userInitiated) { [weak self] in
                        try collect(session, token) { [weak self] fraction in
                            Task { @MainActor [weak self] in
                                guard self?.capabilityCheck === token, !token.cancelled else { return }
                                self?.progress = fraction
                            }
                        }
                    }.value
                } onCancel: { token.cancel() }
                guard !token.cancelled, firmwareSupportSelectionMatches(config, session: session) else {
                    throw CancellationError()
                }
                capabilities = snapshot
                append(L10n.text("Возможности модема проверены.", "Modem capability check complete."), progress: 1)
            } catch {
                guard channelSession === session else { return }
                if token.cancelled || error is CancellationError {
                    capabilityMessage = L10n.text("Проверка отменена.", "Check cancelled.")
                } else {
                    // A missing component is a result, not a connection failure.
                    // Drop the session only if its own proof can no longer be verified.
                    if (try? await Task.detached { try session.readSummary() }.value) == nil {
                        markConnectionUnavailable(L10n.text("Подключитесь по SSH заново.", "Reconnect over SSH."))
                    }
                    capabilityMessage = ActivityJournal.redact(error.localizedDescription)
                }
                append(capabilityMessage, progress: 0)
            }
        }
    }
}
