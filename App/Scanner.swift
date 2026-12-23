@preconcurrency import Darwin
import Foundation

/// Reads every process on the Mac and works out which app, simulator or tool it belongs to.
actor Scanner {
    private enum Owner: Hashable {
        case simulator(String)      // device identifier
        case simulatorSupport       // Simulator.app and the services behind it
        case xcodeTools
        case claude
        case app(String)            // bundle path
        case tool(String)
        case macOS
    }

    /// One line of the kernel's process table.
    private struct Entry {
        let pid: pid_t
        let parent: pid_t
        let uid: uid_t
        let started: Double
        let command: String
    }

    /// What never changes while a process runs, so it is looked up once.
    private struct Identity {
        let started: Double
        let command: String
        let path: String
        let name: String
        let owner: Owner
        let detail: String?
    }

    private struct Device {
        let name: String
        let system: String
    }

    private var identities: [pid_t: Identity] = [:]
    private var devices: [String: Device] = [:]
    private let me = getuid()

    // MARK: - Snapshot

    /// - Parameter detailed: also list the processes inside every group.
    func snapshot(detailed: Bool) -> Snapshot {
        let table = Self.processTable()
        let memory = SystemMemory.read() ?? SystemMemory()
        let ratio = memory.compressionRatio
        identities = identities.filter { table[$0.key] != nil }

        var members: [Owner: [(entry: Entry, usage: Usage)]] = [:]
        for entry in table.values {
            let owner = identify(entry, in: table).owner
            let usage = Ledger.usage(of: entry.pid) ?? Self.usage(of: entry.pid) ?? Usage()
            members[owner, default: []].append((entry, usage))
        }
        assignSimulatorServices(&members)

        func node(_ owner: Owner, id: String, name: String, icon: MemoryNode.Icon, detail: String? = nil) -> MemoryNode? {
            guard let list = members[owner] else { return nil }
            var sum = Usage()
            for member in list { sum += member.usage }
            let count = list.count == 1 ? "1 process" : "\(list.count) processes"
            return MemoryNode(
                id: id, name: name, detail: [detail, count].compactMap(\.self).joined(separator: " · "), icon: icon,
                ram: sum.ram(ratio: ratio), usage: sum, processes: list.count,
                path: { if case .app(let path) = owner { path } else { nil } }(),
                children: detailed ? processNodes(list, ratio: ratio) : []
            )
        }

        var groups: [MemoryNode] = []
        var simulators: [MemoryNode] = []
        for owner in members.keys {
            switch owner {
            case .simulator(let udid):
                let device = device(udid)
                node(owner, id: "simulator \(udid)", name: device.name, icon: .symbol(device.name.contains("iPad") ? "ipad" : "iphone"), detail: device.system)
                    .map { simulators.append($0) }
            case .simulatorSupport:
                node(owner, id: "simulator services", name: "Simulator services", icon: .symbol("gearshape.fill")).map { simulators.append($0) }
            case .xcodeTools:
                node(owner, id: "xcode tools", name: "Xcode builds & tools", icon: .symbol("hammer.fill")).map { groups.append($0) }
            case .claude:
                node(owner, id: "claude", name: "Claude Code", icon: .symbol("terminal.fill")).map { groups.append($0) }
            case .app(let path):
                node(owner, id: path, name: Self.appName(path), icon: .app(path)).map { groups.append($0) }
            case .tool(let name):
                node(owner, id: "tool \(name)", name: name, icon: .symbol("chevron.left.forwardslash.chevron.right")).map { groups.append($0) }
            case .macOS:
                node(owner, id: "macos", name: "macOS", icon: .symbol("apple.logo")).map { groups.append($0) }
            }
        }
        if !simulators.isEmpty {
            var sum = Usage()
            for simulator in simulators { sum += simulator.usage }
            let running = simulators.count { $0.id != "simulator services" }
            let processes = simulators.reduce(0) { $0 + $1.processes }
            let detail = "\(running) running · \(processes) \(processes == 1 ? "process" : "processes")"
            groups.append(MemoryNode(
                id: "simulators", name: "Simulators", detail: detail, icon: .symbol("iphone"),
                ram: simulators.reduce(0) { $0 + $1.ram }, usage: sum, processes: processes, children: simulators.sorted { $0.ram > $1.ram }
            ))
        }
        // What belongs to no process: mostly the kernel and its drivers.
        let counted = groups.reduce(0) { $0 + $1.ram }
        let rest = memory.used.minus(counted)
        groups.append(MemoryNode(
            id: "kernel", name: "Kernel & drivers", detail: "what belongs to no process", icon: .symbol("cpu"),
            ram: rest, usage: Usage(footprint: rest), processes: 0
        ))
        groups.sort { $0.ram > $1.ram }
        return Snapshot(date: Date(), memory: memory, groups: groups, processes: table.count)
    }

    private func processNodes(_ list: [(entry: Entry, usage: Usage)], ratio: Double) -> [MemoryNode] {
        list.map { entry, usage in
            let identity = identities[entry.pid]
            return MemoryNode(
                id: "\(entry.pid) \(entry.started)", name: identity?.name ?? entry.command,
                detail: ["pid \(entry.pid)", identity?.detail].compactMap(\.self).joined(separator: " · "), icon: .none,
                ram: usage.ram(ratio: ratio), usage: usage, processes: 1, pid: entry.pid, path: identity?.path
            )
        }
        .sorted { $0.ram > $1.ram }
    }

    /// Each simulator has its own rendering services outside its process tree. They start in the same moment as
    /// the device, which is the only thing that says which one they serve.
    private func assignSimulatorServices(_ members: inout [Owner: [(entry: Entry, usage: Usage)]]) {
        guard let services = members[.simulatorSupport] else { return }
        var boots: [(owner: Owner, entry: Entry)] = []
        for (owner, list) in members {
            guard case .simulator = owner, let boot = list.first(where: { $0.entry.command == "launchd_sim" }) else { continue }
            boots.append((owner, boot.entry))
        }
        var left: [(entry: Entry, usage: Usage)] = []
        for service in services {
            let isPerDevice = service.entry.command.hasPrefix("SimRender") || service.entry.command.hasPrefix("SimMetal")
            let nearest = boots.min { abs($0.entry.started - service.entry.started) < abs($1.entry.started - service.entry.started) }
            if isPerDevice, let nearest, abs(nearest.entry.started - service.entry.started) < 10 {
                members[nearest.owner, default: []].append(service)
            } else {
                left.append(service)
            }
        }
        members[.simulatorSupport] = left.isEmpty ? nil : left
    }

    // MARK: - Who owns a process

    private func identify(_ entry: Entry, in table: [pid_t: Entry], depth: Int = 0) -> Identity {
        // A process that swaps itself for another program keeps its number, so compare the command too. Tools like git and
        // xcodebuild begin as a small starter with the same name, so for young ones the path has to match as well.
        if let known = identities[entry.pid], known.started == entry.started, known.command == entry.command,
           Date().timeIntervalSince1970 - entry.started > 10 || Self.path(of: entry.pid) == known.path {
            return known
        }
        let path = Self.path(of: entry.pid)
        let name = path.isEmpty ? entry.command : (path as NSString).lastPathComponent
        let owner = depth < 40 ? owner(of: entry, path: path, name: name, in: table, depth: depth) : .macOS
        let identity = Identity(
            started: entry.started, command: entry.command, path: path, name: Self.readable(name), owner: owner,
            detail: entry.uid == me ? detail(of: entry.pid, name: name, owner: owner) : nil
        )
        identities[entry.pid] = identity
        return identity
    }

    private func owner(of entry: Entry, path: String, name: String, in table: [pid_t: Entry], depth: Int) -> Owner {
        // Simulators first: the apps inside them look just like Mac apps.
        if entry.command == "launchd_sim", let udid = Self.arguments(of: entry.pid).lazy.compactMap(Self.deviceIdentifier).first {
            return .simulator(udid)
        }
        let parent = entry.parent > 1 ? table[entry.parent].map { identify($0, in: table, depth: depth + 1).owner } : nil
        if let parent, case .simulator = parent { return parent }
        if path.contains("/CoreSimulator/Devices/") || path.contains("/XCTestDevices/"), let udid = Self.deviceIdentifier(path) {
            return .simulator(udid)
        }
        if path.contains("/CoreSimulator.framework/") || path.contains("/Simulator.app/") || path.contains(".simruntime/") {
            return .simulatorSupport
        }

        // Some versions are installed as a file named after the version number.
        if name == "claude" || path.contains("/claude/versions/") { return .claude }

        // Python comes with Xcode and its command line tools, but what it runs is somebody else's work.
        let isPython = path.contains("/Python3.framework/")
        if let bundle = Self.appBundle(path) {
            if name == "Xcode" || !Self.isXcode(bundle) { return .app(bundle) }
            // Xcode's own helpers belong to Xcode; the same tools started from a terminal are builds.
            if responsibleOwner(of: entry.pid, in: table, depth: depth) == .app(bundle) { return .app(bundle) }
            if !isPython { return .xcodeTools }
        } else if !isPython, path.hasPrefix("/Library/Developer/") || path.contains("/Library/Developer/Toolchains/") || name.hasPrefix("com.apple.dt.") {
            return .xcodeTools
        }

        // Anything else belongs to whoever started it. Tools typed into a terminal stand on their own.
        let isSystem = Self.isSystem(path)
        for candidate in [parent, responsibleOwner(of: entry.pid, in: table, depth: depth)] {
            guard let candidate, candidate != .macOS else { continue }
            if case .app(let bundle) = candidate, Self.terminals.contains(Self.appName(bundle)), !isSystem { return .tool(name) }
            return candidate
        }
        return isSystem ? .macOS : .tool(name)
    }

    /// macOS remembers which app a background service works for, for example a web page for Safari.
    private func responsibleOwner(of pid: pid_t, in table: [pid_t: Entry], depth: Int) -> Owner? {
        guard let responsible = Self.responsibleProcess?(pid), responsible > 1, responsible != pid, let entry = table[responsible] else { return nil }
        return identify(entry, in: table, depth: depth + 1).owner
    }

    private static let responsibleProcess: (@convention(c) (pid_t) -> pid_t)? = privateFunction("responsibility_get_pid_responsible_for_pid")

    private static let terminals: Set = ["Terminal", "iTerm", "iTerm2", "Ghostty", "Warp", "kitty", "WezTerm", "Alacritty", "Hyper"]

    private static func isSystem(_ path: String) -> Bool {
        if path.isEmpty { return true }
        if path.hasPrefix("/usr/local/") { return false }
        return ["/System/", "/usr/", "/bin/", "/sbin/", "/Library/Apple/", "/private/var/run/com.apple.security.cryptexd/"].contains { path.hasPrefix($0) }
    }

    /// The outermost app bundle in a path, unless it is a part of macOS or tucked inside a framework (like Python).
    private static func appBundle(_ path: String) -> String? {
        guard let end = path.range(of: ".app/") else { return nil }
        let bundle = String(path[..<end.lowerBound]) + ".app"
        let isPart = bundle.hasPrefix("/System/Library/") || bundle.hasPrefix("/System/iOSSupport/") || bundle.hasPrefix("/usr/")
            || bundle.hasPrefix("/Library/Apple/") || bundle.contains(".framework/")
        return isPart ? nil : bundle
    }

    /// Xcode under any name, like Xcode-beta, but not other apps with a similar one, like Xcodes.
    private static func isXcode(_ bundle: String) -> Bool {
        FileManager.default.fileExists(atPath: bundle + "/Contents/MacOS/Xcode")
    }

    private static func appName(_ bundle: String) -> String {
        ((bundle as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    private static func readable(_ name: String) -> String {
        switch name {
        case "com.apple.WebKit.WebContent": "Web page"
        case "com.apple.WebKit.GPU": "Web graphics"
        case "com.apple.WebKit.Networking": "Web networking"
        default: name
        }
    }

    // MARK: - Details worth showing

    /// Where a tool runs and what it runs, so ten rows called "node" can be told apart.
    private func detail(of pid: pid_t, name: String, owner: Owner) -> String? {
        switch owner {
        case .claude, .xcodeTools, .tool: break
        case .app(let bundle) where Self.terminals.contains(Self.appName(bundle)): break
        default: return nil
        }
        var parts: [String] = []
        let arguments = Self.arguments(of: pid)
        let isShell = ["bash", "zsh", "sh"].contains(name)
        if name == "xcodebuild", let flag = arguments.firstIndex(of: "-scheme"), arguments.indices.contains(flag + 1) {
            parts.append(arguments[flag + 1])
        } else if isShell || ["node", "Python", "python3", "ruby", "perl"].contains(name),
                  let script = arguments.dropFirst().first, !script.hasPrefix("-") {
            parts.append((script as NSString).lastPathComponent)
        } else if isShell {
            // Someone types here and moves between folders, but this is only looked up once.
            return nil
        }
        if let folder = Self.workingDirectory(of: pid), folder != "/", !folder.contains(".app/") {
            parts.append((folder as NSString).abbreviatingWithTildeInPath)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func device(_ udid: String) -> Device {
        if let known = devices[udid] { return known }
        let library = URL.libraryDirectory.appending(path: "Developer")
        var device = Device(name: "Simulator", system: "")
        for folder in ["CoreSimulator/Devices", "XCTestDevices"] {
            guard let data = try? Data(contentsOf: library.appending(path: "\(folder)/\(udid)/device.plist")),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let name = plist["name"] as? String else { continue }
            // "com.apple.CoreSimulator.SimRuntime.iOS-27-2" → "iOS 27.2"
            let runtime = (plist["runtime"] as? String)?.split(separator: ".").last?.split(separator: "-") ?? []
            device = Device(name: name, system: ([runtime.first.map(String.init) ?? "", runtime.dropFirst().joined(separator: ".")]).joined(separator: " "))
            break
        }
        devices[udid] = device
        return device
    }

    private static func deviceIdentifier(_ text: String) -> String? {
        text.firstMatch(of: /[0-9A-F]{8}(?:-[0-9A-F]{4}){3}-[0-9A-F]{12}/).map { String($0.output) }
    }

    // MARK: - Kernel calls

    private static func processTable() -> [pid_t: Entry] {
        var request: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        var size = 0
        guard sysctl(&request, 3, nil, &size, nil, 0) == 0 else { return [:] }
        // Leave room for processes that start between the two calls.
        let stride = MemoryLayout<kinfo_proc>.stride
        var list = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 128)
        size = list.count * stride
        guard sysctl(&request, 3, &list, &size, nil, 0) == 0 else { return [:] }

        var table: [pid_t: Entry] = [:]
        table.reserveCapacity(size / stride)
        for info in list.prefix(size / stride) where info.kp_proc.p_pid > 0 && Int32(info.kp_proc.p_stat) != SZOMB {
            let start = info.kp_proc.p_un.__p_starttime
            table[info.kp_proc.p_pid] = Entry(
                pid: info.kp_proc.p_pid, parent: info.kp_eproc.e_ppid, uid: info.kp_eproc.e_ucred.cr_uid,
                started: Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000,
                command: withUnsafeBytes(of: info.kp_proc.p_comm) { text($0) }
            )
        }
        return table
    }

    /// The public way, only for processes of the same user and a little less exact. Used if the ledger is ever gone.
    private static func usage(of pid: pid_t) -> Usage? {
        var task: mach_port_name_t = 0
        guard task_name_for_pid(mach_task_self_, pid, &task) == KERN_SUCCESS else { return nil }
        defer { mach_port_deallocate(mach_task_self_, task) }
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(task, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return Usage(
            footprint: info.phys_footprint, compressed: min(info.compressed, info.phys_footprint),
            graphics: UInt64(max(0, info.ledger_tag_graphics_footprint)), peak: UInt64(max(0, info.ledger_phys_footprint_peak))
        )
    }

    private static func path(of pid: pid_t) -> String {
        withUnsafeTemporaryAllocation(byteCount: 4096, alignment: 1) { buffer in
            let length = proc_pidpath(pid, buffer.baseAddress, UInt32(buffer.count))
            // Nothing once the program's file is gone, as after an update. What it was started with is still known.
            return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : launch(of: pid).path
        }
    }

    private static func workingDirectory(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let folder = withUnsafeBytes(of: info.pvi_cdir.vip_path) { text($0) }
        return folder.isEmpty ? nil : folder
    }

    private static func arguments(of pid: pid_t) -> [String] {
        launch(of: pid).arguments
    }

    /// What a process was started with. Only readable for processes of the same user.
    private static func launch(of pid: pid_t) -> (path: String, arguments: [String]) {
        var request: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&request, 3, nil, &size, nil, 0) == 0, size > 4 else { return ("", []) }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&request, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return ("", []) }
        // Layout: argument count, program path, padding zeros, then the arguments, each ending in a zero.
        let count = buffer.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        let path = buffer[4..<size].prefix { $0 != 0 }
        var rest = buffer[4..<size].dropFirst(path.count).drop { $0 == 0 }
        var arguments: [String] = []
        while arguments.count < min(count, 256), !rest.isEmpty {
            let argument = rest.prefix { $0 != 0 }
            arguments.append(String(decoding: argument, as: UTF8.self))
            rest = rest.dropFirst(argument.count + 1)
        }
        return (String(decoding: path, as: UTF8.self), arguments)
    }

    private static func text(_ bytes: UnsafeRawBufferPointer) -> String {
        String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
}
