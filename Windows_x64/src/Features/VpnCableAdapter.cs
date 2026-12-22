using System.Text.Json;

namespace ZteImeiStudio.Windows.Features;

internal static class VpnCableAdapter
{
    internal const string Unknown = "Не удалось проверить сеть USB";

    internal static string Describe(JsonElement data)
    {
        string? Text(string name) => data.TryGetProperty(name, out var item) && item.ValueKind == JsonValueKind.String ? item.GetString() : null;
        if (data.ValueKind != JsonValueKind.Object || !data.TryGetProperty("schema_version", out var schema)
            || schema.ValueKind != JsonValueKind.Number || !schema.TryGetInt32(out var version) || version != 1
            || !data.TryGetProperty("attached", out var attached) || attached.ValueKind is not (JsonValueKind.True or JsonValueKind.False)
            || !data.TryGetProperty("can_enable", out var ready) || ready.ValueKind is not (JsonValueKind.True or JsonValueKind.False))
            return Unknown;
        var network = Text("network");
        var reason = Text("reason");
        if (network is not ("lan" or "guest") || reason is not ("" or "no_port" or "other_bridge" or "vpn_off" or "vpn_wait")
            || attached.GetBoolean() && (network != "guest" || !ready.GetBoolean()) || ready.GetBoolean() != (reason == "")) return Unknown;
        if (reason == "no_port")
            return !data.TryGetProperty("port", out var port) || port.ValueKind == JsonValueKind.Null ? "Сетевой порт USB не обнаружен" : Unknown;
        if (Text("port") is not ("ecm0" or "rndis0" or "ncm0" or "usb0")) return Unknown;
        if (reason == "other_bridge") return "Порт USB назначен другой сети";
        if (network == "lan") return "Основная сеть";
        return attached.GetBoolean() ? "Гостевая сеть / VPN" : "Гостевая сеть выбрана. Трафик USB заблокирован до готовности VPN.";
    }
}
