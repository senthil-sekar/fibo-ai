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

    private enum Keys {
        static let breadcrumbs = "fibo.diagnostics.breadcrumbs.v1"
        static let metricEvents = "fibo.diagnostics.events.v1"
        static let sessionActive = "fibo.diagnostics.sessionActive.v1"
        static let lastStage = "fibo.diagnostics.lastStage.v1"
        static let lastMemoryMB = "fibo.diagnostics.lastMemoryMB.v1"
        static let lastModel = "fibo.diagnostics.lastModel.v1"
        static let lastTimestamp = "fibo.diagnostics.lastTimestamp.v1"
    }

    private let lock = NSLock()
    private let defaults: UserDefaults
    private var started = false
    private let maxBreadcrumbs = 30
    private let maxEvents = 20

    @Published private(set) var lastUnexpectedTermination: String?
    @Published private(set) var recentEventsCount: Int = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init()
        let events = loadEvents()
        recentEventsCount = events.count
    }

    func start(subscribeToMetricKit: Bool = true) {
        let shouldSubscribe: Bool = lock.withLock {
            guard !started else { return false }
            started = true
            return subscribeToMetricKit
        }
        detectPreviousUncleanExit()
        recordBreadcrumb("app-launch")
        #if canImport(MetricKit)
        if shouldSubscribe {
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

            defaults.set(stage != "background", forKey: Keys.sessionActive)
            defaults.set(stage, forKey: Keys.lastStage)
            defaults.set(availMB, forKey: Keys.lastMemoryMB)
            defaults.set(modelName, forKey: Keys.lastModel)
            defaults.set(now.timeIntervalSince1970, forKey: Keys.lastTimestamp)
        }
    }

    func recordEvent(kind: String, summary: String) {
        let event = MetricEvent(kind: kind, summary: String(summary.prefix(1_200)))
        let count: Int = lock.withLock {
            var events = loadEventsLocked()
            events.append(event)
            if events.count > maxEvents {
                events.removeFirst(events.count - maxEvents)
            }
            saveEventsLocked(events)
            return events.count
        }
        DispatchQueue.main.async {
            self.recentEventsCount = count
            if kind == "unexpected-exit" {
                self.lastUnexpectedTermination = event.summary
            }
        }
    }

    func breadcrumbs() -> [Breadcrumb] {
        lock.withLock { loadBreadcrumbsLocked() }
    }

    func events() -> [MetricEvent] {
        lock.withLock { loadEventsLocked() }
    }

    func clear() {
        lock.withLock {
            defaults.removeObject(forKey: Keys.breadcrumbs)
            defaults.removeObject(forKey: Keys.metricEvents)
        }
        DispatchQueue.main.async {
            self.recentEventsCount = 0
            self.lastUnexpectedTermination = nil
        }
    }

    func formattedReport() -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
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
            "Available RAM now: \(availMB) MB | Selected model: \(modelName)",
            "",
        ]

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
                lines.append("[\(iso.string(from: crumb.timestamp))] \(crumb.stage) | freeRAM=\(crumb.availableMemoryMB)MB\(modelPart)\(detailPart)")
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Private

    private func detectPreviousUncleanExit() {
        let note: String? = lock.withLock {
            guard defaults.bool(forKey: Keys.sessionActive),
                  let lastStage = defaults.string(forKey: Keys.lastStage),
                  lastStage != "background"
            else { return nil }
            let mem = defaults.integer(forKey: Keys.lastMemoryMB)
            let model = defaults.string(forKey: Keys.lastModel) ?? "none"
            let ts = defaults.double(forKey: Keys.lastTimestamp)
            let when = ts > 0 ? ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: ts)) : "unknown"
            return "Previous session ended unexpectedly at stage '\(lastStage)' (freeRAM=\(mem)MB, model=\(model), at \(when))."
        }
        if let note {
            recordEvent(kind: "unexpected-exit", summary: note)
        }
    }

    private func loadBreadcrumbsLocked() -> [Breadcrumb] {
        guard let data = defaults.data(forKey: Keys.breadcrumbs),
              let decoded = try? JSONDecoder().decode([Breadcrumb].self, from: data)
        else { return [] }
        return decoded
    }

    private func saveBreadcrumbsLocked(_ items: [Breadcrumb]) {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: Keys.breadcrumbs)
        }
    }

    private func loadEvents() -> [MetricEvent] {
        lock.withLock { loadEventsLocked() }
    }

    private func loadEventsLocked() -> [MetricEvent] {
        guard let data = defaults.data(forKey: Keys.metricEvents),
              let decoded = try? JSONDecoder().decode([MetricEvent].self, from: data)
        else { return [] }
        return decoded
    }

    private func saveEventsLocked(_ items: [MetricEvent]) {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: Keys.metricEvents)
        }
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
                let bgMem = bg.cumulativeMemoryResourceLimitExitCount + bg.cumulativeMemoryPressureExitCount
                if fgMem + fgAbnormal + fgWatchdog + bgMem > 0 {
                    parts.append("fgMemLimit=\(fgMem), fgAbnormal=\(fgAbnormal), fgWatchdog=\(fgWatchdog), bgMem=\(bgMem)")
                }
            }
            if let mem = payload.memoryMetrics {
                let peakMB = Int(mem.peakMemoryUsage.converted(to: .megabytes).value)
                parts.append("peakRAM=\(peakMB)MB")
            }
            if !parts.isEmpty {
                recordEvent(kind: "metrickit-metrics", summary: parts.joined(separator: " | "))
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
                recordEvent(kind: "metrickit-crash", summary: summary)
            }
            for hang in payload.hangDiagnostics ?? [] {
                let dur = Int(hang.hangDuration.converted(to: .milliseconds).value)
                recordEvent(kind: "metrickit-hang", summary: "duration=\(dur)ms")
            }
            for cpu in payload.cpuExceptionDiagnostics ?? [] {
                let total = Int(cpu.totalCPUTime.converted(to: .seconds).value)
                recordEvent(kind: "metrickit-cpu", summary: "totalCPU=\(total)s")
            }
        }
    }
}
#endif
