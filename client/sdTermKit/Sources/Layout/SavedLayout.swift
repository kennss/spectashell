//
//  @file        SavedLayout.swift
//  @description The windows as the next launch rebuilds them: each window's tabs, each tab's panes, which pane held the
//               keyboard, the window's frame — written at every change, not at quit (Docs/design/05-WINDOWS.md §1,
//               04-APP.md §6) — and the store that keeps them in a file.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  Written after SiliconDesk's host/internal/apps/terminal/layout.go (savedPane, savedTab, savedWindow, restore,
//  loadLayouts, storeLayouts). A pane is named by its shell's keeper id, which a local shell keeps across launches, so
//  the next launch rebuilds each window from the shells that are still there: panes whose shell is gone are left out,
//  and their splits and tabs fold away (PaneTree.compactMap).
//
//  Each window keeps the machine's boot it was saved in, and each pane its folder and the command that resumes what ran
//  in it: after a restart, which no shell survives, the app offers to open the windows again from them (sdterm.md
//  §2.3). A window the user has not answered for yet keeps its old boot, so it is offered again.
//
//  A pane on a host is saved with its host and its keeper there, and the host's boot (Docs/design/02-CONNECTIONS.md
//  §3): the next launch attaches to it again, and a keeper that is gone is said so in its pane. A host's shells do not
//  end with the Mac, so a window holding one is never one a restart of the Mac took. A pane on a host without a keeper
//  is not saved.
//
//  A pane on a host is saved with the saved host its shell was opened from (`origin`, the keeper's own; 2026-10-27),
//  so the next launch names it as every device does before it is reached again, whichever address it reaches it by.
//
//  A pane that watched its shell, held by another client (Docs/design/07-TEAMS.md §1), is saved as watching
//  (`watching`): the next launch joins the shell again to watch, rather than taking it from whoever holds it.
//
//  A page beside a shell (Docs/design/05-WINDOWS.md §2) is saved as its host, its port there and its path
//  (`SavedPage`), or, a page of the web, as the address it was at; it comes back with its tab, which comes back only
//  with a shell: a page alone keeps no tab. A layout saved before pages of the web reads with none (`web` absent).
//
//  A pane may hold several tabs, shells and pages (2026-10-29): it is saved with its tabs and the one it shows
//  (`tabs`, `selected`), and comes back with those of its tabs that did, showing the one it showed if that one did; the
//  tab of the pane in use is shown whatever was. A layout saved before reads every pane as one tab.
//
//  A window here is what the system draws as one window with tabs: on the Mac a tab group, on the iPad a scene. An
//  iPad window keeps the scene session it lives in (`scene`), so the window is forgotten when the system says that
//  scene was closed for good (`forgettingScenes`), even at a later launch.
//

import Foundation

/// Where a pane's shell on a host connects, as the app opened it.
public struct SavedDestination: Codable, Hashable, Sendable {
    public var host: String
    public var user: String
    public var port: Int
    public var jump: String
    public var forwardAgent: Bool

    public init(host: String, user: String = "", port: Int = 0, jump: String = "", forwardAgent: Bool = false) {
        self.host = host
        self.user = user
        self.port = port
        self.jump = jump
        self.forwardAgent = forwardAgent
    }

    private enum CodingKeys: String, CodingKey { case host, user, port, jump, forwardAgent }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        host = try c.decode(String.self, forKey: .host)
        user = try c.decodeIfPresent(String.self, forKey: .user) ?? ""
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 0
        jump = try c.decodeIfPresent(String.self, forKey: .jump) ?? ""
        forwardAgent = try c.decodeIfPresent(Bool.self, forKey: .forwardAgent) ?? false
    }
}

/// A page beside a shell (Docs/design/05-WINDOWS.md §2): a port of a host, or of this device, and the path shown.
public struct SavedPage: Codable, Hashable, Sendable {
    /// Names the pane in its tab (`SavedTab.focus`), as a keeper id names a shell's.
    public var id: String
    /// The host whose port it shows — for a page of the web, the host of the shell it is beside; nil: this device.
    public var host: SavedDestination?
    /// The port on that host (or here), and the path, query and fragment shown ("/lab?token=…").
    public var port: Int
    public var path: String
    /// A page of the web (2026-10-27): the address it was at, "" when none was loaded yet; nil for a page of a port.
    public var web: String?

    public init(id: String, host: SavedDestination?, port: Int, path: String, web: String? = nil) {
        self.id = id
        self.host = host
        self.port = port
        self.path = path
        self.web = web
    }
}

/// One pane as saved: a shell (`keeper`), a page (`page`), or a split of panes.
public struct SavedPane: Codable, Hashable, Sendable {
    /// The keeper holding the pane's shell — this Mac's, or the host's when `host` is set; empty for a split.
    public var keeper: String
    /// The host the shell is on, and that host's boot when the pane was saved; nil for a shell on this Mac.
    public var host: SavedDestination?
    public var hostBoot: String
    /// The login's home folder on the host, for writing its folders from ~ before it is reached again; empty when not
    /// known.
    public var hostHome: String
    /// The saved host the shell was opened from, by its id, as its keeper keeps it (TerminalOpen.origin); empty when
    /// not known.
    public var origin: String
    /// The pane's folder, and the command that resumes what ran in it (after a restart).
    public var directory: String
    public var resume: String
    public var axis: SplitAxis?
    public var children: [SavedPane]
    public var fractions: [Double]
    /// The page the pane shows, for a page pane; nil for a shell or a split.
    public var page: SavedPage?
    /// The pane watched its shell, another client holding it: it joins again to watch (see the file notes).
    public var watching: Bool
    /// A pane holding several tabs (2026-10-29): its tabs, each a shell or a page saved as a pane is, and the one shown;
    /// empty for any other pane.
    public var tabs: [SavedPane]
    public var selected: Int
    /// The name the user gave the pane as a tab of a pane of several (Rename Tab…); empty: named after what it shows.
    public var tabName: String

    public init(keeper: String = "", host: SavedDestination? = nil, hostBoot: String = "", hostHome: String = "",
                origin: String = "", directory: String = "", resume: String = "", axis: SplitAxis? = nil, children: [SavedPane] = [],
                fractions: [Double] = [], page: SavedPage? = nil, watching: Bool = false, tabs: [SavedPane] = [],
                selected: Int = 0, tabName: String = "") {
        self.keeper = keeper
        self.host = host
        self.hostBoot = hostBoot
        self.hostHome = hostHome
        self.origin = origin
        self.directory = directory
        self.resume = resume
        self.axis = axis
        self.children = children
        self.fractions = fractions
        self.page = page
        self.watching = watching
        self.tabs = tabs
        self.selected = selected
        self.tabName = tabName
    }

    /// The name of the pane in its tab: its shell's keeper, or its page's id.
    public var name: String { page?.id ?? keeper }

    /// The shells and pages it holds itself: its tabs, or itself.
    public var members: [SavedPane] { tabs.isEmpty ? [self] : tabs }

    private enum CodingKeys: String, CodingKey {
        case keeper, host, hostBoot, hostHome, origin, directory, resume, axis, children, fractions, page, watching
        case tabs, selected, tabName
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        keeper = try c.decodeIfPresent(String.self, forKey: .keeper) ?? ""
        host = try c.decodeIfPresent(SavedDestination.self, forKey: .host)
        hostBoot = try c.decodeIfPresent(String.self, forKey: .hostBoot) ?? ""
        hostHome = try c.decodeIfPresent(String.self, forKey: .hostHome) ?? ""
        origin = try c.decodeIfPresent(String.self, forKey: .origin) ?? ""
        directory = try c.decodeIfPresent(String.self, forKey: .directory) ?? ""
        resume = try c.decodeIfPresent(String.self, forKey: .resume) ?? ""
        axis = try c.decodeIfPresent(SplitAxis.self, forKey: .axis)
        children = try c.decodeIfPresent([SavedPane].self, forKey: .children) ?? []
        fractions = try c.decodeIfPresent([Double].self, forKey: .fractions) ?? []
        page = try c.decodeIfPresent(SavedPage.self, forKey: .page)
        watching = try c.decodeIfPresent(Bool.self, forKey: .watching) ?? false
        tabs = try c.decodeIfPresent([SavedPane].self, forKey: .tabs) ?? []
        selected = try c.decodeIfPresent(Int.self, forKey: .selected) ?? 0
        tabName = try c.decodeIfPresent(String.self, forKey: .tabName) ?? ""
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if !keeper.isEmpty { try c.encode(keeper, forKey: .keeper) }
        try c.encodeIfPresent(host, forKey: .host)
        if !hostBoot.isEmpty { try c.encode(hostBoot, forKey: .hostBoot) }
        if !hostHome.isEmpty { try c.encode(hostHome, forKey: .hostHome) }
        if !origin.isEmpty { try c.encode(origin, forKey: .origin) }
        if !directory.isEmpty { try c.encode(directory, forKey: .directory) }
        if !resume.isEmpty { try c.encode(resume, forKey: .resume) }
        try c.encodeIfPresent(axis, forKey: .axis)
        if !children.isEmpty { try c.encode(children, forKey: .children) }
        if !fractions.isEmpty { try c.encode(fractions, forKey: .fractions) }
        try c.encodeIfPresent(page, forKey: .page)
        if watching { try c.encode(watching, forKey: .watching) }
        if !tabs.isEmpty {
            try c.encode(tabs, forKey: .tabs)
            try c.encode(selected, forKey: .selected)
        }
        if !tabName.isEmpty { try c.encode(tabName, forKey: .tabName) }
    }

    /// A saved pane from a tree whose leaves describe themselves.
    public init(_ tree: PaneTree<SavedPane>) {
        switch tree {
        case .leaf(let leaf):
            self = leaf
        case .split(let axis, let children, let fractions):
            self.init(axis: axis, children: children.map(SavedPane.init), fractions: fractions)
        }
    }

    /// The tree this pane saves, its leaves the saved leaves; nil when it holds none.
    public var tree: PaneTree<SavedPane>? {
        if axis == nil || children.isEmpty {
            return keeper.isEmpty && page == nil && tabs.isEmpty ? nil : .leaf(self)
        }
        let kids = children.compactMap(\.tree)
        switch kids.count {
        case 0: return nil
        case 1: return kids[0]
        default:
            let shares = fractions.count == children.count ? zip(children, fractions).filter { $0.0.tree != nil }.map(\.1)
                : Array(repeating: 1.0, count: kids.count)
            return .split(axis: axis ?? .horizontal, children: kids, fractions: PaneTree<SavedPane>.normalized(shares))
        }
    }
}

public struct SavedTab: Codable, Equatable, Sendable {
    public var root: SavedPane
    /// The pane that held the keyboard (`SavedPane.name`): a shell's keeper, or a page's id.
    public var focus: String
    /// The name the user gave the tab (Rename Tab…); empty: it is named after its pane in use.
    public var name: String

    public init(root: SavedPane, focus: String, name: String = "") {
        self.root = root
        self.focus = focus
        self.name = name
    }

    private enum CodingKeys: String, CodingKey { case root, focus, name }

    /// A tab saved before tabs had names reads with none.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        root = try c.decode(SavedPane.self, forKey: .root)
        focus = try c.decode(String.self, forKey: .focus)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
    }
}

public struct SavedWindow: Codable, Equatable, Sendable {
    /// The window's own name, for a platform that brings windows back itself and asks for each one's content (the
    /// iPad's scenes); empty on the Mac, which rebuilds its windows from the list.
    public var id: String
    public var tabs: [SavedTab]
    /// The index of the tab in front.
    public var selected: Int
    /// The window's frame in screen coordinates (x, y, width, height); nil: the system's choice.
    public var frame: [Double]?
    /// The machine's boot the window was saved in: a window of another boot whose shells did not come back is one a
    /// restart took, kept until the user says whether to open it again.
    public var boot: String
    /// The scene session the window lives in (the iPad's `UISceneSession.persistentIdentifier`); empty on the Mac, or
    /// before the window has learnt it.
    public var scene: String

    public init(id: String = "", tabs: [SavedTab], selected: Int, frame: [Double]? = nil, boot: String = "",
                scene: String = "") {
        self.id = id
        self.tabs = tabs
        self.selected = selected
        self.frame = frame
        self.boot = boot
        self.scene = scene
    }

    private enum CodingKeys: String, CodingKey {
        case id, tabs, selected, frame, boot, scene
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        tabs = try c.decode([SavedTab].self, forKey: .tabs)
        selected = try c.decodeIfPresent(Int.self, forKey: .selected) ?? 0
        frame = try c.decodeIfPresent([Double].self, forKey: .frame)
        boot = try c.decodeIfPresent(String.self, forKey: .boot) ?? ""
        scene = try c.decodeIfPresent(String.self, forKey: .scene) ?? ""
    }

    /// Every shell's saved form, in order; pages are left out.
    public var panes: [SavedPane] {
        tabs.flatMap { $0.root.tree?.leaves.flatMap(\.members).filter { $0.page == nil } ?? [] }
    }

    /// Whether a restart took the window: it was saved in another boot than `current` (both known), none of its
    /// shells is among `alive`, and none is on a host, where a restart of this Mac ends nothing.
    public func takenByRestart(current: String, alive: Set<String>) -> Bool {
        !boot.isEmpty && !current.isEmpty && boot != current
            && !panes.contains { alive.contains($0.keeper) || $0.host != nil }
    }
}

public struct SavedLayout: Codable, Equatable, Sendable {
    public var windows: [SavedWindow]

    public init(windows: [SavedWindow] = []) {
        self.windows = windows
    }

    /// The keeper of every shell, in order.
    public var keepers: [String] {
        windows.flatMap { $0.panes.map(\.keeper) }
    }

    /// The layout without the windows that lived in `scenes` — scene sessions the system closed for good — and those
    /// windows' ids.
    public func forgettingScenes(_ scenes: Set<String>) -> (layout: SavedLayout, forgotten: [String]) {
        let gone = windows.filter { !$0.scene.isEmpty && scenes.contains($0.scene) }
        return (SavedLayout(windows: windows.filter { $0.scene.isEmpty || !scenes.contains($0.scene) }), gone.map(\.id))
    }
}

/// A tab as rebuilt from what came back.
public struct RestoredTab<Leaf: Hashable & Sendable>: Sendable {
    public var tree: PaneTree<Leaf>
    public var focus: Leaf
    /// The panes holding several tabs that came back, by the tab each shows: all their tabs, in order.
    public var stacks: [Leaf: [Leaf]] = [:]
    /// The user's name for the tab; empty for none.
    public var name: String

    public init(tree: PaneTree<Leaf>, focus: Leaf, stacks: [Leaf: [Leaf]] = [:], name: String) {
        self.tree = tree
        self.focus = focus
        self.stacks = stacks
        self.name = name
    }
}

extension SavedTab {
    /// The tab rebuilt from the panes that came back (`back`: a pane's name, `SavedPane.name`, → the leaf the app gave
    /// it), or nil when none did, or when only pages did (`isShell` tells a shell's leaf): a page is a shell's
    /// companion and keeps no tab of its own.
    public func restore<Leaf: Hashable & Sendable>(_ back: [String: Leaf],
                                                  isShell: (Leaf) -> Bool = { _ in true }) -> RestoredTab<Leaf>? {
        // A pane of several tabs comes back with those of its tabs that did, showing the one it showed if it did.
        var stacks: [Leaf: [Leaf]] = [:]
        let tree = root.tree?.compactMap { pane -> Leaf? in
            guard !pane.tabs.isEmpty else { return back[pane.name] }
            let members = pane.tabs.compactMap { back[$0.name] }
            guard !members.isEmpty else { return nil }
            let selected = pane.tabs.indices.contains(pane.selected) ? back[pane.tabs[pane.selected].name] : nil
            let shown = selected ?? members[0]
            if members.count > 1 { stacks[shown] = members }
            return shown
        }
        guard let tree else { return nil }
        let all = tree.leaves.flatMap { stacks[$0] ?? [$0] }
        guard all.contains(where: isShell) else { return nil }
        // The pane in use: its tab, shown, when it came back hidden in a pane of several.
        let focus = back[self.focus].flatMap { all.contains($0) ? $0 : nil } ?? all.first(where: isShell) ?? tree.first
        if !tree.contains(focus), let (shown, members) = stacks.first(where: { $0.value.contains(focus) }) {
            stacks[focus] = members
            stacks[shown] = nil
            return RestoredTab(tree: tree.replacing(shown, with: focus), focus: focus, stacks: stacks, name: name)
        }
        return RestoredTab(tree: tree, focus: focus, stacks: stacks, name: name)
    }
}

/// Keeps the saved layout in a file, replaced in one step at every save.
public struct LayoutStore: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// The saved layout; a missing or unreadable file is no windows.
    public func load() -> SavedLayout {
        guard let data = try? Data(contentsOf: url),
              let layout = try? JSONDecoder().decode(SavedLayout.self, from: data) else { return SavedLayout() }
        return layout
    }

    public func save(_ layout: SavedLayout) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(layout)
        try data.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
