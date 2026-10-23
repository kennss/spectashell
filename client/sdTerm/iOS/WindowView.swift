//
//  @file        WindowView.swift
//  @description An iPad window (Docs/DESIGN.md §6.1, §6.4): its tab strip when it has more than one tab, the tab in
//               front's panes, a bar with New Connection, the splits, Send to Host and Settings, and what connections
//               ask; with nothing open yet, a way to connect.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  Send to Host uploads files picked from Files or photos from the library into the user's Downloads on the host of
//  the pane in use, and types their paths there, as a drop does (HostFiles.swift, DESIGN.md §5.5) — on an iPad a
//  drag needs a second app on the screen. Photos come in a compatible encoding (JPEG, not HEIC), which a program on
//  the host, Claude Code among them, can read.
//
//  The window's id lives in its scene storage, so iPadOS's own restoration of the scene brings its tabs back
//  (AppModel.window). The keys of the window's commands are TerminalCommands', through the focused window.
//

import Layout
import PhotosUI
import SDCoreBridge
import SwiftUI
import TerminalKit

struct WindowView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase
    @SceneStorage("sdTerm.window") private var windowID = ""
    @State private var model: WindowModel?

    var body: some View {
        Group {
            if let model {
                WindowContent(model: model)
                    .focusedSceneValue(\.window, model)
            } else {
                Color.clear
            }
        }
        .onAppear {
            if windowID.isEmpty { windowID = UUID().uuidString }
            model = app.window(windowID)
        }
        .onChange(of: phase) { _, phase in
            switch phase {
            case .active: app.becameActive(windowID)
            case .background: app.saveNow()
            default: break
            }
        }
    }
}

/// Which sheet a window shows.
enum WindowSheet: String, Identifiable {
    case connect, settings
    var id: String { rawValue }
}

private struct WindowContent: View {
    @Environment(AppModel.self) private var app
    @Environment(TerminalSettingsStore.self) private var settings
    @Bindable var model: WindowModel
    @State private var sheet: WindowSheet?
    /// A host connected to for the first time: whether to keep its shells running is asked first.
    @State private var askKeep: SCDestination?
    @State private var forgetting: UInt64?
    /// What Rename Tab… holds while the user types.
    @State private var newName = ""
    /// Send to Host: the pane the files go to, and the pickers.
    @State private var sendTarget: TerminalHandle?
    @State private var pickingFiles = false
    @State private var pickingPhotos = false
    @State private var photos: [PhotosPickerItem] = []

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if model.tabs.count > 1 { TabStrip(model: model) }
                if let tab = model.currentTab {
                    panes(tab).id(tab.id)
                } else {
                    empty
                }
            }
            .navigationTitle(model.currentTab.map(model.title) ?? "sdTerm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarTitleMenu {
                if let tab = model.currentTab {
                    Button("Rename Tab…", systemImage: "pencil") { model.renaming = tab }
                }
            }
            .toolbar { toolbar }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .connect:
                NavigationStack {
                    ConnectView(model: app.connect, connect: { destination in
                        self.sheet = nil
                        connect(destination)
                    }, cancel: {
                        self.sheet = nil
                    }, session: app.session, openKept: { destination, kept, boot in
                        self.sheet = nil
                        model.adopt(destination, kept, hostBoot: boot)
                    })
                    .navigationTitle("New Connection")
                    .navigationBarTitleDisplayMode(.inline)
                }
            case .settings:
                NavigationStack {
                    SettingsView(store: settings, sync: app.sync)
                        .navigationTitle("Settings")
                        .toolbar { Button("Done") { self.sheet = nil } }
                }
            }
        }
        .alert(keepTitle, isPresented: Binding(get: { askKeep != nil }, set: { if !$0 { askKeep = nil } })) {
            Button("Keep Shells Running") { decideKeep(true) }
            Button("Plain Shells") { decideKeep(false) }
        } message: {
            Text("sdTerm can put a small program, sdterm-keeper, in ~/.local/share/sdterm on the host. Its shells then "
                 + "keep running when the connection drops or sdTerm leaves the screen, and come back with their screen. "
                 + "Without it, a shell there ends with its connection.")
        }
        .alert("Forget the old key?", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } })) {
            Button("Forget and Reconnect", role: .destructive) {
                if let id = forgetting { model.forgetHostKeyAndReconnect(id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Forget it only if you know why the host's key changed — it was reinstalled, say. Someone between you "
                 + "and the host would present a different key too.")
        }
        .alert("Rename Tab", isPresented: Binding(get: { model.renaming != nil }, set: { if !$0 { model.renaming = nil } })) {
            TextField(WindowModel.automaticTitle(model.renaming), text: $newName)
            Button("Rename") { if let tab = model.renaming { model.rename(tab, to: newName) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Leave it empty to name the tab after what runs in it.")
        }
        .onChange(of: model.renaming?.id) { newName = model.renaming?.tab.name ?? "" }
        .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard let handle = sendTarget, case .success(let urls) = result else { return }
            HostFiles.upload(HostFiles.stage(picked: urls), to: handle, session: app.session)
        }
        .photosPicker(isPresented: $pickingPhotos, selection: $photos, maxSelectionCount: 20,
                      matching: .any(of: [.images, .videos]), preferredItemEncoding: .compatible)
        .onChange(of: photos) {
            guard let handle = sendTarget, !photos.isEmpty else { return }
            let picked = photos
            photos = []
            Task { @MainActor in
                var files: [StagedFile] = []
                for item in picked {
                    if let file = try? await item.loadTransferable(type: PickedFile.self) { files.append(file.staged) }
                }
                HostFiles.upload(files, to: handle, session: app.session)
            }
        }
        .modifier(QuestionAlert(center: app.questions, shown: questionIsMine))
        .onReceive(NotificationCenter.default.publisher(for: .sdTermNewConnection)) { note in
            if note.object as? String == model.id { sheet = .connect }
        }
        .onReceive(NotificationCenter.default.publisher(for: .sdTermSettings)) { note in
            if note.object as? String == model.id { sheet = .settings }
        }
    }

    /// The question in front is this window's: its pane asks, or no window holds the pane and this one is in front.
    private var questionIsMine: Bool {
        guard app.questions.current != nil else { return false }
        if let asker = app.questions.asker, app.windows.values.contains(where: { $0.holds(asker) }) {
            return model.holds(asker)
        }
        return app.activeWindow == model.id
    }

    private var keepTitle: String {
        askKeep.map { "Keep shells running on \(ConnectModel.key($0))?" } ?? ""
    }

    private func connect(_ destination: SCDestination) {
        if let keep = app.connect.keepsShells(destination) {
            var destination = destination
            destination.keeper = keep
            model.open(destination)
        } else {
            askKeep = destination
        }
    }

    private func decideKeep(_ keep: Bool) {
        guard var destination = askKeep else { return }
        askKeep = nil
        app.connect.setKeepsShells(keep, destination)
        destination.keeper = keep
        model.open(destination)
    }

    private func panes(_ tab: WindowTab) -> some View {
        PaneSplitView(tree: tab.tab.tree, resize: { model.resize(tab, at: $0, to: $1) }) { id in
            if let handle = tab.handles[id] {
                PaneContent(handle: handle, session: app.session, find: tab.find,
                            focusRequest: tab.tab.focusRequests[id] ?? 0,
                            focusChanged: { took in if took { model.paneTookKeyboard(id, in: tab) } },
                            takeBack: { model.takeBack(id) },
                            forgetHostKey: { forgetting = id },
                            reopen: { model.reopen(id) })
            }
        }
    }

    /// Whether the pane in use is a running shell on a host, which files can be sent to.
    private var canSend: Bool {
        guard let handle = model.focused, handle.isRemote else { return false }
        return handle.state == .running
    }

    /// Opens a picker for the pane in use.
    private func send(_ pick: () -> Void) {
        sendTarget = model.focused
        pick()
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("No Shells Open", systemImage: "terminal")
        } description: {
            Text("Connect to a host to open a shell on it.")
        } actions: {
            Button("New Connection…") { sheet = .connect }
                .buttonStyle(.borderedProminent)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Button("Split Left and Right", systemImage: "rectangle.split.2x1") { model.split(along: .horizontal) }
                Button("Split Top and Bottom", systemImage: "rectangle.split.1x2") { model.split(along: .vertical) }
            } label: {
                Label("Split", systemImage: "rectangle.split.2x1")
            }
            .disabled(model.focused?.destination == nil)
            Menu {
                Button("From Files…", systemImage: "folder") { send { pickingFiles = true } }
                Button("From Photos…", systemImage: "photo") { send { pickingPhotos = true } }
            } label: {
                Label("Send to Host", systemImage: "arrow.up.doc")
            }
            .disabled(!canSend)
            Button("New Connection", systemImage: "plus") { sheet = .connect }
            Button("Settings", systemImage: "gearshape") { sheet = .settings }
        }
    }
}

/// The window's tabs, when it has more than one: each named after its pane in use, with a close button.
private struct TabStrip: View {
    @Bindable var model: WindowModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(model.tabs.enumerated()), id: \.element.id) { index, tab in
                    let waiting = tab.handles.values.contains { $0.attention.waiting }
                    HStack(spacing: 6) {
                        if waiting {
                            Circle().fill(Color.accentColor).frame(width: 7, height: 7)
                        }
                        Text(model.title(of: tab)).lineLimit(1)
                        Button {
                            model.closeTab(at: index)
                        } label: {
                            Image(systemName: "xmark").font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Close Tab")
                    }
                    .font(.callout)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(index == model.selected ? Color.accentColor.opacity(0.18) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
                    .onTapGesture { model.selectTab(index) }
                    .contextMenu {
                        Button("Rename Tab…", systemImage: "pencil") { model.renaming = tab }
                        Button("Close Tab", systemImage: "xmark", role: .destructive) { model.closeTab(at: index) }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
        .background(.bar)
    }
}

/// The question in front, as an alert in the window it belongs to.
private struct QuestionAlert: ViewModifier {
    @Bindable var center: QuestionCenter
    let shown: Bool

    func body(content: Content) -> some View {
        content.alert(center.title, isPresented: Binding(get: { shown }, set: { if !$0 && shown { center.reply(false) } })) {
            if center.asksText {
                if center.echo {
                    TextField("", text: $center.text).textInputAutocapitalization(.never).autocorrectionDisabled()
                } else {
                    SecureField("", text: $center.text)
                }
            }
            Button(center.yesTitle) { center.reply(true) }
            Button(center.noTitle, role: .cancel) { center.reply(false) }
        } message: {
            Text(center.message)
        }
    }
}

extension Notification.Name {
    /// Opens New Connection in the window whose id is the notification's object (a command's key).
    static let sdTermNewConnection = Notification.Name("sdTerm.newConnection")
    static let sdTermSettings = Notification.Name("sdTerm.settings")
}

extension FocusedValues {
    /// The window in front, for the keyboard's commands.
    @Entry var window: WindowModel?
}
