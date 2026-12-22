import Foundation

@MainActor extension AppModel {
    var canCheckCapabilities: Bool {
        canReadModem && hasSelectedSSHSession && capabilityCheck == nil
    }

    var visibleCapabilities: ModemCapabilities? { capabilities?.showingCards(cardReadiness) }

    var canCheckCards: Bool {
        canCheckCapabilities && canReadEsim && capabilities?.bindingComplete == true &&
            capabilities?.features.contains(where: {
                ($0.id == "physical-euicc" || $0.id == "native-esim") && $0.state == "needs_check"
            }) == true
    }

    /// This action does not populate the editable eSIM inventory or authorize
    /// profile operations. The card reader checks both routes in one request.
    func checkCardCapabilities() {
        guard canCheckCards, let session = channelSession else { return }
        let config = connection, assets = resources
        clearEsim()
        capabilityMessage = ""
        busy = true; progress = 0
        append(L10n.text("Проверяю SIM и eSIM…", "Checking SIM and eSIM…"))
        operationTask = Task { [weak self] in
            guard let self else { return }
            defer { busy = false; operationTask = nil }
            do {
                let read = try await Task.detached(priority: .userInitiated) {
                    _ = try session.requireSSH()
                    let reply = try EsimService(connection: config, resources: assets)
                        .perform(.discover, expected: nil, target: nil, progress: { _ in })
                    _ = try session.requireSSH()
                    return CardReadiness(reply.targets ?? [])
                }.value
                guard !Task.isCancelled, firmwareSupportSelectionMatches(config, session: session) else { return }
                cardReadiness = read
                append(L10n.text("Проверка карт завершена.", "Card check complete."), progress: 1)
            } catch {
                guard firmwareSupportSelectionMatches(config, session: session) else { return }
                cardReadiness = CardReadiness([])
                capabilityMessage = L10n.text("Чтение карт не завершено. Проверьте подключение и повторите попытку.", "Card read incomplete. Check your connection and retry.")
                append(capabilityMessage)
            }
        }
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
