import AppKit
import SwiftUI

/// Flat black and white. Apart from app icons, colour appears only when memory gets tight.
enum Ink {
    static let page = Color(light: 0xF1F0ED, dark: 0x000000)
    static let card = Color(light: 0xFFFFFF, dark: 0x101010)
    static let raised = Color(light: 0xE7E5E0, dark: 0x1E1E1D)
    static let line = Color(light: 0xDEDCD7, dark: 0x2A2A29)
    static let text = Color(light: 0x111110, dark: 0xF5F3EF)
    static let quiet = Color(light: 0x5C5A57, dark: 0xA8A6A2)
    static let amber = Color(light: 0xF2B233, dark: 0xF2B233)
    static let red = Color(light: 0xD23B2E, dark: 0xD23B2E)
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1
            )
        })
    }
}

/// Where RAM can be, from hardest to get back to already free. The shades follow that order.
enum MemoryPart: CaseIterable, Identifiable {
    case app, wired, compressed, cached, free

    var id: Self { self }

    var title: String {
        switch self {
        case .app: "Apps"
        case .wired: "Wired"
        case .compressed: "Compressed"
        case .cached: "Cached"
        case .free: "Free"
        }
    }

    var color: Color {
        switch self {
        case .app: Color(light: 0x111110, dark: 0xF5F3EF)
        case .wired: Color(light: 0x4B4A48, dark: 0xB4B2AE)
        case .compressed: Color(light: 0x7F7D7A, dark: 0x7E7C79)
        case .cached: Color(light: 0xADABA7, dark: 0x514F4D)
        case .free: Color(light: 0xE4E2DD, dark: 0x2A2A29)
        }
    }

    func bytes(in memory: SystemMemory) -> UInt64 {
        switch self {
        case .app: memory.app
        case .wired: memory.wired
        case .compressed: memory.compressed
        case .cached: memory.cached
        case .free: memory.free
        }
    }

    func meaning(in memory: SystemMemory) -> String {
        switch self {
        case .app: "In use by apps and tools"
        case .wired: "Held by macOS, has to stay in RAM"
        case .compressed: memory.compressed > 0 ? "\(Bytes.text(memory.squeezed)) squeezed to fit" : "Nothing squeezed yet"
        case .cached: "Files and spare app data, dropped when needed"
        case .free: "Not used by anything"
        }
    }
}

/// Memory sizes the way Activity Monitor writes them: 1 GB is 1,024 MB.
enum Bytes {
    static func split(_ bytes: UInt64, digits: Int = 1) -> (number: String, unit: String) {
        let megabytes = Double(bytes) / 1_048_576
        if megabytes >= 1000 { return ((megabytes / 1024).formatted(.number.precision(.fractionLength(digits))), "GB") }
        if megabytes >= 1 || bytes == 0 { return (megabytes.formatted(.number.precision(.fractionLength(0))), "MB") }
        return ((Double(bytes) / 1024).formatted(.number.precision(.fractionLength(0))), "KB")
    }

    static func text(_ bytes: UInt64, digits: Int = 1) -> String {
        let parts = split(bytes, digits: digits)
        return "\(parts.number) \(parts.unit)"
    }

    /// Installed RAM is always a whole number.
    static func installed(_ bytes: UInt64) -> String {
        "\((Double(bytes) / 1_073_741_824).formatted(.number.precision(.fractionLength(0)))) GB"
    }
}

/// One bar for all RAM macOS can use, split into its parts.
struct PartsBar: View {
    let memory: SystemMemory
    var height: CGFloat = 10

    var body: some View {
        GeometryReader { proxy in
            let parts = MemoryPart.allCases.filter { $0.bytes(in: memory) > 0 }
            let whole = Double(max(memory.total.minus(memory.reserved), 1))
            let room = proxy.size.width - 2 * CGFloat(max(parts.count - 1, 0))
            HStack(spacing: 2) {
                ForEach(parts) { part in
                    Rectangle()
                        .fill(part.color)
                        .frame(width: max(0, room * Double(part.bytes(in: memory)) / whole))
                }
            }
        }
        .frame(height: height)
        .clipShape(.capsule)
        .accessibilityElement()
        .accessibilityLabel("Memory")
        .accessibilityValue(MemoryPart.allCases.map { "\($0.title) \(Bytes.text($0.bytes(in: memory)))" }.joined(separator: ", "))
    }
}

/// How much of the used memory one row takes.
struct ShareBar: View {
    let share: Double

    var body: some View {
        Capsule()
            .fill(Ink.line)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(Ink.text)
                        .frame(width: share > 0 ? max(4, proxy.size.width * min(share, 1)) : 0)
                }
            }
            .frame(height: 4)
            .accessibilityHidden(true)
    }
}

struct Swatch: View {
    let color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 2.5)
            .fill(color)
            .frame(width: 9, height: 9)
            .accessibilityHidden(true)
    }
}

struct PressurePill: View {
    let pressure: Pressure

    var body: some View {
        let (title, symbol, fill, ink): (String, String, Color, Color) = switch pressure {
        case .normal: ("NORMAL", "checkmark", Ink.raised, Ink.text)
        case .high: ("HIGH", "exclamationmark.triangle.fill", Ink.amber, .black)
        case .critical: ("CRITICAL", "exclamationmark.octagon.fill", Ink.red, .white)
        }
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 8, weight: .black))
            Text(title)
                .font(.system(size: 10, weight: .bold))
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background(fill, in: .capsule)
        .fixedSize()
        .accessibilityElement()
        .accessibilityLabel("Memory pressure \(title.lowercased())")
        .help("Memory pressure: how hard macOS has to work to find room")
    }
}

struct NodeIcon: View {
    let icon: MemoryNode.Icon
    var size: CGFloat = 18

    var body: some View {
        Group {
            switch icon {
            case .symbol(let name):
                Image(systemName: name)
                    .font(.system(size: size * 0.66, weight: .semibold))
                    .foregroundStyle(Ink.text)
            case .app(let path):
                Image(nsImage: Self.image(path))
                    .resizable()
            case .none:
                Color.clear
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private static var images: [String: NSImage] = [:]

    private static func image(_ path: String) -> NSImage {
        if let known = images[path] { return known }
        let image = NSWorkspace.shared.icon(forFile: path)
        images[path] = image
        return image
    }
}

extension Text {
    /// Wide, heavy, uppercase.
    func title(_ size: CGFloat) -> some View {
        font(.system(size: size, weight: .heavy).width(.expanded))
            .foregroundStyle(Ink.text)
    }
}
