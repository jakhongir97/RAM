@preconcurrency import Darwin
import Foundation

/// The kernel's own books on every process. Exact, quick, and readable for macOS's processes too.
enum Ledger {
    private typealias Call = @convention(c) (Int32, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Int32
    private static let call: Call? = privateFunction("ledger")
    private static let room = 256

    /// Which lines of the books matter here. Their order can change between macOS versions, so find them by name.
    private struct Lines {
        let footprint: Int
        let compressed: [Int]
        let compressedElsewhere: Int?
        let graphics: [Int]
    }

    private static let lines: Lines? = {
        let size = 96 // name, group and unit, 32 characters each
        var bytes = [UInt8](repeating: 0, count: size * room)
        var count = Int32(room)
        guard let call, call(2, &bytes, &count, nil) == 0 else { return nil }
        var number: [String: Int] = [:]
        for line in 0..<min(Int(count), room) {
            let name = String(decoding: bytes[(line * size)...].prefix(32).prefix { $0 != 0 }, as: UTF8.self)
            if number[name] == nil { number[name] = line }
        }
        guard let footprint = number["phys_footprint"] else { return nil }
        return Lines(
            footprint: footprint,
            compressed: [
                "internal_compressed", "purgeable_nonvolatile_compress", "tagged_footprint_compressed", "network_nonvolatile_compressed",
                "media_footprint_compressed", "graphics_footprint_compressed", "neural_footprint_compressed",
            ].compactMap { number[$0] },
            compressedElsewhere: number["alternate_accounting_compressed"],
            graphics: ["graphics_footprint", "graphics_footprint_compressed"].compactMap { number[$0] }
        )
    }()

    static func usage(of pid: pid_t) -> Usage? {
        guard let call, let lines else { return nil }
        let width = 11 // numbers per line: the balance is the first, the highest balance ever the seventh
        return withUnsafeTemporaryAllocation(of: Int64.self, capacity: width * room) { list in
            var count = Int32(room)
            guard call(4, UnsafeMutableRawPointer(bitPattern: Int(pid)), list.baseAddress, &count) == 0, count > lines.footprint else { return nil }
            func balance(_ line: Int) -> Int64 { line < count ? list[line * width] : 0 }
            let footprint = max(0, balance(lines.footprint))
            let compressed = lines.compressed.reduce(0) { $0 + balance($1) } - (lines.compressedElsewhere.map(balance) ?? 0)
            return Usage(
                footprint: UInt64(footprint), compressed: UInt64(min(max(0, compressed), footprint)),
                graphics: UInt64(max(0, lines.graphics.reduce(0) { $0 + balance($1) })), peak: UInt64(max(0, list[lines.footprint * width + 6]))
            )
        }
    }
}

/// A system function that is not in the public headers. Looked up instead of linked, so the app still opens without it.
func privateFunction<Function>(_ name: String) -> Function? {
    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
    return unsafeBitCast(symbol, to: Function.self)
}
