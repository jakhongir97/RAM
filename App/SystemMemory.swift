@preconcurrency import Darwin
import Foundation

/// How hard macOS is working to find room, as the kernel reports it.
enum Pressure: Int32, Sendable {
    case normal = 1, high = 2, critical = 4
}

/// One reading of the whole Mac. The parts add up to `total`:
/// app + wired + compressed (= used) + cached + free + reserved.
struct SystemMemory: Sendable, Equatable {
    /// RAM installed in the Mac.
    var total: UInt64 = 0
    /// Held back by the hardware; macOS never gets it.
    var reserved: UInt64 = 0
    var app: UInt64 = 0
    var wired: UInt64 = 0
    /// RAM the compressor occupies, and the size of the same data before it was squeezed.
    var compressed: UInt64 = 0
    var compressedOriginal: UInt64 = 0
    /// The part of `compressedOriginal` that has moved on to the disk.
    var compressedOnDisk: UInt64 = 0
    var cached: UInt64 = 0
    var free: UInt64 = 0
    var swapUsed: UInt64 = 0
    var swapSize: UInt64 = 0
    var pressure = Pressure.normal
    /// Bytes moved since the Mac started.
    var totalCompressed: UInt64 = 0
    var totalDecompressed: UInt64 = 0
    var totalSwappedOut: UInt64 = 0
    var totalSwappedIn: UInt64 = 0

    /// Activity Monitor's "Memory Used" is higher: it adds app memory macOS may drop (cached here) and `reserved`.
    var used: UInt64 { app + wired + compressed }
    /// What apps can still take without anything being squeezed or moved to disk.
    var available: UInt64 { cached + free }
    /// What the compressed memory in RAM would take without squeezing.
    var squeezed: UInt64 { compressedOriginal.minus(compressedOnDisk) }
    /// How many times bigger compressed memory was before it was squeezed. Counts the part on the disk, because the
    /// compressed size of a process does too.
    var compressionRatio: Double {
        compressed > 0 && compressedOriginal > compressed ? Double(compressedOriginal) / Double(compressed) : 1
    }

    // mach_host_self() hands out a new port reference on every call, so ask once.
    private static let host = mach_host_self()
    private static let installed: UInt64 = sysctlValue("hw.memsize") ?? ProcessInfo.processInfo.physicalMemory
    private static let usable: UInt64 = sysctlValue("hw.memsize_usable") ?? installed

    static func read() -> SystemMemory? {
        var vm = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        // Not getpagesize(): for an Intel program on Apple silicon that is a smaller page than the kernel counts in.
        let page = UInt64(vm_kernel_page_size)
        var memory = SystemMemory()
        memory.total = installed
        memory.reserved = installed.minus(usable)
        // Purgeable pages belong to apps, but macOS may drop them at any moment, so they count as cache.
        memory.app = UInt64(vm.internal_page_count).minus(UInt64(vm.purgeable_count)) * page
        memory.wired = UInt64(vm.wire_count) * page
        memory.compressed = UInt64(vm.compressor_page_count) * page
        memory.compressedOriginal = UInt64(vm.total_uncompressed_pages_in_compressor) * page
        memory.compressedOnDisk = UInt64(vm.swapped_count) * page
        memory.cached = (UInt64(vm.external_page_count) + UInt64(vm.purgeable_count)) * page
        memory.free = usable.minus(memory.used).minus(memory.cached)
        memory.totalCompressed = vm.compressions * page
        memory.totalDecompressed = vm.decompressions * page
        memory.totalSwappedOut = vm.swapouts * page
        memory.totalSwappedIn = vm.swapins * page

        if let swap: xsw_usage = sysctlValue("vm.swapusage") {
            memory.swapUsed = swap.xsu_used
            memory.swapSize = swap.xsu_total
        }
        if let level: Int32 = sysctlValue("kern.memorystatus_vm_pressure_level") {
            memory.pressure = Pressure(rawValue: level) ?? .normal
        }
        return memory
    }
}

/// Reads a fixed-size kernel value by name.
func sysctlValue<Value: BitwiseCopyable>(_ name: String) -> Value? {
    var size = MemoryLayout<Value>.size
    return withUnsafeTemporaryAllocation(of: Value.self, capacity: 1) { buffer in
        guard let address = buffer.baseAddress,
              sysctlbyname(name, address, &size, nil, 0) == 0, size == MemoryLayout<Value>.size else { return nil }
        return address.pointee
    }
}

extension UInt64 {
    /// Subtraction that stops at zero. The kernel's counters are read one after another and can disagree slightly.
    func minus(_ other: UInt64) -> UInt64 {
        self > other ? self - other : 0
    }
}
