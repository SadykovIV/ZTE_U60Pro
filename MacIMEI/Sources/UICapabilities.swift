import SwiftUI

extension ContentView {
    private func stateLabel(_ state: String) -> String {
        switch state {
        case "prerequisites_met": return L10n.text("Условия выполнены", "Prerequisites met")
        case "blocked": return L10n.text("Есть ограничения", "Requirements unmet")
        case "needs_check": return L10n.text("Нужна проверка", "Check separately")
        case "unknown": return L10n.text("Мало данных", "Insufficient data")
        default: return L10n.text("Все", "All")
        }
    }

    var capabilitiesPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            StudioCard {
                HStack {
                    Label(L10n.text("Возможности модема", "Modem capabilities"), systemImage: "checklist")
                        .font(.system(size: 17, weight: .semibold))
                    Spacer()
                    if let token = model.capabilityCheck {
                        Button(L10n.text("Отменить", "Cancel")) { token.cancel() }
                            .buttonStyle(StudioButtonStyle())
                    } else if model.hasSelectedSSHSession {
                        Button(L10n.text("Проверить возможности", "Check capabilities")) {
                            capabilityFilter = "all"
                            model.checkCapabilities()
                        }.buttonStyle(StudioButtonStyle(prominent: true)).disabled(!model.canCheckCapabilities)
                    } else if model.connected && model.canRefreshModem {
                        Button(L10n.text("Подключиться заново", "Reconnect"), action: model.connect)
                            .buttonStyle(StudioButtonStyle(prominent: true))
                    } else {
                        Button(L10n.text("К подключению", "Connection settings")) {
                            preparationSection = .connection
                            page = .preparation
                        }.buttonStyle(StudioButtonStyle(prominent: true))
                    }
                }
                if let result = model.visibleCapabilities {
                    HStack {
                        Text(result.profile.map { L10n.text("Профиль ", "Profile ") + $0.uppercased() }
                            ?? L10n.text("Профиль прошивки не определён", "Firmware profile unknown"))
                        Spacer()
                        Text(result.checkedAt, format: .dateTime.day().month().hour().minute())
                    }.font(.system(size: 13, weight: .medium))
                    if !result.bindingComplete {
                        Text(L10n.text("Не удалось подтвердить устройство или сеанс загрузки. Выводы ограничены.",
                                       "Device or boot identity is incomplete. Results are limited.")).foregroundStyle(StudioStyle.warning)
                    } else if result.partial {
                        Text(L10n.text("Часть проверок не завершилась. Разверните строку, чтобы увидеть причину.",
                                       "Some checks did not finish. Expand a row for details.")).foregroundStyle(StudioStyle.warning)
                    }
                    if result.bindingComplete && model.capabilities?.features.contains(where: {
                        ["physical-euicc", "native-esim"].contains($0.id) && $0.state == "needs_check"
                    }) == true {
                        HStack(spacing: 12) {
                            Button(L10n.text("Проверить SIM и eSIM", "Check SIM and eSIM")) {
                                capabilityFilter = "all"
                                model.checkCardCapabilities()
                            }.buttonStyle(StudioButtonStyle(prominent: model.cardReadiness == nil)).disabled(!model.canCheckCards)
                            if let read = model.cardReadiness {
                                Text(L10n.text("Карты проверены", "Cards checked"))
                                Text(read.checkedAt, style: .time)
                            }
                        }
                        Text(L10n.text("Отдельная проверка временно запускает агент на модеме и читает обе карты. Активная SIM и профили не меняются.", "This separate check runs a temporary agent on the modem and reads both cards. The active SIM and profiles stay unchanged."))
                            .foregroundStyle(StudioStyle.secondary)
                    }
                    Text(L10n.text("Результаты относятся к моменту проверки. Перед изменениями программа заново проверит требования выбранной операции.",
                                   "Results describe the last check. Each operation verifies its own requirements again before making changes."))
                        .foregroundStyle(StudioStyle.secondary)
                } else {
                    Text(model.hasSelectedSSHSession
                         ? L10n.text("Проверка займёт несколько минут. Программа прочитает сведения по SSH без установки агента и изменения настроек.",
                                     "This may take a few minutes. The check reads over SSH without installing an agent or changing settings.")
                         : L10n.text("Подключитесь по SSH. Проверка доступна и для неизвестной прошивки.",
                                     "Connect over SSH. Unknown firmware can also be checked."))
                        .foregroundStyle(StudioStyle.secondary)
                    if model.capabilityCheck != nil { ProgressView(value: model.progress) }
                }
                if model.terminalActive {
                    Text(L10n.text("Закройте терминал, чтобы начать проверку.", "Close the terminal to start the check."))
                }
                if !model.capabilityMessage.isEmpty {
                    Text(model.capabilityMessage).foregroundStyle(StudioStyle.warning).textSelection(.enabled)
                }
            }
            if let result = model.visibleCapabilities {
                Picker(L10n.text("Результат", "Result"), selection: $capabilityFilter) {
                    ForEach(["all", "prerequisites_met", "blocked", "needs_check", "unknown"], id: \.self) { state in
                        let count = result.features.filter { state == "all" || $0.state == state }.count
                        Text(stateLabel(state) + " · \(count)").tag(state)
                    }
                }.pickerStyle(.segmented).labelsHidden()
                StudioCard {
                    let rows = result.features.filter { capabilityFilter == "all" || $0.state == capabilityFilter }
                    if rows.isEmpty { Text(L10n.text("Нет результатов для этого фильтра.", "No results for this filter.")) }
                    ForEach(rows) { item in
                        capabilityRow(item)
                        if item.id != rows.last?.id { Divider() }
                    }
                }
                Button(L10n.text("Открыть диагностику", "Open diagnostics")) {
                    preparationSection = .diagnostics
                    page = .preparation
                }.buttonStyle(StudioButtonStyle())
            }
        }.font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
    }

    private func capabilityRow(_ item: ResearchFeatureResult) -> some View {
        let met = item.state == "prerequisites_met"
        let blocked = item.state == "blocked"
        let color = met ? Color.mint : blocked ? StudioStyle.warning : StudioStyle.secondary
        return DisclosureGroup {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(item.evidence.indices, id: \.self) { index in
                    Text("• " + item.evidence[index].text(L10n.language))
                }
                Text(item.limitations.text(L10n.language)).foregroundStyle(StudioStyle.secondary)
                Button(L10n.text("Открыть раздел", "Open section")) { openFeature(item.id) }
                    .buttonStyle(StudioButtonStyle())
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 12).textSelection(.enabled)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: met ? "checkmark.circle" : blocked ? "exclamationmark.triangle" : item.state == "needs_check" ? "magnifyingglass" : "questionmark.circle")
                    .foregroundStyle(color).frame(width: 16)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title.text(L10n.language)).font(.system(size: 13, weight: .medium))
                    if ["full-restore", "physical-euicc", "native-esim"].contains(item.id), let first = item.evidence.first {
                        Text(first.text(L10n.language)).font(.system(size: 12)).foregroundStyle(StudioStyle.secondary)
                    }
                }
                Spacer()
                Text(stateLabel(item.state)).foregroundStyle(color)
            }.fixedSize(horizontal: false, vertical: true)
        }
    }

    private func openFeature(_ id: String) {
        switch HardwareCatalog.destinations[id] {
        case .connection: preparationSection = .connection; page = .preparation
        case .agent: preparationSection = .agent; page = .preparation
        case .localization: preparationSection = .localization; page = .preparation
        case .accounts: administrationSection = .access; page = .administration
        case .backups: administrationSection = .backups; page = .administration
        case .esim: page = .esim
        case .catalog: applicationSection = .available; page = .applications
        case .display: launcherSection = .information; page = .display
        case .imei: imeiSection = .imei; page = .imei
        case .ttl: page = .ttl
        case .vpn: page = .vpn
        case nil: preparationSection = .diagnostics; page = .preparation
        }
    }
}
