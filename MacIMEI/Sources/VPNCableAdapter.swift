import Foundation

/// A LAN cable is never "attached" to the guest bridge. That flag is
/// meaningful only when the controller has selected the guest network.
enum VPNCableState: String, Decodable, Sendable {
    case main = "Основная сеть"
    case guest = "Гостевая сеть / VPN"
    case blocked = "Гостевая сеть выбрана. Трафик USB заблокирован до готовности VPN."
    case noPort = "Сетевой порт USB не обнаружен"
    case other = "Порт USB назначен другой сети"
    case unknown = "Не удалось проверить сеть USB"

    static func decode(_ payload: [String: Any]) -> Self {
        struct Reply: Decodable {
            let schema_version: Int
            let network: String
            let port: String?
            let attached: Bool
            let can_enable: Bool
            let reason: String
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let r = try? JSONDecoder().decode(Reply.self, from: data),
              r.schema_version == 1, ["lan", "guest"].contains(r.network),
              ["", "no_port", "other_bridge", "vpn_off", "vpn_wait"].contains(r.reason),
              !r.attached || (r.network == "guest" && r.can_enable),
              r.can_enable == r.reason.isEmpty else { return .unknown }
        if r.reason == "no_port" { return r.port == nil ? .noPort : .unknown }
        guard let port = r.port, ["ecm0", "rndis0", "ncm0", "usb0"].contains(port) else { return .unknown }
        if r.reason == "other_bridge" { return .other }
        if r.network == "lan" { return .main }
        return r.attached ? .guest : .blocked
    }
}
