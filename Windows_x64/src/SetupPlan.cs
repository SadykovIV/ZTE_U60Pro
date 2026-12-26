namespace ZteImeiStudio.Windows;

// A plan is never persisted. Only the original onboarding journal can resume a base installation.
internal sealed class SetupPlan
{
    internal enum Page { Connection, Components, Review, Result }
    internal enum Route { NewModem, Resume, Connected }
    internal static readonly ModemOperation[] Options =
        [ModemOperation.InstallVpn, ModemOperation.InstallLauncher, ModemOperation.InstallLocalization];
    private readonly HashSet<ModemOperation> _selected = [];
    internal Page Step { get; private set; }
    internal Route Mode { get; private set; }
    internal bool AdbWarning { get; set; }
    internal bool CleanupConfirmed { get; private set; }
    internal bool ResumingCleanup { get; private set; }
    internal bool OffersCleanup => Mode == Route.NewModem || ResumingCleanup;
    internal void ConfirmCleanup(bool enabled)
    {
        if (Step == Page.Review && OffersCleanup) CleanupConfirmed = enabled;
    }
    internal bool RequiresAccess => Mode != Route.Connected;
    internal bool Full => _selected.Count == Options.Length;
    internal bool Selected(ModemOperation item) => _selected.Contains(item);
    internal IEnumerable<ModemOperation> Tasks =>
        (RequiresAccess ? new[] { ModemOperation.PrepareSsh } : Array.Empty<ModemOperation>()).Concat(Options.Where(Selected));
    internal int Completed { get; private set; }
    internal string? Error { get; private set; }
    internal bool Running => Step == Page.Result && Error is null && Completed < Tasks.Count();
    internal bool CanReview => Step == Page.Components && Tasks.Any();
    internal void Begin(Route route, bool resumingCleanup = false)
    {
        if (Step != Page.Connection) return;
        Mode = route;
        ResumingCleanup = route == Route.Resume && resumingCleanup;
        Step = Page.Components;
        SelectAll(route == Route.NewModem);
    }
    internal void SelectAll(bool full)
    {
        if (Step != Page.Components) return;
        _selected.Clear();
        if (full) _selected.UnionWith(Options);
    }
    internal void Select(ModemOperation op, bool enabled)
    {
        if (Step != Page.Components || !Options.Contains(op)) return;
        if (enabled) _selected.Add(op); else _selected.Remove(op);
    }
    internal void Review() { if (CanReview) Step = Page.Review; }
    internal void Back() { if (Step == Page.Review) { CleanupConfirmed = false; Step = Page.Components; } }
    internal void Start() { if (Step == Page.Review && Tasks.Any() && (!ResumingCleanup || CleanupConfirmed)) Step = Page.Result; }
    internal void Confirm(ModemOperation item)
    {
        if (Running && Tasks.ElementAt(Completed) == item) Completed++;
    }
    internal void Stop(string reason) { if (Running) Error = reason; }
}
