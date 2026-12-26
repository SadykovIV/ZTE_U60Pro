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
                setupNote(model.cleanSetupPending ? L10n.text("Осталась незавершённая очистка. Подключите тот же модем. Перед продолжением проверьте список и подтвердите очистку.", "Cleanup was interrupted. Connect the same modem. Review the list and confirm cleanup before resuming.") :
                    L10n.text("Прошлая установка не завершилась. Подключите тот же модем. Программа проверит, что уже выполнено.", "Setup was interrupted. Connect the same modem to check what finished."), warning: true)
            } else if model.connected {
                Label(L10n.text("Модем подключён по SSH", "Modem connected over SSH"), systemImage: "checkmark.circle.fill")
                setupNote(L10n.text("Можно добавить компоненты. Доступ и пароль веб-панели сохранятся.", "Add components without replacing access or the dashboard password."))
            } else {
                setupNote(L10n.text("Для нового модема и после сброса подключите USB-кабель с передачей данных и войдите в основную сеть Wi-Fi модема. Нажмите «Подключиться». На этом шаге программа только проверит доступ.", "For a new or reset modem, connect a USB data cable and join the modem’s main Wi-Fi. Click Connect to check access. This step makes no changes."))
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
            if model.setup.route == .newModem {
                Label(model.setupUSBReady ? L10n.text("USB ADB готов", "USB ADB ready") : L10n.text("Найдена панель ZTE", "ZTE panel found"),
                      systemImage: model.setupUSBReady ? "cable.connector" : "wifi")
                setupNote(model.setupUSBReady ? L10n.text("Модем найден по USB. ADB готов. Понадобится только новый пароль для веб-панели Manager.", "Modem found over USB. ADB is ready. You only need a new Manager dashboard password.") : L10n.text("Панель ZTE доступна. USB ADB пока не обнаружен. Подключите кабель для передачи данных. На следующем шаге понадобятся пароль панели ZTE и новый пароль для Manager.", "The ZTE panel is available. USB ADB was not detected. Connect a data cable. Next, enter the ZTE admin password and choose a new Manager password."))
                if !model.setupUSBReady {
                    Button(L10n.text("Повторить проверку USB", "Check USB again")) { model.recheckSetupUSB() }
                        .buttonStyle(StudioButtonStyle()).disabled(model.wizardBlock != nil)
                }
            } else if model.setup.resumingCleanup {
                setupNote(L10n.text("Осталась незавершённая очистка. Подключите тот же модем. Перед продолжением проверьте список и подтвердите очистку.", "Cleanup was interrupted. Connect the same modem. Review the list and confirm cleanup before resuming."), warning: true)
            }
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
                    : L10n.text("Пароль модема указан для входа в штатную панель ZTE. Он может отличаться от пароля Wi-Fi. Пароль новой панели придумайте и сохраните.", "Use the ZTE admin password, which may differ from your Wi-Fi password. Choose and save a separate password for the new dashboard."))
                if model.setup.offersCleanup {
                    Divider()
                    Toggle(model.setup.resumingCleanup ? L10n.text("Подтверждаю продолжение очистки компонентов Manager", "Confirm resuming Manager component cleanup") : L10n.text("После сброса очистить прежние компоненты Manager", "Remove previous Manager components after a reset"),
                           isOn: Binding(get: { model.setup.cleanupConfirmed }, set: { model.setup.confirmCleanup($0) }))
                        .toggleStyle(.checkbox).disabled(model.busy)
                    if model.setup.cleanupConfirmed || model.setup.resumingCleanup {
                        setupNote(L10n.text("Сначала программа сохранит и проверит копию компонентов на компьютере. Старые профили VPN, плитки и настройки этих компонентов будут убраны. Штатные данные ZTE, IMEI и профили SIM/eSIM сохранятся.", "Manager saves and verifies a local component backup first. Previous VPN profiles, display tiles and their settings will be removed. ZTE data, IMEI and SIM/eSIM profiles are kept."), warning: true)
                    } else {
                        setupNote(L10n.text("При первой установке оставьте этот пункт выключенным. Обычная установка сохраняет настройки дополнительных компонентов.", "Leave this off for first setup. Normal installation keeps existing add-on settings."))
                    }
                }
                setupNote(L10n.text("Подготовка может перезагрузить модем. Сохраните копию настроек ZTE. Оставьте питание, Wi-Fi и USB подключёнными.", "Setup may restart the modem. Save a copy of your ZTE settings. Keep power, Wi-Fi and USB connected."), warning: true)
            } else {
                setupNote(L10n.text("Программа проверит компоненты перед установкой. Не отключайте питание и сеть.", "Components will be checked before installation. Keep power and the network connected."))
            }
            if let reason = model.wizardInputError { setupNote(reason, warning: true) }
            HStack {
                setupBack
                Button(model.setup.cleanupConfirmed ? L10n.text("Очистить и установить", "Clean and install") : L10n.text("Установить", "Install"), action: model.startSetup)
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
                    Text(item == .access && model.setup.cleanupConfirmed ? L10n.text("Доступ, резервная копия и очистка компонентов", "Access, component backup and cleanup") : item.title)
                    Spacer()
                    setupNote(finished ? L10n.text("Готово", "Ready") : active ? (model.setup.running ? L10n.text("Установка", "Installing") : L10n.text("Ошибка", "Failed")) : L10n.text("Не начато", "Pending"))
                }
            }
            if model.setup.adbWarning { setupNote(L10n.text("Отключение ADB не подтверждено. Откройте «Дополнительно» и проверьте состояние ADB.", "ADB may still be enabled. Check its status under Advanced."), warning: true) }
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
