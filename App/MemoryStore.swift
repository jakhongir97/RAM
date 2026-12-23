import Foundation
import Observation

/// Takes a reading every few seconds and keeps what the card and the window show.
@MainActor @Observable
final class MemoryStore {
    /// How fast memory moves, in bytes per second.
    struct Rates: Equatable {
        var compressing = 0.0
        var decompressing = 0.0
        var swappingIn = 0.0
    }

    private(set) var snapshot: Snapshot?
    private(set) var history = History()
    private(set) var rates = Rates()

    /// False while other windows cover the card.
    @ObservationIgnored var isPanelVisible = true {
        didSet { if isPanelVisible, !oldValue { run() } }
    }
    /// The details window exists, covered or not. It keeps its processes while covered, or the list would lose its place.
    @ObservationIgnored var isWindowOpen = false {
        didSet { if isWindowOpen, !oldValue { run() } }
    }
    @ObservationIgnored var isWindowVisible = false {
        didSet { if isWindowVisible, !oldValue { run() } }
    }

    @ObservationIgnored private let scanner = Scanner()
    @ObservationIgnored private let file = HistoryFile()
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var last: Snapshot?

    func start() {
        Task {
            history = History(minutes: await file.load())
            run()
        }
    }

    private func run() {
        loop?.cancel()
        loop = Task {
            while !Task.isCancelled {
                await tick()
                let pause: Duration = isWindowVisible ? .seconds(2) : isPanelVisible ? .seconds(3) : .seconds(5)
                try? await Task.sleep(for: pause, tolerance: .milliseconds(200))
            }
        }
    }

    private func tick() async {
        let new = await scanner.snapshot(detailed: isWindowOpen)
        if let minute = history.add(HistorySample(new)) {
            Task { await file.append(minute) }
        }
        if let last, case let seconds = new.date.timeIntervalSince(last.date), seconds > 0.5 {
            rates = Rates(
                compressing: Double(new.memory.totalCompressed.minus(last.memory.totalCompressed)) / seconds,
                decompressing: Double(new.memory.totalDecompressed.minus(last.memory.totalDecompressed)) / seconds,
                swappingIn: Double(new.memory.totalSwappedIn.minus(last.memory.totalSwappedIn)) / seconds
            )
        }
        last = new
        // Nobody can see it otherwise, so only the history is kept up to date.
        if isPanelVisible || isWindowVisible { snapshot = new }
    }
}
