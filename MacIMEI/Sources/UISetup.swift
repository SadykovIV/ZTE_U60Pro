import SwiftUI

extension SetupPlan.Component {
    var title: String {
        switch self {
        case .access: return L10n.text("SSH, агент и веб-панель", "SSH, agent and dashboard")
        case .vpn: return L10n.text("Компоненты VPN", "VPN components")
        case .launcher: return L10n.text("Плитки на экране модема", "Modem display tiles")
        case .russian: return L10n.text("Русский интерфейс модема", "Russian modem interface")
        }
    }
    var explanation: String {
        switch self {
        case .access: return L10n.text("Для управления с компьютера и из браузера.", "Manage the modem from a computer or browser.")
        case .vpn: return L10n.text("Установит контроллер и ядро. Профиль вы выберете позже.", "Install the controller and VPN core. Choose a profile later.")
        case .launcher: return L10n.text("Launcher добавит страницы на дисплей. Порядок можно изменить позже.", "Launcher adds pages to the modem display. Reorder them later.")
        case .russian: return L10n.text("Включит перевод на совместимом дисплее. Язык приложения останется прежним.", "Translate the modem screen where supported. The desktop language stays the same.")
        }
    }
}

extension ContentView {
    private var setupHeading: String {
        switch model.setup.step {
        case .connection: return L10n.text("Мастер установки", "Setup wizard")
        case .components: return L10n.text("Что установить?", "What would you like to install?")
        case .review: return L10n.text("Проверьте выбор", "Review your selection")
        case .result:
            if model.setup.running { return L10n.text("Идёт установка", "Installing") }
            return model.setup.succeeded ? L10n.text("Установка завершена", "Setup complete") : L10n.text("Установка остановлена", "Setup stopped")
        }
    }

    var setupCard: some View {
        StudioCard {
            HStack(spacing: 10) {
                let labels = [L10n.text("Подключение", "Connection"), L10n.text("Комплект", "Components"),
                              L10n.text("Проверка", "Review"), L10n.text("Установка", "Install")]
                ForEach(SetupPlan.Step.allCases, id: \.rawValue) { step in
                    let active = model.setup.step.rawValue >= step.rawValue
                    Text(String(step.rawValue + 1)).font(.system(size: 12, weight: .semibold))
                        .frame(width: 24, height: 24).background(active ? StudioStyle.accent : StudioStyle.elevated, in: Circle())
                    Text(labels[step.rawValue]).font(.system(size: 12, weight: .medium))
                        .foregroundStyle(active ? StudioStyle.text : StudioStyle.secondary)
                    if step != .result { Rectangle().fill(StudioStyle.line).frame(height: 1) }
                }
            }
            Text(setupHeading).font(.system(size: 20, weight: .semibold))
            switch model.setup.step {
            case .connection: setupConnection
            case .components: setupComponents
            case .review: setupReview
            case .result: setupResult
            }
        }
    }

    private func setupNote(_ text: String, warning: Bool = false) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(warning ? StudioStyle.warning : StudioStyle.secondary)
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }

    private var setupConnection: some View {
        Group {
            if model.setupPending {
                setupNote(L10n.text("Прошлая установка не завершилась. Подключите тот же модем. Программа проверит, что уже выполнено.", "Setup was interrupted. Connect the same modem to check what finished."), warning: true)
            } else if model.connected {
                Label(L10n.text("Модем подключён по SSH", "Modem connected over SSH"), systemImage: "checkmark.circle.fill")
                setupNote(L10n.text("Можно добавить компоненты. Доступ и пароль веб-панели сохранятся.", "Add components without replacing access or the dashboard password."))
            } else {
                setupNote(L10n.text("Подключите компьютер к сети модема и нажмите «Подключиться». Программа сама проверит доступ. Для первой установки нужен USB-кабель с передачей данных.", "Join the modem’s network and click Connect. The app checks access automatically. First setup requires a USB data cable."))
            }
            StudioField(label: "АДРЕС МОДЕМА", placeholder: "192.168.0.1", text: Binding(get: { model.host }, set: { model.editConnectionHost($0) }))
                .disabled(model.busy || model.terminalActive)
            HStack {
                Button(model.setupPending ? L10n.text("Продолжить установку", "Resume setup") :
                        model.connected ? L10n.text("Добавить компоненты", "Add components") : L10n.text("Подключиться", "Connect"), action: model.beginSetup)
                    .buttonStyle(StudioButtonStyle(prominent: true)).disabled(model.wizardBlock != nil)
                if model.connected {
                    Button(L10n.text("Возможности модема", "Modem capabilities")) { modemSection = .capabilities; page = .modem }.buttonStyle(StudioButtonStyle())
                }
                OperationInfoButton(topic: .preparation)
            }
            if let reason = model.wizardBlock { setupNote(reason, warning: !model.busy) }
            else if !model.preparationError.isEmpty { setupNote(L10n.text(model.preparationError), warning: true) }
            else if !model.connected && !model.connectionReason.isEmpty { setupNote(L10n.text(model.connectionReason), warning: true) }
        }
    }

    private var setupComponents: some View {
        Group {
            if model.setup.route == .newModem { setupNote(L10n.text("Программа нашла модем. Для управления нужно настроить доступ. Установка начнётся только после подтверждения.", "Modem found. Set up access to manage it. Installation starts only after you confirm.")) }
            HStack {
                Button(L10n.text("Полная установка", "Full installation")) { model.setup.select(Set(SetupPlan.Component.options)) }
                    .buttonStyle(StudioButtonStyle(prominent: model.setup.full))
                Button(L10n.text("Выборочная", "Custom")) { model.setup.select([]) }
                    .buttonStyle(StudioButtonStyle(prominent: !model.setup.full))
            }
            VStack(alignment: .leading, spacing: 13) {
                if model.setup.requiresAccess {
                    Label(SetupPlan.Component.access.title + L10n.text(" · обязательно", " · required"), systemImage: "lock.fill")
                        .font(.system(size: 13, weight: .semibold))
                    setupNote(SetupPlan.Component.access.explanation)
                } else {
                    setupNote(L10n.text("SSH уже настроен. Агент и панель обновляются на вкладке «Установка агента».", "SSH is configured. Update the agent and dashboard on the Agent tab."))
                }
                ForEach(SetupPlan.Component.options) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(item.title, isOn: Binding(get: { model.setup.selected.contains(item) }, set: { enabled in
                            var selected = model.setup.selected
                            if enabled { selected.insert(item) } else { selected.remove(item) }
                            model.setup.select(selected)
                        })).toggleStyle(.checkbox).font(.system(size: 13, weight: .semibold))
                        setupNote(item.explanation).padding(.leading, 22)
                    }
                }
            }
            if !model.setup.canReview { setupNote(L10n.text("Выберите хотя бы один компонент.", "Select at least one component.")) }
            HStack {
                setupBack
                Button(L10n.text("Далее", "Next")) { model.setup.review() }
                    .buttonStyle(StudioButtonStyle(prominent: true)).disabled(!model.setup.canReview)
            }
        }.disabled(model.busy)
    }

    private var setupBack: some View {
        Button(L10n.text("Назад", "Back"), action: model.leaveSetup).buttonStyle(StudioButtonStyle()).disabled(model.busy)
    }

    private var setupReview: some View {
        Group {
            Text(model.connection.host + "  ·  " + model.setup.tasks.map(\.title).joined(separator: " + "))
                .font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true)
            if model.setup.requiresAccess {
                HStack(alignment: .top, spacing: 14) {
                    if !model.setupUSBReady {
                        connectionPasswordField(L10n.text("ПАРОЛЬ МОДЕМА", "MODEM PASSWORD"), placeholder: L10n.text("Для штатной панели", "Stock dashboard"), text: $model.webPassword)
                    }
                    connectionPasswordField(L10n.text("ПАРОЛЬ НОВОЙ ПАНЕЛИ", "NEW DASHBOARD PASSWORD"), placeholder: L10n.text("Для входа в веб-панель", "For dashboard sign-in"), text: $model.agentPassword)
                }.disabled(model.busy)
                setupNote(model.setup.route == .resume
                    ? L10n.text("Укажите прежние пароли, если их запросил установщик.", "Use the same passwords if requested by the installer.")
                    : model.setupUSBReady ? L10n.text("Модем доступен по USB. Задайте и сохраните пароль для новой веб-панели.", "Modem found over USB. Choose and save a password for the new dashboard.")
                    : L10n.text("Слева введите пароль штатной панели модема. Справа задайте и сохраните пароль новой веб-панели.", "Enter the original modem admin password on the left. Choose and save a password for the new dashboard on the right."))
                setupNote(L10n.text("Сохраните резервную копию. Подготовка может восстановить настройки из копии и перезагрузить модем. Не отключайте питание и кабель.", "Back up first. Setup may restore settings from a backup and restart the modem. Keep power and USB connected."), warning: true)
            } else {
                setupNote(L10n.text("Программа проверит компоненты перед установкой. Не отключайте питание и сеть.", "Components will be checked before installation. Keep power and the network connected."))
            }
            if let reason = model.wizardInputError { setupNote(reason, warning: true) }
            HStack {
                setupBack
                Button(L10n.text("Установить", "Install"), action: model.startSetup)
                    .buttonStyle(StudioButtonStyle(prominent: true)).disabled(model.wizardInputError != nil)
            }
        }
    }

    private var setupResult: some View {
        Group {
            ForEach(model.setup.tasks) { item in
                let finished = model.setup.completed.contains(item)
                let active = model.setup.current == item
                HStack(spacing: 10) {
                    if finished { Image(systemName: "checkmark.circle.fill").foregroundStyle(StudioStyle.accent) }
                    else if active && model.setup.failure != nil { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(StudioStyle.warning) }
                    else if active { ProgressView().controlSize(.small) }
                    else { Image(systemName: "circle").foregroundStyle(StudioStyle.secondary) }
                    Text(item.title)
                    Spacer()
                    setupNote(finished ? L10n.text("Готово", "Ready") : active ? (model.setup.running ? L10n.text("Установка", "Installing") : L10n.text("Ошибка", "Failed")) : L10n.text("Не начато", "Pending"))
                }
            }
            if let reason = model.setup.failure {
                setupNote(L10n.text(reason), warning: true)
                setupNote(L10n.text("Готовые компоненты остались на модеме. Вернитесь к подключению и выберите только оставшиеся.", "Completed components remain on the modem. Return to the connection step to select the remaining ones."))
            } else if model.setup.running {
                setupNote(L10n.text(model.status))
            } else if model.setup.succeeded {
                setupNote(L10n.text("Проверьте результат в разделе «Возможности модема». Профили настраиваются отдельно в разделе VPN.", "Check Modem capabilities. Configure profiles separately under VPN."))
            }
            if !model.setup.running {
                HStack {
                    Button(model.setup.succeeded ? L10n.text("Готово", "Done") : L10n.text("К подключению", "Back to connection"), action: model.leaveSetup)
                        .buttonStyle(StudioButtonStyle(prominent: true))
                    if model.setup.completed.contains(.access) && model.connected && model.channelSession === model.setupSession {
                        Button(L10n.text("Открыть веб-панель", "Open dashboard")) { model.openModemBrowser(port: 8080) }.buttonStyle(StudioButtonStyle())
                    }
                }.disabled(model.busy)
            }
        }
    }
}
