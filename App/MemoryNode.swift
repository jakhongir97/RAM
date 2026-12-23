import Foundation

/// A row in "where it goes": an app, a simulator, a group of tools, or one process inside them.
struct MemoryNode: Identifiable, Sendable, Equatable {
    enum Icon: Sendable, Equatable {
        case symbol(String)
        /// The icon of the app bundle at this path.
        case app(String)
        case none
    }

    let id: String
    let name: String
    let detail: String
    let icon: Icon
    /// Real RAM taken right now. Compressed parts count at their squeezed size, so all rows add up to "used".
    let ram: UInt64
    let usage: Usage
    let processes: Int
    var pid: pid_t?
    var path: String?
    var children: [MemoryNode] = []
}

/// What the kernel has on the books for a process, or the sum for a group.
struct Usage: Sendable, Equatable {
    /// Everything the process asked for, at full size. Activity Monitor's "Memory" column.
    var footprint: UInt64 = 0
    /// The part of the footprint that is compressed now, at its size before compression.
    var compressed: UInt64 = 0
    /// The part of the footprint used for graphics.
    var graphics: UInt64 = 0
    /// Highest footprint so far. Only known for single processes.
    var peak: UInt64 = 0

    func ram(ratio: Double) -> UInt64 {
        footprint.minus(compressed) + UInt64(Double(min(compressed, footprint)) / max(ratio, 1))
    }

    static func += (sum: inout Usage, other: Usage) {
        sum.footprint += other.footprint
        sum.compressed += other.compressed
        sum.graphics += other.graphics
    }
}

/// Everything the app shows, read at one moment.
struct Snapshot: Sendable {
    var date = Date()
    var memory = SystemMemory()
    /// Biggest first. Together they add up to `memory.used`.
    var groups: [MemoryNode] = []
    var processes = 0
}
