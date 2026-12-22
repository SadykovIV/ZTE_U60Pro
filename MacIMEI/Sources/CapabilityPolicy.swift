/// Pure evaluation shared by the interactive survey and offline report.
enum CapabilityPolicy {
    static func assess(_ specification: ResearchSpecification, results: [ResearchProbeResult],
                       profile: String?, continuityLost: Bool = false, bindingComplete: Bool = true,
                       issuesOnly: Bool = false) -> [ResearchFeatureResult] {
        let indexed = Dictionary(grouping: results, by: \.id)
        let visible = specification.features.filter { $0.platforms?.contains("macos") ?? true }
        return visible.map { feature in
            var blocked = false
            var incomplete = !bindingComplete
            var evidence = [ResearchText]()
            if continuityLost {
                evidence.append(.init(ru: "Непрерывность идентификации устройства нарушена",
                                      en: "Device continuity was lost"))
            }
            if !feature.profiles.isEmpty && !feature.profiles.contains(profile ?? "") {
                if let profile {
                    blocked = true
                    evidence.append(.init(ru: "Профиль \(profile) не поддерживается этой операцией программы",
                                          en: "Profile \(profile) is not supported by this application operation"))
                } else {
                    incomplete = true
                    evidence.append(.init(ru: "Нет совпадения с проверенным профилем прошивки",
                                          en: "No matching verified firmware profile"))
                }
            }

            for rule in feature.requirements {
                guard rule.platforms?.contains("macos") ?? true,
                      rule.profiles?.contains(profile ?? "") ?? true else { continue }
                guard let samples = indexed[rule.probe], samples.count == 1, let result = samples.first,
                      result.trusted, let value = result.facts[rule.fact] else {
                    incomplete = true
                    evidence.append(.init(ru: rule.label.ru + ": неизвестно", en: rule.label.en + ": unknown"))
                    continue
                }
                if HardwareCatalog.unknownValues.contains(value.lowercased()) {
                    incomplete = true
                    evidence.append(.init(ru: rule.label.ru + ": не проверялось", en: rule.label.en + ": not assessed"))
                } else if value != rule.equals {
                    blocked = true
                    evidence.append(.init(ru: rule.label.ru + ": не выполнено", en: rule.label.en + ": not met"))
                } else if !issuesOnly {
                    evidence.append(.init(ru: rule.label.ru + ": выполнено", en: rule.label.en + ": met"))
                }
            }
            if !bindingComplete {
                evidence.append(.init(ru: "Не удалось подтвердить устройство и сеанс загрузки. Перед операцией нужна повторная проверка.",
                                      en: "Device or boot identity is incomplete. Check again before proceeding."))
            }
            let state = HardwareCatalog.verdict(interrupted: continuityLost, blocked: blocked, incomplete: incomplete)
            return ResearchFeatureResult(id: feature.id, title: feature.title, state: state,
                                         evidence: evidence, limitations: feature.limitations)
        }
    }
}
