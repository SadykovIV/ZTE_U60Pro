using ZteImeiStudio.Windows.Esim;
using ZteImeiStudio.Windows.Research;

namespace ZteImeiStudio.Windows;

// A scoped presentation result, never an authorization or a profile inventory.
internal sealed record CardReadiness(DateTimeOffset CheckedAt, CardReadiness.Finding Removable, CardReadiness.Finding Internal)
{
    internal enum Finding { Unchecked, Ordinary, Empty, Readable, Download, Restricted, Busy, Route, Failed }

    private static (string State, ResearchText Reason) Verdict(Finding finding) => finding switch
    {
        Finding.Unchecked => ("needs_check", new ResearchText("Нажмите «Проверить SIM и eSIM», чтобы прочитать обе карты.", "Click Check SIM and eSIM to read both slots.")),
        Finding.Ordinary => ("blocked", new ResearchText("Обнаружена обычная SIM. Управление профилями eSIM недоступно.", "Ordinary SIM detected. eSIM profile management is unavailable.")),
        Finding.Empty => ("blocked", new ResearchText("Слот пуст. Для управления профилями нужна совместимая eUICC.", "The slot is empty. A compatible eUICC is required.")),
        Finding.Readable => ("prerequisites_met", new ResearchText("Карта eUICC подтвердила доступ к списку профилей.", "The eUICC returned the profile list.")),
        Finding.Download => ("prerequisites_met", new ResearchText("Карта eUICC поддерживает загрузку профилей. Для установки понадобится код оператора.", "The eUICC offers profile downloads. Installation requires a carrier code.")),
        Finding.Restricted => ("blocked", new ResearchText("Профили eUICC читаются, но загрузка своего профиля недоступна.", "The eUICC profile list is readable, but custom downloads are unavailable.")),
        Finding.Busy => ("unknown", new ResearchText("Карта занята. Завершите другую операцию с SIM и повторите проверку.", "Card busy. Finish the other SIM operation and check again.")),
        Finding.Route => ("unknown", new ResearchText("Модем не открыл этот слот. Проверьте доступность карты в настройках модема.", "The modem could not open this slot. Check the card in the modem settings.")),
        _ => ("unknown", new ResearchText("Не удалось проверить карту. Повторите чтение в разделе eSIM и проверьте журнал.", "Card check failed. Retry in eSIM and check the log."))
    };

    private static Finding Read(EsimDiscoveredTarget slot)
    {
        if (!slot.Card.CleanupConfirmed) return Finding.Failed;
        try
        {
            EsimValidation.Operations(slot.Operations, slot.Confirmed);
            if (slot.Confirmed)
            {
                if (slot.Error != null || slot.Snapshot!.Target != slot.Target) return Finding.Failed;
                EsimValidation.Snapshot(slot.Snapshot);
                if (slot.Target == EsimTargets.Removable) return Finding.Readable;
                return slot.Operations.Contains("download") ? Finding.Download : Finding.Restricted;
            }
        }
        catch (EsimException) { return Finding.Failed; }
        if (slot.Snapshot != null || slot.Error != null && slot.Card.Kind == "ordinary_sim") return Finding.Failed;
        if (slot.Card.Kind == "ordinary_sim") return Finding.Ordinary;
        if (slot.ConclusivelyRead) return Finding.Empty;
        return slot.Card.Reason switch
        {
            "busy" => Finding.Busy,
            "route_unavailable" or "not_ready" or "open_rejected" => Finding.Route,
            _ => Finding.Failed
        };
    }

    public static CardReadiness Failure() => new(DateTimeOffset.Now, Finding.Failed, Finding.Failed);

    public static CardReadiness FromDiscovery(EsimResult result)
    {
        if (!result.Ok || result.Changed || result.NotificationsPending || result.Complete == null ||
            result.ComponentError != null || result.Targets is not { Count: 2 } slots) return Failure();
        var first = slots.FirstOrDefault(x => x.Target == EsimTargets.Removable);
        var second = slots.FirstOrDefault(x => x.Target == EsimTargets.Internal);
        if (first == null || second == null || result.Complete == true && slots.Any(x => !x.ConclusivelyRead)) return Failure();
        return new(DateTimeOffset.Now, Read(first), Read(second));
    }

    public static bool Applies(ResearchFeatureResult row) =>
        row.State == "needs_check" && row.Id is "physical-euicc" or "native-esim";

    public static ModemCapabilities Present(ModemCapabilities survey, CardReadiness? read)
    {
        if (!survey.BindingComplete) return survey;
        return survey with { Features = survey.Features.Select(row =>
        {
            if (!Applies(row)) return row;
            var native = row.Id == "native-esim";
            var (state, reason) = Verdict((native ? read?.Internal : read?.Removable) ?? Finding.Unchecked);
            return new ResearchFeatureResult(row.Id, native ? new ResearchText("Загрузка профиля по QR-коду на eUICC в слоте 2", "QR profile download on the eUICC in slot 2") : new ResearchText("Профили eUICC в слоте 1", "eUICC profiles in slot 1"),
                state, [reason], new ResearchText("Проверка читает данные карт без загрузки профилей и переключения сети. Перед изменениями программа проверит карту заново.", "This check reads cards without downloading profiles or switching the network. The app checks again before changes."));
        }).ToArray() };
    }
}
