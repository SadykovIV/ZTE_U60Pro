import Foundation

/// A plan is an in-memory selection, never an instruction to resume a write at launch.
/// Durable recovery of the base installation belongs to OnboardingEngine.
struct SetupPlan {
    enum Step: Int, CaseIterable { case connection, components, review, result }
    enum Route { case newModem, resume, connected }
    enum Component: String, CaseIterable, Identifiable, Sendable {
        case access, vpn, launcher, russian
        var id: String { rawValue }
        static let options = allCases.filter { $0 != .access }
    }
    private(set) var step: Step = .connection
    private(set) var route: Route = .newModem
    private(set) var selected = Set(Component.options)
    private(set) var completed: [Component] = []
    private(set) var current: Component?
    private(set) var failure: String?
    var adbWarning = false
    private(set) var cleanupConfirmed = false
    private(set) var resumingCleanup = false
    var offersCleanup: Bool { route == .newModem || resumingCleanup }
    mutating func confirmCleanup(_ enabled: Bool) {
        guard step == .review && offersCleanup else { return }
        cleanupConfirmed = enabled
    }
    var requiresAccess: Bool { route != .connected }
    var full: Bool { selected.count == Component.options.count }
    var tasks: [Component] { Component.allCases.filter { $0 == .access ? requiresAccess : selected.contains($0) } }
    var canReview: Bool { step == .components && !tasks.isEmpty }
    var succeeded: Bool { step == .result && failure == nil && !tasks.isEmpty && completed == tasks }
    var running: Bool { current != nil && failure == nil }

    mutating func begin(_ mode: Route, resumingCleanup: Bool = false) {
        guard step == .connection else { return }
        route = mode
        self.resumingCleanup = mode == .resume && resumingCleanup
        if mode != .newModem { selected = [] }
        step = .components
    }
    mutating func select(_ items: Set<Component>) {
        guard step == .components else { return }
        selected = items.subtracting([.access])
    }
    mutating func review() { if canReview { step = .review } }
    mutating func back() {
        if step == .review { cleanupConfirmed = false; step = .components }
        else if !running { self = SetupPlan() }
    }
    mutating func start() {
        guard step == .review, !resumingCleanup || cleanupConfirmed, let first = tasks.first else { return }
        step = .result
        current = first
    }
    mutating func confirm(_ item: Component) {
        guard running, current == item else { return }
        completed.append(item)
        current = tasks.dropFirst(completed.count).first
    }
    mutating func stop(_ message: String) {
        guard running else { return }
        failure = message
    }
    static func validHost(_ host: String) -> Bool {
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        return octets.count == 4 && octets.allSatisfy { part in
            guard let byte = UInt8(part) else { return false }
            return String(byte) == part
        } && host != "0.0.0.0" && host != "255.255.255.255"
    }
}
