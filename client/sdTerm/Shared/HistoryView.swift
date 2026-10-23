//
//  @file        HistoryView.swift
//  @description History (design ROUND3.md §6): the commands run in every shell open on this device, newest first, in
//               sections by day — each with how it ended, its host and folder, how long it ran and when — filtered by
//               host or to the failed ones, searched; a chosen one run again in the pane in use, or copied; and Clear
//               History.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  The commands are CommandHistory's: shell integration's, kept on this device only for 30 days (DESIGN.md §6). Run
//  Again sends the command to the pane in use as the snippets do (one paste, then Return) and brings that pane to the
//  front; with no pane in use it is off.
//

import SwiftUI

struct HistoryView: View {
    let history: CommandHistory
    @Binding var search: String
    var showsHeaderSearch = true
    /// The pane a command runs again in: the window's pane in use; nil when there is none.
    let paneInUse: () -> TerminalHandle?
    let runAgain: (String, TerminalHandle) -> Void
    @State private var filter = Filter.all
    @State private var selected: UUID?
    @State private var clearing = false

    enum Filter: Hashable {
        case all, failed
        case host(String)
    }

    var body: some View {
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
        .confirmationDialog("Clear History?", isPresented: $clearing, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) {
                history.clear()
                selected = nil
            }
        } message: {
            Text("Every command recorded on this device is forgotten. Other devices keep their own.")
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("History").font(.system(size: 22, weight: .bold))
                Text("Commands run in every shell, from shell integration").font(.system(size: 12.5)).foregroundStyle(SD.sub)
            }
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
                ForEach(hosts, id: \.self) { chip($0, .host($0)) }
                chip("Failed", .failed)
            }
        }
    }

    /// The hosts commands ran on, most recent first.
    private var hosts: [String] {
        var seen: Set<String> = []
        return history.records.reversed().compactMap { seen.insert($0.host).inserted ? $0.host : nil }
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
            case .host(let host): if record.host != host { return false }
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
                        Text([record.host, record.folder].filter { !$0.isEmpty }.joined(separator: " · "))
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
                    Button("Run Again") {
                        guard let pane = paneInUse() else { return }
                        runAgain(record.command, pane)
                    }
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

    static func duration(_ ms: UInt64) -> String {
        switch ms {
        case ..<1000: return "\(ms) ms"
        case ..<60_000: return String(format: "%.1f s", Double(ms) / 1000)
        case ..<3_600_000: return "\(ms / 60_000) m \(ms % 60_000 / 1000) s"
        default: return "\(ms / 3_600_000) h \(ms % 3_600_000 / 60_000) m"
        }
    }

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
