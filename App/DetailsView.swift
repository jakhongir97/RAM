import SwiftUI

/// The full picture: every part of RAM, how it changed, and which app, simulator or tool has it.
struct DetailsView: View {
    let store: MemoryStore
    @AppStorage("historyRange") private var range = HistoryRange.tenMinutes
    @State private var sort = Column.ram
    @State private var expanded: Set<String> = ["simulators"]
    @State private var search = ""
    /// Row order while the pointer is on the table, so a row never moves away under a click.
    @State private var heldOrder: [String: Int] = [:]
    @FocusState private var isSearching: Bool

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            if let snapshot = store.snapshot {
                ScrollView {
                    VStack(spacing: 0) {
                        VStack(spacing: 12) {
                            SummaryCard(memory: snapshot.memory)
                            HStack(spacing: 12) {
                                historyCard(snapshot)
                                NumbersCard(snapshot: snapshot, rates: store.rates)
                                    .frame(width: 300)
                            }
                            .frame(height: 276)
                        }
                        .padding(.bottom, 12)
                        table(snapshot)
                    }
                    .padding([.horizontal, .bottom], 20)
                }
                .scrollEdgeEffectHidden()
                .clipped()
            } else {
                Spacer()
            }
        }
        .background(Ink.page)
        .ignoresSafeArea(edges: .top)
    }

    private var titleBar: some View {
        HStack(spacing: 10) {
            Text("RAM").title(15)
            if let memory = store.snapshot?.memory { PressurePill(pressure: memory.pressure) }
            Spacer()
        }
        // Clear of the window buttons.
        .padding(.leading, 98)
        .frame(height: 52)
    }

    // MARK: - History

    private func historyCard(_ snapshot: Snapshot) -> some View {
        let columns = store.history.columns(range, until: snapshot.date)
        let fullest = columns.compactMap(\.sample).max { $0.used < $1.used }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("HISTORY").title(12)
                if let fullest {
                    Text("Highest \(Bytes.text(fullest.used)) at \(fullest.time, format: .dateTime.hour().minute())")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Ink.quiet)
                        .lineLimit(1)
                }
                Spacer()
                RangePicker(range: $range)
            }
            HistoryChart(columns: columns, range: range, total: snapshot.memory.total)
        }
        .padding(18)
        .card()
    }

    // MARK: - Table

    enum Column: CaseIterable {
        case ram, full, compressed, graphics, peak

        var title: String {
            switch self {
            case .ram: "IN RAM NOW"
            case .full: "FULL SIZE"
            case .compressed: "SQUEEZED"
            case .graphics: "GRAPHICS"
            case .peak: "PEAK"
            }
        }

        var help: String {
            switch self {
            case .ram: "RAM taken right now. Compressed memory counts at the Mac's average squeezed size. All rows add up to the used total."
            case .full: "Size before compression. This is the Memory column in Activity Monitor."
            case .compressed: "How much of the full size is compressed right now."
            case .graphics: "How much of the full size is for graphics."
            case .peak: "The largest full size since the process started."
            }
        }

        func value(_ node: MemoryNode) -> UInt64 {
            switch self {
            case .ram: node.ram
            case .full: node.usage.footprint
            case .compressed: node.usage.compressed
            case .graphics: node.usage.graphics
            case .peak: node.usage.peak
            }
        }
    }

    struct Row: Identifiable {
        let node: MemoryNode
        let depth: Int
        let isOpen: Bool
        var id: String { node.id }
        var height: CGFloat { depth == 0 ? 34 : 28 }
    }

    @ViewBuilder
    private func table(_ snapshot: Snapshot) -> some View {
        let rows = rows(snapshot.groups, depth: 0)
        let used = max(snapshot.memory.used, 1)
        tableHeader(snapshot)
            // Stays under the title bar while the rows scroll. Not a pinned section: that needs a lazy page, which goes
            // blank when the list gets shorter while it is scrolled down.
            .visualEffect { header, page in header.offset(y: max(0, -page.frame(in: .scrollView).minY)) }
            .zIndex(1)
        VStack(spacing: 0) {
            // Lazy, because a group can hold hundreds of processes. The height is exact, so the page never has to guess.
            LazyVStack(spacing: 0) {
                ForEach(rows) { row in
                    TableRow(row: row, share: Double(row.node.ram) / Double(used)) { toggle(row.node.id, in: snapshot) }
                }
            }
            .frame(height: rows.reduce(0) { $0 + $1.height }, alignment: .top)
            .onHover { heldOrder = $0 ? order(rows) : [:] }
            if rows.isEmpty {
                Text("Nothing called “\(search)” is running.")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Ink.quiet)
                    .frame(height: 60)
            } else if search.isEmpty {
                total(snapshot)
            }
        }
        .padding([.horizontal, .bottom], 8)
        .background(Ink.card, in: .rect(bottomLeadingRadius: 18, bottomTrailingRadius: 18))
    }

    private func tableHeader(_ snapshot: Snapshot) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text("WHERE IT GOES").title(12)
                Text("\(snapshot.processes.formatted()) processes")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Ink.quiet)
                Spacer()
                searchField
            }
            HStack(spacing: 0) {
                Text("NAME")
                    .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(Column.allCases, id: \.self) { column in
                    Button {
                        heldOrder = [:]
                        sort = column
                    } label: {
                        HStack(spacing: 3) {
                            if sort == column {
                                Image(systemName: "arrow.down")
                                    .font(.system(size: 8, weight: .black))
                            }
                            Text(column.title)
                        }
                        .foregroundStyle(sort == column ? Ink.text : Ink.quiet)
                        .frame(width: TableRow.cellWidth, height: 20, alignment: .trailing)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(column.help)
                    .accessibilityAddTraits(sort == column ? .isSelected : [])
                }
            }
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(Ink.quiet)
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 6)
        .background(Ink.card, in: .rect(topLeadingRadius: 18, topTrailingRadius: 18))
        .background(Ink.page)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Ink.quiet)
            TextField("Find an app or process", text: $search)
                .textFieldStyle(.plain)
                .focused($isSearching)
                .onExitCommand { search = "" }
            if !search.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { search = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(Ink.quiet)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(Ink.text)
        .padding(.horizontal, 10)
        .frame(width: 230, height: 26)
        .background(Ink.raised, in: .capsule)
        .contentShape(.capsule)
        .onTapGesture { isSearching = true }
        .background {
            Button("Find") { isSearching = true }
                .keyboardShortcut("f")
                .hidden()
        }
    }

    private func total(_ snapshot: Snapshot) -> some View {
        VStack(spacing: 0) {
            Ink.line
                .frame(height: 1)
                .padding(.horizontal, 10)
            HStack(spacing: 0) {
                Text("Total used")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(Bytes.text(snapshot.memory.used, digits: 2))
                    .monospacedDigit()
                    .frame(width: TableRow.cellWidth, alignment: .trailing)
                // The other columns count compressed memory at full size, so they do not add up to real RAM.
                Color.clear
                    .frame(width: TableRow.cellWidth * CGFloat(Column.allCases.count - 1), height: 1)
            }
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(Ink.text)
            .padding(.horizontal, 10)
            .frame(height: 38)
        }
        .padding(.top, 4)
    }

    // MARK: - Rows

    /// - Parameter inside: the group around these nodes matches the search, so all of them belong in the result.
    private func rows(_ nodes: [MemoryNode], depth: Int, inside: Bool = false) -> [Row] {
        var rows: [Row] = []
        for node in sorted(nodes) {
            if inside || search.isEmpty || matches(node) {
                let isOpen = expanded.contains(node.id) && !node.children.isEmpty
                rows.append(Row(node: node, depth: depth, isOpen: isOpen))
                if isOpen { rows += self.rows(node.children, depth: depth + 1, inside: true) }
            } else {
                // Keep the group a match sits in, so it is clear whose process it is.
                let inside = self.rows(node.children, depth: depth + 1)
                if !inside.isEmpty { rows += [Row(node: node, depth: depth, isOpen: true)] + inside }
            }
        }
        return rows
    }

    private func matches(_ node: MemoryNode) -> Bool {
        node.name.localizedStandardContains(search) || node.detail.localizedStandardContains(search)
    }

    private func sorted(_ nodes: [MemoryNode]) -> [MemoryNode] {
        nodes.sorted { first, second in
            switch (heldOrder[first.id], heldOrder[second.id]) {
            case (let first?, let second?): return first < second
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil):
                let (left, right) = (sort.value(first), sort.value(second))
                return left == right ? first.ram > second.ram : left > right
            }
        }
    }

    private func order(_ rows: [Row]) -> [String: Int] {
        Dictionary(rows.enumerated().map { ($1.id, $0) }) { first, _ in first }
    }

    private func toggle(_ id: String, in snapshot: Snapshot) {
        withAnimation(.snappy(duration: 0.25)) {
            expanded.formSymmetricDifference([id])
            heldOrder = order(rows(snapshot.groups, depth: 0))
        }
    }
}

// MARK: - Cards

private struct SummaryCard: View {
    let memory: SystemMemory

    var body: some View {
        let used = Bytes.split(memory.used)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .lastTextBaseline, spacing: 8) {
                Text(used.number)
                    .font(.system(size: 76, weight: .heavy).width(.condensed))
                Text(used.unit)
                    .font(.system(size: 30, weight: .heavy).width(.condensed))
                Text("used of \(Bytes.installed(memory.total))")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Ink.quiet)
                    .help("Activity Monitor shows more. It also counts app memory macOS may drop, and the part kept by the hardware.")
                Spacer()
                Text(verdict)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Ink.quiet)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 340, alignment: .trailing)
            }
            // No animations here: with a reading every two seconds they never rest, and took a quarter of a processor core.
            PartsBar(memory: memory, height: 14)
            HStack(alignment: .top, spacing: 14) {
                ForEach(MemoryPart.allCases) { part in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Swatch(color: part.color)
                            Text(part.title)
                                .font(.system(size: 12, weight: .semibold))
                        }
                        Text(Bytes.text(part.bytes(in: memory)))
                            .font(.system(size: 22, weight: .heavy).width(.condensed))
                        Text(part.meaning(in: memory))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Ink.quiet)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .foregroundStyle(Ink.text)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 18)
        .card()
    }

    private var verdict: String {
        switch memory.pressure {
        case .normal where memory.swapUsed > 0:
            "Fine right now, but \(Bytes.text(memory.swapUsed)) had to move to the disk."
        case .normal:
            "Fine right now. Apps can still take \(Bytes.text(memory.available))."
        case .high:
            "Getting tight. macOS is squeezing memory harder to make room."
        case .critical:
            "Almost full. Apps will be slow until something big below is closed."
        }
    }
}

private struct NumbersCard: View {
    let snapshot: Snapshot
    let rates: MemoryStore.Rates

    var body: some View {
        let memory = snapshot.memory
        VStack(alignment: .leading, spacing: 0) {
            Text("NUMBERS").title(12)
                .frame(height: 24)
            Spacer(minLength: 6)
            row("Available", Bytes.text(memory.available, digits: 2), "Free plus cached: what apps can take at once")
            row("Compressed from", Bytes.text(memory.squeezed, digits: 2), "What compressed memory would take without squeezing")
            row("Kept by the hardware", Bytes.text(memory.reserved, digits: 2), "Never available to macOS")
            row("Swap on disk", Bytes.text(memory.swapUsed, digits: 2), "Memory moved to the disk because RAM ran out")
            row("Swapped out since start", Bytes.text(memory.totalSwappedOut, digits: 2), "Everything written to swap since the Mac started")
            row("Compressing now", "\(Bytes.text(UInt64(rates.compressing)))/s", "A high number for long means RAM is short")
            row("Decompressing now", "\(Bytes.text(UInt64(rates.decompressing)))/s", "Apps asking for memory that was squeezed")
            row("Reading swap now", "\(Bytes.text(UInt64(rates.swappingIn)))/s", "This is what makes a Mac feel slow")
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
    }

    private func row(_ name: String, _ value: String, _ help: String) -> some View {
        HStack {
            Text(name)
                .foregroundStyle(Ink.quiet)
            Spacer()
            Text(value)
                .foregroundStyle(Ink.text)
                .monospacedDigit()
        }
        .font(.system(size: 12, weight: .medium))
        .frame(height: 25)
        .contentShape(Rectangle())
        .help(help)
        .accessibilityElement(children: .combine)
    }
}

private struct RangePicker: View {
    @Binding var range: HistoryRange

    var body: some View {
        HStack(spacing: 2) {
            ForEach(HistoryRange.allCases) { option in
                Button { range = option } label: {
                    Text(option.rawValue)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(range == option ? Ink.card : Ink.quiet)
                        .padding(.horizontal, 10)
                        .frame(height: 20)
                        .background(range == option ? Ink.text : .clear, in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(range == option ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Ink.raised, in: .capsule)
        .animation(.snappy(duration: 0.2), value: range)
    }
}

private struct TableRow: View {
    let row: DetailsView.Row
    let share: Double
    let toggle: () -> Void
    @State private var isHovering = false

    static let cellWidth: CGFloat = 92

    var body: some View {
        let node = row.node
        Button(action: node.children.isEmpty ? {} : toggle) {
            HStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .black))
                        .rotationEffect(.degrees(row.isOpen ? 90 : 0))
                        .opacity(node.children.isEmpty ? 0 : 1)
                        .frame(width: 10)
                    if node.icon != .none { NodeIcon(icon: node.icon) }
                    Text(node.name)
                        .font(.system(size: 12, weight: node.children.isEmpty && row.depth > 0 ? .medium : .semibold))
                        .layoutPriority(1)
                    Text(node.detail)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Ink.quiet)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    if row.depth == 0 {
                        ShareBar(share: share)
                            .frame(width: 90)
                    }
                }
                .lineLimit(1)
                .padding(.leading, CGFloat(row.depth) * 20)
                ForEach(DetailsView.Column.allCases, id: \.self) { column in
                    let value = column.value(node)
                    Text(value > 0 ? Bytes.text(value, digits: 2) : "–")
                        .font(.system(size: 12, weight: column == .ram ? .bold : .medium))
                        .foregroundStyle(column == .ram ? Ink.text : Ink.quiet)
                        .monospacedDigit()
                        .frame(width: Self.cellWidth, alignment: .trailing)
                        .accessibilityLabel("\(column.title) \(value > 0 ? Bytes.text(value, digits: 2) : "none")")
                }
            }
            .foregroundStyle(Ink.text)
            .padding(.horizontal, 10)
            .frame(height: row.height)
            .background(isHovering ? Ink.raised : .clear, in: .rect(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(node.path ?? "")
        .contextMenu {
            if let pid = node.pid {
                Button("Copy Process ID") { copy("\(pid)") }
            }
            if let path = node.path, !path.isEmpty {
                Button("Copy Path") { copy(path) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)]) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(node.children.isEmpty ? "" : row.isOpen ? "Hides its processes" : "Shows its processes")
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private extension View {
    func card() -> some View {
        background(Ink.card, in: .rect(cornerRadius: 18))
    }
}
