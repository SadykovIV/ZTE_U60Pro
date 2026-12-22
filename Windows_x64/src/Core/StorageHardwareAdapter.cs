using ZteImeiStudio.Windows.Research;

namespace ZteImeiStudio.Windows.Core;

internal static class StorageHardwareAdapter
{
    internal static bool SupportsImage(string hash) => HardwareCatalog.StorageImages.Contains(hash, StringComparer.Ordinal);
    internal static readonly string[] Targets = HardwareCatalog.Targets;
    internal static readonly (string Name,string Mode,string Argument,string Source,long? ExactSize)[] Partitions =
        HardwareCatalog.Partitions.Select(p => (p.Name + ".bin", "partition", p.Name, p.Device, (long?)p.Bytes)).ToArray();
}
