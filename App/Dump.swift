import Foundation

/// `RAM.app/Contents/MacOS/RAM --dump` prints what the app sees, to check it against other tools.
enum Dump {
    static func run() async {
        let scanner = Scanner()
        let clock = ContinuousClock()
        let first = await clock.measure { _ = await scanner.snapshot(detailed: true) }
        var snapshot = Snapshot()
        let next = await clock.measure { snapshot = await scanner.snapshot(detailed: true) }

        let memory = snapshot.memory
        func gb(_ bytes: UInt64) -> String { String(format: "%6.2f", Double(bytes) / 1_073_741_824) }
        print("total \(gb(memory.total))  used \(gb(memory.used)) = app \(gb(memory.app)) + wired \(gb(memory.wired)) + compressed \(gb(memory.compressed)) (was \(gb(memory.compressedOriginal)))")
        print("cached \(gb(memory.cached))  free \(gb(memory.free))  reserved \(gb(memory.reserved))  swap \(gb(memory.swapUsed)) of \(gb(memory.swapSize))  pressure \(memory.pressure)")
        print("processes \(snapshot.processes)  first scan \(first)  next scan \(next)")
        let depth = CommandLine.arguments.contains("--all") ? 3 : 2
        func show(_ nodes: [MemoryNode], _ level: Int) {
            for node in nodes.prefix(level == 0 || CommandLine.arguments.contains("--all") ? .max : 6) {
                let indent = String(repeating: "    ", count: level)
                print("\(gb(node.ram)) \(gb(node.usage.footprint)) \(gb(node.usage.compressed)) \(gb(node.usage.graphics))  \(indent)\(node.name)  [\(node.detail)]")
                if level + 1 < depth { show(node.children, level + 1) }
            }
        }
        print("in RAM   full  compr  graph")
        show(snapshot.groups, 0)
        print("\(gb(snapshot.groups.reduce(0) { $0 + $1.ram })) sum of the groups")
    }
}
