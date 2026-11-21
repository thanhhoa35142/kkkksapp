import Foundation
#if os(iOS) && canImport(MetricKit)
import MetricKit

/// Receives the daily MetricKit payloads and forwards the few numbers worth
/// having to the existing `/v1/events` pipeline (no third-party SDK). Why:
/// the app dying in the background (watchdog, memory, background-task
/// timeout) leaves no trace in our own code, only in these exit counters.
///
/// iOS only: `applicationExitMetrics` and the diagnostics classes are not
/// part of the macOS build we ship. Events are persisted by `EventQueue` and
/// leave with the next flush (bootstrap or going to the background).
///
/// Privacy: counts, enum-like numbers, durations, binary names and offsets.
/// No device identifiers, paths, arguments or user data.
final class DiagnosticsReporter: NSObject, MXMetricManagerSubscriber {
    static let shared = DiagnosticsReporter()

    private var started = false

    /// Registers once; call from app launch.
    func start() {
        guard !started else { return }
        started = true
        MXMetricManager.shared.add(self)
    }

    // MARK: - Metrics (exit counters)

    func didReceive(_ payloads: [MXMetricPayload]) {
        for payload in payloads {
            guard let exits = payload.applicationExitMetrics else { continue }
            var props: [String: JSONValue] = [
                "appVersion": .string(payload.latestApplicationVersion),
                "from": .string(Self.day(payload.timeStampBegin)),
                "to": .string(Self.day(payload.timeStampEnd)),
            ]
            let foreground = exits.foregroundExitData
            let background = exits.backgroundExitData
            let counts: [(String, Int)] = [
                ("fg_normal", foreground.cumulativeNormalAppExitCount),
                ("fg_abnormal", foreground.cumulativeAbnormalExitCount),
                ("fg_appWatchdog", foreground.cumulativeAppWatchdogExitCount),
                ("fg_memoryResourceLimit", foreground.cumulativeMemoryResourceLimitExitCount),
                ("fg_illegalInstruction", foreground.cumulativeIllegalInstructionExitCount),
                ("fg_badAccess", foreground.cumulativeBadAccessExitCount),
                ("bg_normal", background.cumulativeNormalAppExitCount),
                ("bg_abnormal", background.cumulativeAbnormalExitCount),
                ("bg_appWatchdog", background.cumulativeAppWatchdogExitCount),
                ("bg_memoryResourceLimit", background.cumulativeMemoryResourceLimitExitCount),
                ("bg_memoryPressure", background.cumulativeMemoryPressureExitCount),
                ("bg_cpuResourceLimit", background.cumulativeCPUResourceLimitExitCount),
                ("bg_suspendedWithLockedFile", background.cumulativeSuspendedWithLockedFileExitCount),
                ("bg_illegalInstruction", background.cumulativeIllegalInstructionExitCount),
                ("bg_badAccess", background.cumulativeBadAccessExitCount),
                ("bg_backgroundTaskAssertionTimeout", background.cumulativeBackgroundTaskAssertionTimeoutExitCount),
            ]
            for (key, value) in counts where value > 0 {
                props[key] = .number(Double(value))
            }
            Self.enqueue("diag_exits", props)
        }
    }

    // MARK: - Diagnostics (crash, hang, cpu, disk)

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            for crash in payload.crashDiagnostics ?? [] {
                var props = Self.base(crash.metaData)
                if let value = crash.exceptionType { props["exceptionType"] = .number(value.doubleValue) }
                if let value = crash.exceptionCode { props["exceptionCode"] = .number(value.doubleValue) }
                if let value = crash.signal { props["signal"] = .number(value.doubleValue) }
                if let reason = crash.terminationReason {
                    props["terminationReason"] = .string(Self.truncate(reason, 200))
                }
                Self.addFrames(to: &props, tree: crash.callStackTree)
                Self.enqueue("diag_crash", props)
            }
            for hang in payload.hangDiagnostics ?? [] {
                var props = Self.base(hang.metaData)
                props["hangDuration"] = .number(hang.hangDuration.converted(to: .seconds).value)
                Self.addFrames(to: &props, tree: hang.callStackTree)
                Self.enqueue("diag_hang", props)
            }
            for cpu in payload.cpuExceptionDiagnostics ?? [] {
                var props = Self.base(cpu.metaData)
                props["totalCPUTime"] = .number(cpu.totalCPUTime.converted(to: .seconds).value)
                props["totalSampledTime"] = .number(cpu.totalSampledTime.converted(to: .seconds).value)
                Self.enqueue("diag_cpu", props)
            }
            for disk in payload.diskWriteExceptionDiagnostics ?? [] {
                var props = Self.base(disk.metaData)
                props["totalWritesMB"] = .number(disk.totalWritesCaused.converted(to: .megabytes).value)
                Self.enqueue("diag_disk", props)
            }
        }
    }

    // MARK: - Helpers

    private static func base(_ meta: MXMetaData) -> [String: JSONValue] {
        var props: [String: JSONValue] = ["appVersion": .string(meta.applicationBuildVersion)]
        if let commit = BuildInfo.gitCommit(forBuild: meta.applicationBuildVersion) {
            props["gitCommit"] = .string(commit)
        }
        return props
    }

    private static func enqueue(_ name: String, _ props: [String: JSONValue]) {
        Task.detached(priority: .utility) {
            await EventQueue.shared.enqueue(AppEvent(name: name, props: props))
        }
    }

    static func truncate(_ text: String, _ limit: Int) -> String {
        text.count <= limit ? text : String(text.prefix(limit))
    }

    /// `yyyy-MM-dd` (UTC): a day is enough to line a payload up with a release.
    private static func day(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        return formatter.string(from: date)
    }

    /// Adds the stack of the thread that crashed (or hung) to `props`:
    /// - `frames`: `binary+offset` for the top 8 frames, any binary.
    /// - `appBinary`, `appUUID`, `appFrames`: the frames inside our own
    ///   executable (up to 16, even below the top 8), as `offset:address`
    ///   pairs, plus the Mach-O UUID of that build. The backend matches the
    ///   UUID to a dSYM to turn them into function names. Both numbers are
    ///   sent because the exact meaning of the offset is not documented well
    ///   enough to pick one blindly.
    /// The payload stays far below the 4096-byte event limit.
    private static func addFrames(to props: inout [String: JSONValue], tree: MXCallStackTree) {
        let json = tree.jsonRepresentation()
        if let frames = topFrames(json, limit: 8), !frames.isEmpty {
            props["frames"] = .string(truncate(frames, 800))
        }
        if let app = appFrames(json, limit: 16) {
            props["appBinary"] = .string(app.binary)
            props["appUUID"] = .string(app.uuid)
            props["appFrames"] = .string(truncate(app.frames, 800))
        }
    }

    /// The frames of the thread that crashed (`threadAttributed`), crashing
    /// frame first, at most `limit`. MetricKit's root frame is the top of the
    /// stack (where it crashed); `subFrames` are its callers. A crashed thread
    /// is a single chain, so the first child is followed. Parsed defensively:
    /// any shape surprise yields an empty list.
    private static func crashedChain(_ json: Data, limit: Int) -> [[String: Any]] {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let stacks = root["callStacks"] as? [[String: Any]], !stacks.isEmpty else { return [] }
        let stack = stacks.first { ($0["threadAttributed"] as? Bool) == true } ?? stacks[0]
        guard var frame = (stack["callStackRootFrames"] as? [[String: Any]])?.first else { return [] }
        var chain = [frame]
        while chain.count < limit, let next = (frame["subFrames"] as? [[String: Any]])?.first {
            chain.append(next)
            frame = next
        }
        return chain
    }

    /// `binary+offset` for the top `limit` frames of the crashed thread,
    /// crashing frame first, e.g. `libswiftCore+98 < Pickhour+123456`.
    /// Returns nil when the tree has no usable stack.
    static func topFrames(_ json: Data, limit: Int) -> String? {
        let chain = crashedChain(json, limit: limit)
        guard !chain.isEmpty else { return nil }
        return chain.map { frame in
            let name = (frame["binaryName"] as? String) ?? "?"
            let offset = (frame["offsetIntoBinaryTextSegment"] as? NSNumber)?.intValue ?? 0
            return "\(name)+\(offset)"
        }.joined(separator: " < ")
    }

    /// Frames of the crashed thread that belong to the main executable, as
    /// `offset:address` separated by commas, with the executable name and its
    /// Mach-O UUID. Nil when none of the frames is ours.
    static func appFrames(_ json: Data, limit: Int) -> (binary: String, uuid: String, frames: String)? {
        guard let binary = Bundle.main.executableURL?.lastPathComponent else { return nil }
        // Walk deep: our code can sit well below the top 8 frames.
        let mine = crashedChain(json, limit: 256).filter { ($0["binaryName"] as? String) == binary }
        guard let uuid = mine.first?["binaryUUID"] as? String else { return nil }
        let frames = mine.prefix(limit).map { frame -> String in
            let offset = (frame["offsetIntoBinaryTextSegment"] as? NSNumber)?.int64Value ?? 0
            let address = (frame["address"] as? NSNumber)?.uint64Value ?? 0
            return "\(offset):\(address)"
        }
        return (binary, uuid, frames.joined(separator: ","))
    }
}
#endif
