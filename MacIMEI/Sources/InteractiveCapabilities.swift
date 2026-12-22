import Foundation

/// Only short, fixed results reach the capability list. No EID, ICCID, profile
/// data, restore plan or permission to write is retained in this view.
struct CardReadiness: Sendable {
    enum Finding: Sendable {
        case unchecked, ordinary, empty, readable, download, restricted, busy, route, failed

        var verdict: (String, ResearchText) {
            switch self {
            case .unchecked: return ("needs_check", .init(ru: "Нажмите «Проверить SIM и eSIM», чтобы прочитать обе карты.", en: "Click Check SIM and eSIM to read both slots."))
            case .ordinary: return ("blocked", .init(ru: "Обнаружена обычная SIM. Управление профилями eSIM недоступно.", en: "Ordinary SIM detected. eSIM profile management is unavailable."))
            case .empty: return ("blocked", .init(ru: "Слот пуст. Для управления профилями нужна совместимая eUICC.", en: "The slot is empty. A compatible eUICC is required."))
            case .readable: return ("prerequisites_met", .init(ru: "Карта eUICC подтвердила доступ к списку профилей.", en: "The eUICC returned the profile list."))
            case .download: return ("prerequisites_met", .init(ru: "Карта eUICC поддерживает загрузку профилей. Для установки понадобится код оператора.", en: "The eUICC offers profile downloads. Installation requires a carrier code."))
            case .restricted: return ("blocked", .init(ru: "Профили eUICC читаются, но загрузка своего профиля недоступна.", en: "The eUICC profile list is readable, but custom downloads are unavailable."))
            case .busy: return ("unknown", .init(ru: "Карта занята. Завершите другую операцию с SIM и повторите проверку.", en: "Card busy. Finish the other SIM operation and check again."))
            case .route: return ("unknown", .init(ru: "Модем не открыл этот слот. Проверьте доступность карты в настройках модема.", en: "The modem could not open this slot. Check the card in the modem settings."))
            case .failed: return ("unknown", .init(ru: "Не удалось проверить карту. Повторите чтение в разделе eSIM и проверьте журнал.", en: "Card check failed. Retry in eSIM and check the log."))
            }
        }

        static func read(_ item: EsimDiscoveredTarget) -> Self {
            guard (try? item.validate()) != nil, item.card.cleanupConfirmed else { return .failed }
            if item.confirmed {
                if item.target == .removable { return .readable }
                return item.operations.contains("download") && item.snapshot?.writeReady == true ? .download : .restricted
            }
            if item.card.kind == "ordinary_sim" { return .ordinary }
            if item.conclusivelyRead { return .empty }
            switch item.card.reason {
            case "busy": return .busy
            case "route_unavailable", "not_ready", "open_rejected": return .route
            default: return .failed
            }
        }
    }

    let checkedAt: Date
    let removable: Finding
    let internalCard: Finding

    init(_ targets: [EsimDiscoveredTarget]) {
        checkedAt = Date()
        guard targets.count == 2, let first = targets.first(where: { $0.target == .removable }),
              let second = targets.first(where: { $0.target == .internalCard }) else {
            removable = .failed; internalCard = .failed; return
        }
        removable = .read(first)
        internalCard = .read(second)
    }
}

struct RestoreReadiness {
    enum Environment { case live, ram, unknown }
    let environment: Environment
    let matchingImage: Bool?

    // Mirror the first gate of SystemBackups/device.sh. A RAM root alone
    // cannot verify an image, free eMMC, or grant permission to restore.
    static let rootCheck = """
    LC_ALL=C awk '$5=="/" {n++; for(i=7;i<NF;i++) if($i=="-"){fs=$(i+1); break}}
    END {if(n!=1 || fs=="") exit 1; print (fs=="tmpfs" || fs=="ramfs" || fs=="rootfs") ? "ram" : "live"}' /proc/self/mountinfo
    """
    static func inspect(session: DiagnosticSession, root: URL) throws -> Self {
        let reply = try? session.run(rootCheck, timeout: 5)
        let environment: Environment
        switch reply?.status == 0 ? reply?.stdout : nil {
        case Data("ram\n".utf8): environment = .ram
        case Data("live\n".utf8): environment = .live
        default: environment = .unknown
        }
        var matched: Bool?
        if let cid = session.readProof.cid, let items = try? SystemBackups.list(root: root) {
            matched = items.contains { $0.inventory.cid == cid }
        }
        return Self(environment: environment, matchingImage: matched)
    }

    func apply(_ row: ResearchFeatureResult) -> ResearchFeatureResult {
        var evidence: [ResearchText] = []
        if environment == .live {
            evidence.append(.init(ru: "Работает обычная прошивка. Для восстановления нужна отдельная среда в RAM.",
                                  en: "Normal firmware is running. Full restore requires a separate RAM recovery environment."))
        } else if environment == .unknown {
            evidence.append(.init(ru: "Не удалось определить среду загрузки.", en: "Could not identify the boot environment."))
        }
        switch matchingImage {
        case false: evidence.append(.init(ru: "На Mac нет доступного полного образа этого модема. Создайте или импортируйте образ в разделе резервных копий.",
                                          en: "No local full image for this modem. Create or import one in Backups."))
        case true: evidence.append(.init(ru: "Найден образ этого модема. Сверьте его целостность и разметку в разделе резервных копий.",
                                         en: "A matching image was found. Verify its integrity and layout in Backups."))
        case nil: evidence.append(.init(ru: "Не удалось сопоставить образ с модемом.", en: "Could not match an image to this modem."))
        }
        let state = environment == .live || matchingImage == false ? "blocked" :
            environment == .unknown || matchingImage == nil ? "unknown" : "needs_check"
        return .init(id: row.id, title: row.title, state: state, evidence: evidence,
                     limitations: .init(ru: "«Проверить восстановление» отдельно проверяет образ, разметку, доступ к накопителю и остановку модемной части. Эта проверка ничего не записывает в разделы.",
                                        en: "Check restore separately verifies the image, disk layout, storage access and modem shutdown. This check does not write partitions."))
    }
}

extension ModemCapabilities {
    func resolvingRestore(_ check: RestoreReadiness) -> Self {
        .init(checkedAt: checkedAt, profile: profile, bindingComplete: bindingComplete, partial: partial,
              features: features.map { $0.id == "full-restore" && $0.state == "needs_check" ? check.apply($0) : $0 })
    }

    func showingCards(_ cards: CardReadiness?) -> Self {
        let rows = features.map { row -> ResearchFeatureResult in
            guard bindingComplete, row.state == "needs_check", ["physical-euicc", "native-esim"].contains(row.id) else { return row }
            let native = row.id == "native-esim"
            let result = (native ? cards?.internalCard : cards?.removable) ?? .unchecked
            let (state, reason) = result.verdict
            return .init(id: row.id, title: native ? .init(ru: "Загрузка профиля по QR-коду на eUICC в слоте 2", en: "QR profile download on the eUICC in slot 2") : .init(ru: "Профили eUICC в слоте 1", en: "eUICC profiles in slot 1"),
                         state: state, evidence: [reason], limitations: .init(ru: "Проверка читает данные карт без загрузки профилей и переключения сети. Перед изменениями программа проверит карту заново.", en: "This check reads cards without downloading profiles or switching the network. The app checks again before changes."))
        }
        return .init(checkedAt: checkedAt, profile: profile, bindingComplete: bindingComplete, partial: partial, features: rows)
    }
}
