//
//  DiagnosticsService.swift
//  Fibo
//
//  On-device MetricKit subscriber and privacy-safe stage/memory breadcrumbs.
//  Stores only technical stages, memory headroom, and Apple crash/exit metrics locally.
//

import Darwin
import Foundation
#if canImport(MetricKit)
import MetricKit
#endif

final class DiagnosticsService: NSObject, ObservableObject, @unchecked Sendable {
    static let shared = DiagnosticsService()

    struct Breadcrumb: Codable, Identifiable {
        let id: UUID
        let timestamp: Date
        let stage: String
        let detail: String
        let availableMemoryMB: Int
        let modelName: String?

        init(
            id: UUID = UUID(),
            timestamp: Date = Date(),
            stage: String,
            detail: String = "",
            availableMemoryMB: Int,
            modelName: String?
        ) {
            self.id = id
            self.timestamp = timestamp
            self.stage = stage
            self.detail = detail
            self.availableMemoryMB = availableMemoryMB
            self.modelName = modelName
        }
    }

    struct MetricEvent: Codable, Identifiable {
        let id: UUID
        let timestamp: Date
        let kind: String
        let summary: String

        init(id: UUID = UUID(), timestamp: Date = Date(), kind: String, summary: String) {
            self.id = id
            self.timestamp = timestamp
            self.kind = kind
            self.summary = summary
        }
    }

    private struct Keys {
        let prefix: String
        init(build: String) { prefix = "fibo.diagnostics.v2.\(build)." }
        var breadcrumbs: String { prefix + "breadcrumbs" }
        var metricEvents: String { prefix + "events" }
        var generations: String { prefix + "generations" }
        var sessionActive: String { prefix + "sessionActive" }
        var lastStage: String { prefix + "lastStage" }
        var lastMemoryMB: String { prefix + "lastMemoryMB" }
        var lastModel: String { prefix + "lastModel" }
        var lastTimestamp: String { prefix + "lastTimestamp" }
    }

    enum Outcome: String, Codable { case success, failure, cancelled }

    struct Generation: Codable {
        let timestamp: Date
        let model: String
        let outcome: Outcome
        let milliseconds: Int
        let startMB: Int
        let peakMB: Int
        let endMB: Int
        let errorType: String?
    }

    // Only the generation task samples this attempt, including inside the gate.
    final class Attempt: @unchecked Sendable {
        fileprivate let start = ContinuousClock.now
        fileprivate let model: String
        fileprivate let startMB = DiagnosticsService.footprintMB()
        fileprivate let revision: UUID
        private let lock = NSLock()
        private var peak = 0
        private var nextSample = ContinuousClock.now

        fileprivate init(model: String, revision: UUID) {
            self.model = model
            self.revision = revision
        }

        func sampleMemory() {
            lock.withLock {
                let now = ContinuousClock.now
                guard now >= nextSample else { return }
                peak = max(peak, DiagnosticsService.footprintMB())
                nextSample = now.advanced(by: .milliseconds(100))
            }
        }

        var sampledPeakMB: Int { max(startMB, peakMB) }

        fileprivate var peakMB: Int { lock.withLock { peak } }
    }

    private static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }

    private let keys: Keys
    let build: String
    private var revision = UUID()
    private let maxGenerations = 100
    @Published private(set) var generationCount = 0
    @Published private(set) var confirmedCrashCount = 0

    func beginGeneration(modelPath: String) -> Attempt {
        let attempt = Attempt(model: Self.displayModelName(for: modelPath) ?? "none",
                              revision: lock.withLock { revision })
        recordBreadcrumb("generating-start", modelPath: modelPath)
        return attempt
    }

    func finishGeneration(_ attempt: Attempt, outcome: Outcome, errorType: String? = nil) {
        let duration = attempt.start.duration(to: .now).components
        let end = Self.footprintMB()
        let record = Generation(timestamp: Date(), model: attempt.model, outcome: outcome,
            milliseconds: Int(duration.seconds * 1000 + duration.attoseconds / 1_000_000_000_000_000),
            startMB: attempt.startMB, peakMB: max(attempt.startMB, attempt.peakMB, end),
            endMB: end, errorType: errorType)
        let saved = lock.withLock {
            guard revision == attempt.revision else { return false }
            var records = loadGenerationsLocked()
            records.append(record)
            defaults.set(try? JSONEncoder().encode(records.suffix(maxGenerations)), forKey: keys.generations)
            return true
        }
        guard saved else { return }
        recordBreadcrumb("generating-end", detail: outcome.rawValue, modelPath: attempt.model)
        refreshSummary()
    }

    private func loadGenerationsLocked() -> [Generation] {
        guard let data = defaults.data(forKey: keys.generations) else { return [] }
        return (try? JSONDecoder().decode([Generation].self, from: data)) ?? []
    }

    func generations() -> [Generation] { lock.withLock { loadGenerationsLocked() } }

    private let lock = NSLock()
    private let defaults: UserDefaults
    private var started = false
    private let maxBreadcrumbs = 30
    private let maxEvents = 20

    @Published private(set) var lastUnexpectedTermination: String?
    @Published private(set) var recentEventsCount: Int = 0

    init(defaults: UserDefaults = .standard, build: String = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?") {
        self.build = build
        self.keys = Keys(build: build)
        self.defaults = defaults
        super.init()
        updateSummary()
    }

    private func refreshSummary() {
        DispatchQueue.main.async { self.updateSummary() }
    }

    private func updateSummary() {
        let events = self.events()
        recentEventsCount = events.count
        confirmedCrashCount = events.filter { $0.kind == "metrickit-crash" }.count
        lastUnexpectedTermination = events.last { $0.kind == "suspected-unexpected-exit" }?.summary
        generationCount = generations().count
    }

    func start(subscribeToMetricKit: Bool = true) {
        let shouldStart: Bool = lock.withLock {
            guard !started else { return false }
            started = true
            return true
        }
        guard shouldStart else { return }
        detectPreviousUncleanExit()
        recordBreadcrumb("app-launch")
        #if canImport(MetricKit)
        if subscribeToMetricKit {
            MXMetricManager.shared.add(self)
        }
        #endif
    }

    static func availableMemoryMB() -> Int {
        Int(os_proc_available_memory() / (1024 * 1024))
    }

    static func deviceModelIdentifier() -> String {
        var sysinfo = utsname()
        uname(&sysinfo)
        return withUnsafePointer(to: &sysinfo.machine) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(_SYS_NAMELEN)) {
                String(cString: $0)
            }
        }
    }

    static func displayModelName(for path: String?) -> String? {
        guard let trimmed = path?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        let last = URL(fileURLWithPath: trimmed).lastPathComponent
        return (last.isEmpty || last == "/") ? nil : last
    }

    func recordBreadcrumb(_ stage: String, detail: String = "", modelPath: String? = nil) {
        let availMB = Self.availableMemoryMB()
        let activePath = modelPath ?? UserDefaults.standard.string(forKey: "localModelPath")
        let modelName = Self.displayModelName(for: activePath)
        let now = Date()
        let crumb = Breadcrumb(
            timestamp: now,
            stage: stage,
            detail: String(detail.prefix(120)),
            availableMemoryMB: availMB,
            modelName: modelName
        )

        lock.withLock {
            var list = loadBreadcrumbsLocked()
            list.append(crumb)
            if list.count > maxBreadcrumbs {
                list.removeFirst(list.count - maxBreadcrumbs)
            }
            saveBreadcrumbsLocked(list)

            // Background work and a launch without a foreground scene are not evidence of a crash.
            if stage == "active" || stage == "background" || stage == "app-launch" || stage == "terminated" {
                defaults.set(stage == "active", forKey: keys.sessionActive)
            }
            defaults.set(stage, forKey: keys.lastStage)
            defaults.set(availMB, forKey: keys.lastMemoryMB)
            defaults.set(modelName, forKey: keys.lastModel)
            defaults.set(now.timeIntervalSince1970, forKey: keys.lastTimestamp)
        }
    }

    func recordEvent(kind: String, summary: String, sourceBuild: String? = nil) {
        let event = MetricEvent(kind: kind, summary: String(summary.prefix(1_200)))
        let target = sourceBuild.map { Keys(build: $0) } ?? keys
        lock.withLock {
            var events = loadEventsLocked(for: target)
            events.append(event)
            if events.count > maxEvents {
                events.removeFirst(events.count - maxEvents)
            }
            defaults.set(try? JSONEncoder().encode(events), forKey: target.metricEvents)
        }
        if target.prefix == keys.prefix { refreshSummary() }
    }

    func breadcrumbs() -> [Breadcrumb] {
        lock.withLock { loadBreadcrumbsLocked() }
    }

    func events() -> [MetricEvent] {
        lock.withLock { loadEventsLocked(for: keys) }
    }

    func clear() {
        lock.withLock {
            revision = UUID()
            for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("fibo.diagnostics.") {
                defaults.removeObject(forKey: key)
            }
        }
        refreshSummary()
    }

    func formattedReport() -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        let device = Self.deviceModelIdentifier()
        let availMB = Self.availableMemoryMB()
        let modelName = Self.displayModelName(for: Configuration.LocalModel.path) ?? "none"
        let recordedEvents = events()
        let recordedBreadcrumbs = breadcrumbs()

        var lines: [String] = [
            "Fibo Diagnostics Report",
            "Generated: \(ISO8601DateFormatter().string(from: Date()))",
            "App: \(version) (\(build)) | Device: \(device) | OS: \(osVersion)",
            "App memory headroom now: \(availMB) MB | Selected model: \(modelName)",
            "",
        ]

        let records = generations()
        let successes = records.filter { $0.outcome == .success }.count
        let failures = records.filter { $0.outcome == .failure }.count
        let crashes = recordedEvents.filter { $0.kind == "metrickit-crash" }.count
        let suspected = recordedEvents.filter { $0.kind == "suspected-unexpected-exit" }.count
        lines.append("Confirmed crashes (MetricKit): \(crashes) | Suspected interruptions: \(suspected)")
        lines.append("Recent model calls (\(records.count)): successful=\(successes) failed=\(failures) cancelled=\(records.count - successes - failures)")
        let formatter = ISO8601DateFormatter()
        for call in records.reversed() {
            let error = call.errorType.map { " error=\($0)" } ?? ""
            lines.append("[\(formatter.string(from: call.timestamp))] \(call.model) \(call.outcome.rawValue) \(call.milliseconds)ms footprintMB(start/sampledPeak/end)=\(call.startMB)/\(call.peakMB)/\(call.endMB)\(error)")
        }
        lines.append("")
        if recordedEvents.isEmpty {
            lines.append("MetricKit / Exit Events: none recorded yet.")
        } else {
            lines.append("MetricKit / Exit Events (\(recordedEvents.count)):")
            let iso = ISO8601DateFormatter()
            for event in recordedEvents.reversed() {
                lines.append("[\(iso.string(from: event.timestamp))] \(event.kind): \(event.summary)")
            }
        }

        lines.append("")
        if recordedBreadcrumbs.isEmpty {
            lines.append("Recent Stage Breadcrumbs: none")
        } else {
            lines.append("Recent Stage Breadcrumbs (\(recordedBreadcrumbs.count)):")
            let iso = ISO8601DateFormatter()
            for crumb in recordedBreadcrumbs {
                let modelPart = crumb.modelName.map { " | model=\($0)" } ?? ""
                let detailPart = crumb.detail.isEmpty ? "" : " | \(crumb.detail)"
                lines.append("[\(iso.string(from: crumb.timestamp))] \(crumb.stage) | headroom=\(crumb.availableMemoryMB)MB\(modelPart)\(detailPart)")
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Private

    private func detectPreviousUncleanExit() {
        let note: String? = lock.withLock {
            guard defaults.bool(forKey: keys.sessionActive),
                  let lastStage = defaults.string(forKey: keys.lastStage),
                  lastStage != "background"
            else { return nil }
            let mem = defaults.integer(forKey: keys.lastMemoryMB)
            let model = defaults.string(forKey: keys.lastModel) ?? "none"
            let ts = defaults.double(forKey: keys.lastTimestamp)
            let when = ts > 0 ? ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: ts)) : "unknown"
            return "Possible interruption (cause unknown). Last stage '\(lastStage)' (headroom=\(mem)MB, model=\(model), at \(when))."
        }
        if let note {
            recordEvent(kind: "suspected-unexpected-exit", summary: note)
        }
    }

    private func loadBreadcrumbsLocked() -> [Breadcrumb] {
        guard let data = defaults.data(forKey: keys.breadcrumbs),
              let decoded = try? JSONDecoder().decode([Breadcrumb].self, from: data)
        else { return [] }
        return decoded
    }

    private func saveBreadcrumbsLocked(_ items: [Breadcrumb]) {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: keys.breadcrumbs)
        }
    }

    private func loadEventsLocked(for keys: Keys) -> [MetricEvent] {
        guard let data = defaults.data(forKey: keys.metricEvents),
              let decoded = try? JSONDecoder().decode([MetricEvent].self, from: data)
        else { return [] }
        return decoded
    }

}

#if canImport(MetricKit)
extension DiagnosticsService: MXMetricManagerSubscriber {
    func didReceive(_ payloads: [MXMetricPayload]) {
        for payload in payloads {
            var parts: [String] = []
            if let exits = payload.applicationExitMetrics {
                let fg = exits.foregroundExitData
                let bg = exits.backgroundExitData
                let fgMem = fg.cumulativeMemoryResourceLimitExitCount
                let fgAbnormal = fg.cumulativeAbnormalExitCount
                let fgWatchdog = fg.cumulativeAppWatchdogExitCount
                let bgLimit = bg.cumulativeMemoryResourceLimitExitCount
                let bgPressure = bg.cumulativeMemoryPressureExitCount
                if fgMem + fgAbnormal + fgWatchdog + bgLimit + bgPressure > 0 {
                    parts.append("fgMemLimit=\(fgMem), fgAbnormal=\(fgAbnormal), fgWatchdog=\(fgWatchdog), bgMemLimit=\(bgLimit), bgPressure=\(bgPressure)")
                }
            }
            if let mem = payload.memoryMetrics {
                let peakMB = Int(mem.peakMemoryUsage.converted(to: .megabytes).value)
                parts.append("peakRAM=\(peakMB)MB")
            }
            if !parts.isEmpty {
                let source = payload.includesMultipleApplicationVersions ? "mixed" : payload.metaData?.applicationBuildVersion ?? "unknown"
                recordEvent(kind: "metrickit-metrics", summary: parts.joined(separator: " | "), sourceBuild: source)
            }
        }
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            for crash in payload.crashDiagnostics ?? [] {
                let reason = crash.terminationReason ?? "unknown"
                let signal = crash.signal.map(String.init) ?? "?"
                let exc = crash.exceptionType.map(String.init) ?? "?"
                let code = crash.exceptionCode.map(String.init) ?? "?"
                let tree = String(data: crash.callStackTree.jsonRepresentation(), encoding: .utf8) ?? ""
                let summary = "reason=\(reason) sig=\(signal) type=\(exc) code=\(code) stack=\(tree.prefix(700))"
                recordEvent(kind: "metrickit-crash", summary: summary, sourceBuild: crash.metaData.applicationBuildVersion)
            }
            for hang in payload.hangDiagnostics ?? [] {
                let dur = Int(hang.hangDuration.converted(to: .milliseconds).value)
                recordEvent(kind: "metrickit-hang", summary: "duration=\(dur)ms", sourceBuild: hang.metaData.applicationBuildVersion)
            }
            for cpu in payload.cpuExceptionDiagnostics ?? [] {
                let total = Int(cpu.totalCPUTime.converted(to: .seconds).value)
                recordEvent(kind: "metrickit-cpu", summary: "totalCPU=\(total)s", sourceBuild: cpu.metaData.applicationBuildVersion)
            }
        }
    }
}
#endif
