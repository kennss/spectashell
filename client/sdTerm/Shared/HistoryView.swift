//
//  @file        HistoryView.swift
//  @description History (design ROUND3.md §6): the commands run in every shell open on this device, newest first, in
//               sections by day — each with how it ended, its host and folder, how long it ran and when — filtered by
//               host or to the failed ones, searched; a chosen one run again in the pane in use, or copied; and Clear
//               History.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-25
//
//  The commands are CommandHistory's: shell integration's, kept on this device only for 30 days (DESIGN.md §6). Run
//  Again sends the command to the pane in use as the snippets do (one paste, then Return) and brings that pane to the
//  front; with no pane in use it is off.
//
//  A command's host is its saved host when it has one, by its id, under that host's name now (a host renamed keeps its
//  commands together); a command recorded by the place it was written as before (an alias of ~/.ssh/config, an
//  address) is matched to the saved host that place goes to, so one machine is one chip (2026-10-25: "CalidaLab" and
//  "calidalab" were two). Failed is another kind of filter than the hosts, set apart after them.
//
//  On the iPhone (a compact width) the page is pushed from Settings: the navigation bar holds its title, search and
//  Clear History…; the filter chips head an inset grouped list of the days; tapping a command offers Run Again and
//  Copy in an action sheet, and a long press the same in its menu.
//

import SwiftUI

struct HistoryView: View {
    let history: CommandHistory
    /// The book, for each command's saved host.
    let connect: ConnectModel
    @Binding var search: String
    var showsHeaderSearch = true
    /// The pane a command runs again in: the window's pane in use; nil when there is none.
    let paneInUse: () -> TerminalHandle?
    let runAgain: (String, TerminalHandle) -> Void
    @State private var filter = Filter.all
    @State private var selected: UUID?
    @State private var clearing = false
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The command whose actions the action sheet offers.
    @State private var chosen: CommandRecord?
    #endif

    enum Filter: Hashable {
        case all, failed
        /// A host by its key (`place(of:)`).
        case host(String)
    }

    /// Where a command ran, as History groups it: a key — the saved host's id, else the place as written — and the name
    /// shown.
    private func place(of record: CommandRecord) -> (key: String, name: String) {
        let saved = record.hostID.flatMap { connect.book[$0] } ?? connect.savedHost(written: record.host)
        if let saved { return ("id:" + saved.id.uuidString, saved.title) }
        return ("place:" + record.host, record.host)
    }

    private static let subtitle = "Commands run in every shell, from shell integration"

    var body: some View {
        page
            .confirmationDialog("Clear History?", isPresented: $clearing, titleVisibility: .visible) {
                Button("Clear History", role: .destructive) {
                    history.clear()
                    selected = nil
                }
            } message: {
                Text("Every command recorded on this device is forgotten. Other devices keep their own.")
            }
    }

    @ViewBuilder private var page: some View {
        #if os(iOS)
        if sizeClass == .compact { compact } else { regular }
        #else
        regular
        #endif
    }

    private var regular: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 12)
            chips.padding(.horizontal, 24).padding(.bottom, 12)
            if history.records.isEmpty {
                empty
            } else {
                list
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SD.bg)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            PageHeading(title: "History", subtitle: Self.subtitle)
            Spacer(minLength: 12)
            if showsHeaderSearch {
                SDSearchField(prompt: "Search commands", text: $search, height: 34).frame(width: 240)
            }
            Button("Clear History…") { clearing = true }
                .buttonStyle(.sdSecondary)
                .disabled(history.records.isEmpty)
        }
    }

    // MARK: Filters

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All hosts", .all)
                ForEach(hosts, id: \.key) { chip($0.name, .host($0.key)) }
                // How a command ended is another kind of filter than where it ran.
                Rectangle().fill(SD.sep).frame(width: 1, height: 18).padding(.horizontal, 4)
                chip("Failed", .failed)
            }
        }
    }

    /// The hosts commands ran on, most recent first, each once.
    private var hosts: [(key: String, name: String)] {
        var seen: Set<String> = []
        return history.records.reversed().map(place(of:)).filter { seen.insert($0.key).inserted }
    }

    private func chip(_ title: String, _ value: Filter) -> some View {
        let on = filter == value
        return Button { filter = value } label: {
            Text(title).font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(on ? SD.bg : SD.sub)
                .padding(.horizontal, 12).frame(height: 30)
                .background(Capsule().fill(on ? SD.text : SD.field))
        }
        .buttonStyle(.plain)
    }

    // MARK: List

    private var shown: [CommandRecord] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return history.records.reversed().filter { record in
            switch filter {
            case .all: break
            case .failed: if !record.failed { return false }
            case .host(let key): if place(of: record).key != key { return false }
            }
            return query.isEmpty || record.command.localizedCaseInsensitiveContains(query)
                || record.folder.localizedCaseInsensitiveContains(query)
        }
    }

    /// The records by day, newest day first.
    private var days: [(day: Date, records: [CommandRecord])] {
        let calendar = Calendar.current
        var out: [(day: Date, records: [CommandRecord])] = []
        for record in shown {
            let day = calendar.startOfDay(for: record.finished)
            if out.last?.day == day { out[out.count - 1].records.append(record) } else { out.append((day, [record])) }
        }
        return out
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if shown.isEmpty {
                    Text("No command matches.").font(.system(size: 13)).foregroundStyle(SD.faint).padding(.top, 8)
                }
                ForEach(days, id: \.day) { day in
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeading(title: dayTitle(day.day))
                        VStack(spacing: 0) {
                            ForEach(Array(day.records.enumerated()), id: \.element.id) { index, record in
                                if index > 0 { Rectangle().fill(SD.sep).frame(height: 0.5).padding(.leading, 40) }
                                row(record)
                            }
                        }
                        .sdCard()
                    }
                }
            }
            .padding(.horizontal, 24).padding(.bottom, 24)
        }
    }

    private func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(date: .abbreviated, time: .omitted)
    }

    private func row(_ record: CommandRecord) -> some View {
        let open = selected == record.id
        return VStack(alignment: .leading, spacing: 8) {
            Button { selected = open ? nil : record.id } label: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(record.failed ? "✗" : "✓").font(.system(size: 12, weight: .bold))
                        .foregroundStyle(record.failed ? SD.red : SD.tint).frame(width: 14)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.command).font(.system(size: 13.5, design: .monospaced)).lineLimit(open ? nil : 1)
                            .truncationMode(.tail)
                        Text([place(of: record).name, record.folder].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.system(size: 11.5)).foregroundStyle(SD.sub).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(record.durationMs.map(Self.duration) ?? "").font(.system(size: 12)).foregroundStyle(SD.sub)
                        .frame(width: 70, alignment: .trailing)
                    Text(record.finished.formatted(date: .omitted, time: .shortened)).font(.system(size: 12))
                        .foregroundStyle(SD.faint).frame(width: 56, alignment: .trailing)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("history.\(record.command)")
            if open {
                HStack(spacing: 8) {
                    Button("Run Again") { run(record) }
                    .buttonStyle(SDButtonStyle(kind: .primary, height: 28))
                    .disabled(paneInUse() == nil)
                    .help(paneInUse() == nil ? "Open a shell to run it in" : "Run it in the pane in use")
                    Button("Copy") { Clipboard.copy(record.command) }
                        .buttonStyle(SDButtonStyle(kind: .secondary, height: 28))
                }
                .padding(.leading, 26)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(open ? SD.sel : .clear)
    }

    /// Runs the command again in the pane in use, if there still is one.
    private func run(_ record: CommandRecord) {
        guard let pane = paneInUse() else { return }
        runAgain(record.command, pane)
    }

    static func duration(_ ms: UInt64) -> String {
        switch ms {
        case ..<1000: return "\(ms) ms"
        case ..<60_000: return String(format: "%.1f s", Double(ms) / 1000)
        case ..<3_600_000: return "\(ms / 60_000) m \(ms % 60_000 / 1000) s"
        default: return "\(ms / 3_600_000) h \(ms % 3_600_000 / 60_000) m"
        }
    }

    // MARK: Compact (iPhone)

    #if os(iOS)
    private var compact: some View {
        Group {
            if history.records.isEmpty {
                empty
            } else {
                compactList
            }
        }
        .scrollContentBackground(.hidden)
        .background(SD.bg)
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $search, prompt: "Search commands")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) { clearing = true } label: {
                    Label("Clear History…", systemImage: "trash")
                }
                .disabled(history.records.isEmpty)
            }
        }
    }

    private var compactList: some View {
        List {
            // The chips head the list, so they scroll away with it; with nothing shown the section says so.
            Section {
                if shown.isEmpty {
                    Text("No command matches.").font(.system(size: 15)).foregroundStyle(SD.faint)
                        .listRowBackground(SD.card)
                }
            } header: {
                VStack(alignment: .leading, spacing: 12) {
                    Text(Self.subtitle).font(.system(size: 13)).foregroundStyle(SD.sub)
                    chips
                }
                .textCase(nil)
                .padding(.bottom, 4)
            }
            ForEach(days, id: \.day) { day in
                Section {
                    ForEach(day.records) { record in
                        compactRow(record)
                    }
                } header: {
                    SectionHeading(title: dayTitle(day.day)).textCase(nil)
                }
            }
        }
        .listStyle(.insetGrouped)
        .listRowSeparatorTint(SD.sep)
        .confirmationDialog(chosen?.command ?? "",
                            isPresented: Binding { chosen != nil } set: { if !$0 { chosen = nil } },
                            titleVisibility: .visible, presenting: chosen) { record in
            // Without a pane in use Run Again has nowhere to go, so it is left out and the message says why.
            if paneInUse() != nil { Button("Run Again") { run(record) } }
            Button("Copy") { Clipboard.copy(record.command) }
        } message: { _ in
            if paneInUse() == nil { Text("Open a shell to run it in.") }
        }
    }

    /// A command: its mark, the command on up to two lines, and where, how long and when under it.
    private func compactRow(_ record: CommandRecord) -> some View {
        let whereRan = [place(of: record).name, record.folder].filter { !$0.isEmpty }.joined(separator: " · ")
        return Button { chosen = record } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(record.failed ? "✗" : "✓").font(.system(size: 12, weight: .bold))
                    .foregroundStyle(record.failed ? SD.red : SD.tint).frame(width: 14)
                VStack(alignment: .leading, spacing: 3) {
                    Text(record.command).font(.system(size: 15, design: .monospaced)).foregroundStyle(SD.text)
                        .lineLimit(2).truncationMode(.tail)
                    // Where it ran gives way to how long and when, which stay whole.
                    HStack(spacing: 0) {
                        if !whereRan.isEmpty {
                            Text(whereRan).lineLimit(1).truncationMode(.middle)
                            Text(" · ")
                        }
                        Text([record.durationMs.map(Self.duration),
                              record.finished.formatted(date: .omitted, time: .shortened)].compactMap { $0 }
                            .joined(separator: " · "))
                            .lineLimit(1).layoutPriority(1)
                    }
                    .font(.system(size: 12.5)).foregroundStyle(SD.sub)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("history.\(record.command)")
        .listRowBackground(SD.card)
        .contextMenu {
            Button("Run Again", systemImage: "arrow.clockwise") { run(record) }.disabled(paneInUse() == nil)
            Button("Copy", systemImage: "doc.on.doc") { Clipboard.copy(record.command) }
        }
    }
    #endif

    private var empty: some View {
        VStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(SD.tintSoft).frame(width: 64, height: 64)
                .overlay(Image(systemName: "clock.arrow.circlepath").font(.system(size: 26)).foregroundStyle(SD.tint))
            Text("No commands yet").font(.system(size: 22, weight: .bold))
            Text("Commands appear here as they end, in shells with shell integration. They stay on this device for 30 days.")
                .font(.system(size: 14)).foregroundStyle(SD.sub).multilineTextAlignment(.center)
        }
        .frame(maxWidth: 440)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
