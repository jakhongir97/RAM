import ServiceManagement
import SwiftUI

/// The desktop card: how full memory is and the five groups that fill it. Click it for everything else.
struct PanelView: View {
    let store: MemoryStore
    let openDetails: () -> Void
    let setKeepOnTop: (Bool) -> Void
    let setButtonsFrame: (CGRect?) -> Void
    @AppStorage("keepOnTop") private var keepOnTop = true
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var isHovering = false

    static let size = CGSize(width: 320, height: 366)
    private static let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if let snapshot = store.snapshot {
                headline(snapshot.memory)
                    .padding(.top, 6)
                PartsBar(memory: snapshot.memory)
                    .padding(.top, 8)
                legend(snapshot.memory)
                    .padding(.top, 12)
                Ink.line
                    .frame(height: 1)
                    .padding(.vertical, 12)
                groups(snapshot)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Ink.card, in: Self.shape)
        .overlay(Self.shape.strokeBorder(Ink.line))
        .contentShape(Self.shape)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) { isHovering = hovering }
            // It can also be changed in System Settings.
            if hovering { openAtLogin = SMAppService.mainApp.status == .enabled }
        }
        .contextMenu {
            Button("Open Details", action: openDetails)
            Divider()
            Toggle("Keep on Top", isOn: $keepOnTop)
            Toggle("Open at Login", isOn: Binding { openAtLogin } set: { setOpenAtLogin($0) })
            Divider()
            Button("Quit RAM") { NSApp.terminate(nil) }
        }
        .onChange(of: keepOnTop) { _, onTop in setKeepOnTop(onTop) }
        .accessibilityAction(named: "Open Details", openDetails)
    }

    private func setOpenAtLogin(_ on: Bool) {
        try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
        // macOS can refuse, so show what it says now.
        openAtLogin = SMAppService.mainApp.status == .enabled
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("RAM").title(13)
            Spacer()
            // The buttons take the place of the status while the pointer is on the card.
            if isHovering {
                HStack(spacing: 4) {
                    RoundButton(symbol: keepOnTop ? "pin.fill" : "pin", isOn: keepOnTop) { keepOnTop.toggle() }
                        .help(keepOnTop ? "Stop keeping on top" : "Keep on top of other windows")
                    RoundButton(symbol: "xmark") { NSApp.terminate(nil) }
                        .help("Quit RAM")
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { setButtonsFrame($0) }
                .onDisappear { setButtonsFrame(nil) }
                .transition(.opacity)
            } else if let memory = store.snapshot?.memory {
                PressurePill(pressure: memory.pressure)
                    .transition(.opacity)
            }
        }
        .frame(height: 20)
    }

    private func headline(_ memory: SystemMemory) -> some View {
        let used = Bytes.split(memory.used)
        return HStack(alignment: .lastTextBaseline, spacing: 5) {
            // No rolling digits here: they are redrawn for every frame, too costly for a card that is always there.
            Text(used.number)
                .font(.system(size: 50, weight: .heavy).width(.condensed))
            Text(used.unit)
                .font(.system(size: 20, weight: .heavy).width(.condensed))
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text("used of \(Bytes.installed(memory.total))")
                Text("\(Bytes.text(memory.available)) available")
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Ink.quiet)
        }
        .foregroundStyle(Ink.text)
        .accessibilityElement(children: .combine)
    }

    private func legend(_ memory: SystemMemory) -> some View {
        LazyVGrid(columns: [GridItem(spacing: 16), GridItem()], spacing: 6) {
            ForEach(MemoryPart.allCases) { part in
                LegendItem(name: part.title, bytes: part.bytes(in: memory)) { Swatch(color: part.color) }
            }
            LegendItem(name: "Swap", bytes: memory.swapUsed) {
                Image(systemName: "internaldrive.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(Ink.quiet)
                    .frame(width: 9)
            }
            .help("Memory moved to the disk because RAM ran out")
        }
    }

    private func groups(_ snapshot: Snapshot) -> some View {
        let shown = snapshot.groups.prefix(5)
        let used = max(snapshot.memory.used, 1)
        let rest = snapshot.memory.used.minus(shown.reduce(0) { $0 + $1.ram })
        return VStack(spacing: 9) {
            ForEach(shown) { group in
                PanelRow(name: group.name, icon: group.icon, ram: group.ram, share: Double(group.ram) / Double(used))
            }
            if !shown.isEmpty {
                PanelRow(name: "Everything else", icon: .symbol("ellipsis"), ram: rest, share: Double(rest) / Double(used))
            }
        }
        .animation(.snappy, value: shown.map(\.id))
    }
}

private struct LegendItem<Key: View>: View {
    let name: String
    let bytes: UInt64
    @ViewBuilder let key: Key

    var body: some View {
        HStack(spacing: 0) {
            key
                .padding(.trailing, 6)
            Text(name)
                .foregroundStyle(Ink.quiet)
            Spacer(minLength: 5)
            Text(Bytes.text(bytes))
                .foregroundStyle(Ink.text)
                .monospacedDigit()
        }
        .font(.system(size: 11, weight: .medium))
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .accessibilityElement(children: .combine)
    }
}

private struct PanelRow: View {
    let name: String
    let icon: MemoryNode.Icon
    let ram: UInt64
    let share: Double

    var body: some View {
        HStack(spacing: 8) {
            NodeIcon(icon: icon, size: 16)
            Text(name)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            ShareBar(share: share)
                .frame(width: 64)
            Text(Bytes.text(ram))
                .monospacedDigit()
                .frame(width: 58, alignment: .trailing)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(Ink.text)
        .frame(height: 16)
        .accessibilityElement(children: .combine)
    }
}

/// White while on.
private struct RoundButton: View {
    let symbol: String
    var isOn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(isOn ? Ink.card : Ink.text)
                .frame(width: 20, height: 20)
                .background(isOn ? Ink.text : Ink.raised, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(PressStyle())
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}
