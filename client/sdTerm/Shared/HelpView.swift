//
//  @file        HelpView.swift
//  @description The Help page (Docs/design/04-APP.md §7), after SiliconDesk's Help Viewer: beside the page, a search
//               field over the list of documents in their groups (Using SpectaShell, Guides, Reference); the page is
//               the document drawn from its Markdown, with Back and Forward above it, its links followed in place and
//               its headings reached by them.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-27
//  @lastUpdated 2026-10-30
//
//  Reached from the sidebar's foot (the iPad and the Mac), from Settings on the iPhone, and from the Help menu: the
//  Mac's SpectaShell Help and the iPad's, both Command-?. The documents are Docs/help (BundledHelp); the search keeps
//  the documents whose title or text holds every word typed, as SiliconDesk's does — the answer to "where is the
//  listing key" is usually in a paragraph, not a title.
//
//  On the iPhone the page is pushed from Settings: the list is a grouped list with the navigation bar's search, and a
//  document is pushed over it, with Back and Forward in its bar.
//
//  A link to a web page goes to the system's browser; a link to a Markdown file the help does not hold (a design
//  document of the repository) is said so in an alert rather than shown as an empty page.
//

import HelpBook
import SwiftUI

struct HelpView: View {
    let navigation: HelpNavigation
    @Binding var search: String
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var reading = false
    #endif
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if let library = BundledHelp.library {
                #if os(iOS)
                if sizeClass == .compact { compact(library) } else { regular(library) }
                #else
                regular(library)
                #endif
            } else {
                Text("Help is not in this build.").font(.system(size: 13)).foregroundStyle(SD.sub)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .alert("Not in Help", isPresented: Binding(get: { navigation.missing != nil },
                                                   set: { if !$0 { navigation.missing = nil } })) {
            Button("OK") { navigation.missing = nil }
        } message: {
            Text("“\(navigation.missing ?? "")” is a document of \(AppName.shown)'s source, not of its help.")
        }
        .accessibilityIdentifier("help.page")
    }

    // MARK: The iPad and the Mac

    private func regular(_ library: HelpLibrary) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                SDSearchField(prompt: "Search Help", text: $search, height: 32)
                ScrollView {
                    contents(library).padding(.bottom, 12)
                }
            }
            .padding(.top, 14).padding(.horizontal, 12)
            .frame(width: 250)
            .background(SD.bg)
            Rectangle().fill(SD.sep).frame(width: 1)
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    backForward(library)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16).frame(height: 44)
                .overlay(alignment: .bottom) { Rectangle().fill(SD.sep).frame(height: 1) }
                reader(library)
            }
            .background(SD.win)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The groups and their documents, narrowed by the search.
    private func contents(_ library: HelpLibrary) -> some View {
        let groups = library.matching(search)
        let shown = navigation.current(in: library)?.file
        return VStack(alignment: .leading, spacing: 2) {
            if groups.isEmpty {
                Text("No document holds “\(search)”.").font(.system(size: 12.5)).foregroundStyle(SD.sub)
                    .padding(.horizontal, 8).padding(.top, 6)
            }
            ForEach(groups) { group in
                Text(group.name).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(SD.faint)
                    .padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 4)
                ForEach(group.documents) { document in
                    Button {
                        navigation.show(HelpPlace(file: document.file, anchor: nil), in: library)
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: "doc.text").font(.system(size: 12.5))
                                .foregroundStyle(shown == document.file ? SD.tint : SD.sub).frame(width: 16)
                            Text(document.title).font(.system(size: 13)).foregroundStyle(SD.text).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8).frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(shown == document.file ? SD.sel : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("help.document.\(document.file)")
                }
            }
        }
    }

    private func backForward(_ library: HelpLibrary) -> some View {
        HStack(spacing: 4) {
            Button { navigation.goBack(in: library) } label: {
                Image(systemName: "chevron.left").frame(width: 30, height: 28).contentShape(Rectangle())
            }
            .disabled(navigation.back.isEmpty)
            .accessibilityLabel("Back")
            .help("Back")
            Button { navigation.goForward(in: library) } label: {
                Image(systemName: "chevron.right").frame(width: 30, height: 28).contentShape(Rectangle())
            }
            .disabled(navigation.forward.isEmpty)
            .accessibilityLabel("Forward")
            .help("Forward")
        }
        .buttonStyle(.plain)
        .font(.system(size: 15, weight: .medium))
        .foregroundStyle(SD.tint)
    }

    // MARK: The document

    /// The document shown, scrolled to its heading whenever a place is shown.
    private func reader(_ library: HelpLibrary) -> some View {
        let place = navigation.current(in: library)
        let document = place.flatMap { library.document($0.file) }
        return ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(Array((document?.blocks ?? []).enumerated()), id: \.offset) { index, block in
                        HelpBlockView(block: block, depth: 0, base: BundledHelp.folder).id(index)
                    }
                }
                .padding(.horizontal, 28).padding(.vertical, 20)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .environment(\.openURL, OpenURLAction { url in
                if let outside = navigation.follow(url.absoluteString, in: library) { openURL(outside) }
                return .handled
            })
            .onChange(of: navigation.serial, initial: true) {
                let target = place?.anchor.flatMap { MarkdownDocument.index(of: $0, in: document?.blocks ?? []) } ?? 0
                withAnimation(place?.anchor == nil ? nil : .default) { scroller.scrollTo(target, anchor: .top) }
            }
        }
        .id(document?.file)
    }

    // MARK: The iPhone

    #if os(iOS)
    private func compact(_ library: HelpLibrary) -> some View {
        List {
            ForEach(library.matching(search)) { group in
                Section(group.name) {
                    ForEach(group.documents) { document in
                        Button {
                            navigation.show(HelpPlace(file: document.file, anchor: nil), in: library)
                            reading = true
                        } label: {
                            Label(document.title, systemImage: "doc.text").foregroundStyle(SD.text)
                        }
                        .accessibilityIdentifier("help.document.\(document.file)")
                    }
                }
            }
        }
        .navigationTitle("Help")
        .searchable(text: $search, prompt: "Search Help")
        .navigationDestination(isPresented: $reading) {
            reader(library)
                .background(SD.win)
                .navigationTitle(navigation.current(in: library).flatMap { library.document($0.file)?.title } ?? "Help")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) { backForward(library) }
                }
        }
    }
    #endif
}
