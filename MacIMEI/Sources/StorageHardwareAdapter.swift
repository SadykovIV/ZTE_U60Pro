/// Physical storage geometry is separate from logical data archives.
/// Capturing a modem partition still requires the live producer's layout checks.
enum StorageHardwareAdapter {
    static let files = HardwareCatalog.partitions.map { $0.name + ".bin" }
    static let sizes = Dictionary(uniqueKeysWithValues: HardwareCatalog.partitions.map { ($0.name + ".bin", $0.bytes) })
    static let sources = Dictionary(uniqueKeysWithValues: HardwareCatalog.partitions.map { ($0.name + ".bin", $0.device) })
    static let targets = HardwareCatalog.targets

    static func supportsImage(_ hash: String) -> Bool { HardwareCatalog.storageImages.contains(hash) }
}
