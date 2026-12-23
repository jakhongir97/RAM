import Foundation

/// What memory looked like at the fullest moment of a stretch of time.
struct HistorySample: Codable, Sendable, Equatable {
    struct Group: Codable, Sendable, Equatable {
        var name: String
        var ram: UInt64
    }

    var time: Date
    var app: UInt64
    var wired: UInt64
    var compressed: UInt64
    var cached: UInt64
    var swap: UInt64
    /// The three biggest groups at that moment.
    var top: [Group]

    var used: UInt64 { app + wired + compressed }

    init(_ snapshot: Snapshot) {
        time = snapshot.date
        app = snapshot.memory.app
        wired = snapshot.memory.wired
        compressed = snapshot.memory.compressed
        cached = snapshot.memory.cached
        swap = snapshot.memory.swapUsed
        top = snapshot.groups.prefix(3).map { Group(name: $0.name, ram: $0.ram) }
    }
}

enum HistoryRange: String, CaseIterable, Identifiable {
    case tenMinutes = "10 min", hour = "1 hour", day = "24 hours"

    var id: Self { self }
    var columnLength: TimeInterval { [.tenMinutes: 10, .hour: 60, .day: 1800][self]! }
    var columnCount: Int { self == .day ? 48 : 60 }
}

struct HistoryColumn: Identifiable {
    let start: Date
    /// Missing while the app was not running.
    let sample: HistorySample?

    var id: Date { start }
}

struct History {
    private var recent: [HistorySample] = []
    private var minutes: [HistorySample] = []

    init(minutes: [HistorySample] = []) {
        self.minutes = minutes
    }

    /// Returns the minute that just ended, so it can be saved.
    mutating func add(_ sample: HistorySample) -> HistorySample? {
        _ = Self.keepFullest(sample, in: &recent, every: 10, for: 11 * 60)
        return Self.keepFullest(sample, in: &minutes, every: 60, for: 25 * 3600)
    }

    func columns(_ range: HistoryRange, until now: Date) -> [HistoryColumn] {
        let length = range.columnLength
        let last = Self.slot(now, length)
        let first = last - range.columnCount + 1
        var fullest: [Int: HistorySample] = [:]
        for sample in range == .tenMinutes ? recent : minutes {
            let slot = Self.slot(sample.time, length)
            if slot >= first, slot <= last, sample.used > fullest[slot]?.used ?? 0 { fullest[slot] = sample }
        }
        return (first...last).map { HistoryColumn(start: Date(timeIntervalSince1970: Double($0) * length), sample: fullest[$0]) }
    }

    private static func slot(_ time: Date, _ length: TimeInterval) -> Int {
        Int((time.timeIntervalSince1970 / length).rounded(.down))
    }

    private static func keepFullest(
        _ sample: HistorySample, in list: inout [HistorySample], every length: TimeInterval, for age: TimeInterval
    ) -> HistorySample? {
        guard let last = list.last else {
            list.append(sample)
            return nil
        }
        if slot(last.time, length) == slot(sample.time, length) {
            if sample.used > last.used { list[list.count - 1] = sample }
            return nil
        }
        list.append(sample)
        list.removeAll { sample.time.timeIntervalSince($0.time) > age }
        return last
    }
}

/// Keeps the last day on disk, one line per minute, so the chart survives a restart of the app or the Mac.
actor HistoryFile {
    private let file = URL.applicationSupportDirectory.appending(path: "RAM/history.jsonl")
    private var savedUntil = Date.distantPast
    private var added = 0

    /// Reads the last day and drops what is older from the file.
    func load() -> [HistorySample] {
        let oldest = Date().addingTimeInterval(-24 * 3600)
        let decoder = JSONDecoder()
        let lines = (try? Data(contentsOf: file))?.split(separator: UInt8(ascii: "\n")) ?? []
        // Skips a line that was cut short when the Mac went down.
        let samples = lines.compactMap { try? decoder.decode(HistorySample.self, from: $0) }
            .filter { $0.time > oldest && $0.time <= Date() }
            .sorted { $0.time < $1.time }
        savedUntil = samples.last?.time ?? .distantPast
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        // Lines but no usable one means the clock is wrong, so leave the file alone.
        guard !samples.isEmpty || lines.isEmpty else { return samples }
        try? Data(samples.compactMap { try? encoder.encode($0) }.flatMap { $0 + [UInt8(ascii: "\n")] }).write(to: file, options: .atomic)
        return samples
    }

    func append(_ sample: HistorySample) {
        // Once an hour, for an app that is never restarted.
        if added >= 60 {
            added = 0
            _ = load()
        }
        guard sample.time != savedUntil, let line = try? JSONEncoder().encode(sample),
              let handle = try? FileHandle(forWritingTo: file) else { return }
        defer { try? handle.close() }
        do {
            try handle.seekToEnd()
            try handle.write(contentsOf: line + [UInt8(ascii: "\n")])
            savedUntil = sample.time
            added += 1
        } catch {}
    }
}
