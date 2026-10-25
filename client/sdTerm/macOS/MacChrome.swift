//
//  @file        MacChrome.swift
//  @description What every Mac window has around its content (design README §1, §3, ROUND3.md §1.1): the sidebar, in
//               the system's split view and toggled from the toolbar; on a terminal tab the right-hand panel as the
//               split view's inspector; the toolbar with the window's title and subtitle, a search field where the
//               content searches, "+", and the sidebar and panel toggles; and what the sidebar and the Hosts tab's
//               pages ask of the app (MacContext).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-25
//
//  Tabs stay the system's window tabs (DESIGN.md §6.1, decided again 2026-10-23): each window — a terminal tab or the
//  Hosts tab — carries its own sidebar, collapsed or not as the user left it there, and its own toolbar. The sidebar is
//  the design's `side` colour, as on the iPad (AppSidebar), not the system's sidebar material the README asked for,
//  which took the desktop picture's colour (Kennt, 2026-10-25: the Mac's and the iPad's colours differed). The right-hand panel is the
//  system's inspector (NSSplitViewItem's inspector, toggled by the toolbar's toggleInspector), 310 pt wide.
//

import AppKit
import Hosts
import SDCoreBridge
import Snippets
import SwiftUI
import TerminalKit

/// What the Mac windows' sidebar and Hosts view ask of the app.
@MainActor
final class MacContext {
    let connect: ConnectModel
    let running: RunningShells
    let session: TerminalSession
    let sync: AppSync?
    let settings: TerminalSettingsStore
    let snippets: SnippetsModel
    let history: CommandHistory
    let records: KeyRecords
    let forwards: ForwardsModel
    /// The pages beside shells (DESIGN.md §6.1.1).
    let pages: WebPages
    /// Connects to a host in a new tab beside `window` (asking about keeping shells the first time).
    var connectTo: (SCDestination, NSWindow?) -> Void = { _, _ in }
    /// Shows a running shell: its pane here, or takes it from its host into a new tab beside `window`.
    var openRunning: (RunningShell, NSWindow?) -> Void = { _, _ in }
    /// Shows a sidebar page (Hosts, Running, Snippets) in the Hosts tab beside `window`.
    var show: (SidebarDestination, NSWindow?) -> Void = { _, _ in }
    var openSettings: () -> Void = {}
    /// The pane in use of the terminal tab last in front, and showing a pane (History's Run Again).
    var paneInUse: () -> TerminalHandle? = { nil }
    var showPane: (TerminalHandle) -> Void = { _ in }

    init(connect: ConnectModel, running: RunningShells, session: TerminalSession, sync: AppSync?,
         settings: TerminalSettingsStore, snippets: SnippetsModel, history: CommandHistory, records: KeyRecords,
         forwards: ForwardsModel) {
        self.connect = connect
        self.running = running
        self.session = session
        self.sync = sync
        self.settings = settings
        self.snippets = snippets
        self.history = history
        self.records = records
        self.forwards = forwards
        pages = WebPages(forwards: forwards, connect: connect)
    }

    /// A port a pane's program listens on: on a host, opened here and the Port Forwarding page shown beside `window`;
    /// on this Mac, opened in the browser.
    func forwardPort(_ port: TKTerminalPort, of handle: TerminalHandle, window: NSWindow?) {
        guard let destination = handle.destination else {
            if let url = URL(string: "http://localhost:\(port.port)") { NSWorkspace.shared.open(url) }
            return
        }
        var plain = destination
        plain.keeper = false
        forwards.start(plain, remotePort: Int(port.port), process: port.process)
        show(.forwarding, window)
    }
}

/// The sidebar of a Mac window, with its live counts.
struct MacSidebar: View {
    let context: MacContext
    weak var window: NSWindow?
    var selection: SidebarDestination?
    /// The Hosts tab's file manager, whose places show while SFTP shows a host; a place chosen.
    var files: FilesModel?
    var openPlace: ((String) -> Void)?

    var body: some View {
        AppSidebar(hostCount: context.connect.book.hosts.count + context.connect.configHostsApart.count,
                   running: context.running, snippetCount: context.snippets.book.snippets.count,
                   knownHostCount: context.connect.trustedKeys.count, forwardCount: context.forwards.runningCount,
                   selection: selection,
                   sync: context.sync, open: { destination in context.show(destination, window) },
                   openSettings: context.openSettings,
                   files: files, connect: context.connect, openPlace: openPlace)
            .padding(.top, 8)
    }
}

@MainActor
enum MacChrome {
    /// Makes `split` the window's content at `size`. Taking a content view controller resizes a window to the
    /// controller's view, far narrower than its minimum, and a sidebar laid out that narrow collapses and stays so: the
    /// Hosts tab, which lacked this, opened with its sidebar closed (2026-10-24, HostsSidebarTests).
    static func install(_ split: NSSplitViewController, in window: NSWindow, size: NSSize) {
        window.contentViewController = split
        window.setContentSize(size)
    }

    /// A SwiftUI view in a window's split: it takes the size the window gives it. By default a hosting controller makes
    /// its content's ideal size the window's (`sizingOptions`), and the Hosts tab's page, its ideal width small, pulled
    /// its window down to the split's minimum, 480 points, which collapsed the sidebar (HostsSidebarTests).
    private static func sizedByTheWindow(_ controller: NSViewController) {
        (controller as? SizedByTheWindow)?.takeTheWindowsSize()
    }

    /// The window's content beside its sidebar, collapsed at first when asked, and the inspector when one is given
    /// (collapsed at first unless `inspectorOpen`).
    static func split(sidebar: some View, content: NSViewController, collapsed: Bool, inspector: NSViewController? = nil,
                      inspectorOpen: Bool = false) -> NSSplitViewController {
        let split = NSSplitViewController()
        let sideHost = NSHostingController(rootView: sidebar.tint(SD.tint))
        sizedByTheWindow(sideHost)
        sizedByTheWindow(content)
        if let inspector { sizedByTheWindow(inspector) }
        let side = NSSplitViewItem(sidebarWithViewController: sideHost)
        // The handoff's width (README "Sidebar": 220 pt on the Mac): at 200 a scroller's room wrapped "Port Forwarding"
        // and cut the sync line ("Synced 58 sec. a…", 2026-10-25).
        side.minimumThickness = 220
        side.maximumThickness = 280
        side.preferredThicknessFraction = 0.17
        side.canCollapse = true
        side.isCollapsed = collapsed
        split.addSplitViewItem(side)
        let main = NSSplitViewItem(viewController: content)
        main.minimumThickness = 280
        split.addSplitViewItem(main)
        if let inspector {
            let item = NSSplitViewItem(inspectorWithViewController: inspector)
            item.minimumThickness = TerminalSidePanel.width
            item.maximumThickness = TerminalSidePanel.width
            item.canCollapse = true
            item.isCollapsed = !inspectorOpen
            split.addSplitViewItem(item)
        }
        split.splitView.autosaveName = nil
        return split
    }
}

/// A window's toolbar: the sidebar toggle, then search (when the content searches) and "+".
@MainActor
final class WindowToolbar: NSObject, NSToolbarDelegate, NSSearchFieldDelegate {
    static let search = NSToolbarItem.Identifier("sdTerm.search")
    static let add = NSToolbarItem.Identifier("sdTerm.add")
    /// The sidebar's toggle in the app's green, as the iPad's is (the system's own cannot be tinted).
    static let sidebar = NSToolbarItem.Identifier("sdTerm.sidebar")

    private let showsSearch: Bool
    private let showsAdd: Bool
    private let showsInspector: Bool
    /// What "+" makes; set again when the content changes (the Hosts tab's pages). Empty: the page makes nothing, and
    /// "+" is off.
    var addHelp: String {
        didSet {
            addItem?.toolTip = addHelp
            addItem?.label = addHelp
            addItem?.image = NSImage(systemSymbolName: "plus", accessibilityDescription: addHelp)
            addItem?.isEnabled = !addHelp.isEmpty
        }
    }
    private let onAdd: () -> Void
    private let onSearch: (String) -> Void
    private weak var addItem: NSToolbarItem?
    private weak var searchItem: NSSearchToolbarItem?
    let toolbar: NSToolbar

    init(id: String, showsSearch: Bool, showsAdd: Bool = true, showsInspector: Bool = false, addHelp: String,
         onAdd: @escaping () -> Void, onSearch: @escaping (String) -> Void = { _ in }) {
        self.showsSearch = showsSearch
        self.showsAdd = showsAdd
        self.showsInspector = showsInspector
        self.addHelp = addHelp
        self.onAdd = onAdd
        self.onSearch = onSearch
        toolbar = NSToolbar(identifier: id)
        super.init()
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        var items: [NSToolbarItem.Identifier] = [Self.sidebar, .sidebarTrackingSeparator, .flexibleSpace]
        if showsSearch { items.append(Self.search) }
        if showsAdd { items.append(Self.add) }
        if showsInspector { items += [.inspectorTrackingSeparator, .flexibleSpace, .toggleInspector] }
        return items
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch id {
        case Self.sidebar:
            let button = NSButton(image: NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "Sidebar")!,
                                  target: nil, action: #selector(NSSplitViewController.toggleSidebar(_:)))
            button.bezelStyle = .toolbar
            button.contentTintColor = NSColor(SD.tint)
            button.toolTip = "Show or Hide the Sidebar"
            let item = NSToolbarItem(itemIdentifier: id)
            item.view = button
            item.label = "Sidebar"
            item.isNavigational = true
            return item
        case Self.search:
            let item = NSSearchToolbarItem(itemIdentifier: id)
            item.searchField.placeholderString = "Search"
            item.searchField.delegate = self
            item.preferredWidthForSearchField = 220
            searchItem = item
            return item
        case Self.add:
            let item = NSToolbarItem(itemIdentifier: id)
            item.image = NSImage(systemSymbolName: "plus", accessibilityDescription: addHelp)
            item.label = addHelp
            item.toolTip = addHelp
            item.target = self
            item.action = #selector(add)
            item.isBordered = true
            addItem = item
            return item
        default:
            return nil
        }
    }

    @objc private func add() { onAdd() }

    /// Empties the search field (the content it searched changed).
    func clearSearch() {
        searchItem?.searchField.stringValue = ""
    }

    /// Whether the content shown searches (the Keys page does not): the field is off when it does not.
    func setSearches(_ searches: Bool) {
        searchItem?.isEnabled = searches
        searchItem?.searchField.isEnabled = searches
    }

    func controlTextDidChange(_ note: Notification) {
        guard let field = note.object as? NSSearchField else { return }
        onSearch(field.stringValue)
    }
}

/// A tab's title with the host's tile drawn before it (ROUND3.md §1.1): 14 pt, radius 4, the kind's icon (or a glyph in
/// 8 pt bold mono), drawn in the appearance it is shown in.
@MainActor
enum TabTitle {
    static func attributed(_ title: String, look: TileLook?) -> NSAttributedString {
        let out = NSMutableAttributedString()
        if let look {
            let colour = look.colour
            let image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
                // The appearance the image is drawn in now (a tab redraws it on a change of appearance).
                let dark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                if let logo = look.logo, let fill = NSColor(named: "os.\(logo).fill"),
                   let mark = NSColor(named: "os.\(logo).mark"), let image = NSImage(named: "os.\(logo)") {
                    // The system's logo is the tile (HostTile's rule), on its brand's colour.
                    fill.setFill()
                    NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
                    drawTinted(image, in: rect.insetBy(dx: rect.width * 0.19, dy: rect.height * 0.19), colour: mark)
                    return true
                }
                let (bg, fg) = tileColours(colour, dark: dark)
                bg.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
                switch look.face {
                case .kind(let kind):
                    drawIcon(kind, in: rect, colour: fg)
                case .glyph(let glyph):
                    let font = NSFont.monospacedSystemFont(ofSize: 8, weight: .bold)
                    let text = NSAttributedString(string: glyph, attributes: [.font: font, .foregroundColor: fg])
                    let size = text.size()
                    text.draw(at: NSPoint(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2))
                }
                return true
            }
            let attachment = NSTextAttachment()
            attachment.image = image
            attachment.bounds = NSRect(x: 0, y: -2.5, width: 14, height: 14)
            out.append(NSAttributedString(attachment: attachment))
            out.append(NSAttributedString(string: "  "))
        }
        out.append(NSAttributedString(string: title))
        return out
    }

    /// The kind's icon, centred in `rect` at the share of a small tile, in `colour`: the template image filled through
    /// its own shape.
    private static func drawIcon(_ kind: HostKind, in rect: NSRect, colour: NSColor) {
        guard let icon = NSImage(named: kind.iconName) else { return }
        let side = rect.width * HostKind.iconShare(tile: rect.width)
        drawTinted(icon, in: NSRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side),
                   colour: colour)
    }

    /// A template image drawn in `colour`, filled through its own shape.
    private static func drawTinted(_ image: NSImage, in frame: NSRect, colour: NSColor) {
        let tinted = NSImage(size: frame.size, flipped: false) { bounds in
            image.draw(in: bounds)
            colour.set()
            bounds.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: frame)
    }

    private static func tileColours(_ colour: TileColour, dark: Bool) -> (NSColor, NSColor) {
        switch colour {
        case .gray:
            return dark ? (SDRGB(0x2c2e33).platform, SDRGB(0xc7c7cc).platform)
                : (SDRGB(0xe8e8ec).platform, SDRGB(0x48484d).platform)
        case .hue(let h):
            let h = Double(h)
            return dark ? (SDRGB.oklch(0.32, 0.06, h).platform, SDRGB.oklch(0.84, 0.11, h).platform)
                : (SDRGB.oklch(0.93, 0.045, h).platform, SDRGB.oklch(0.45, 0.12, h).platform)
        }
    }
}

/// A hosting controller whose SwiftUI content takes its window's size rather than setting it.
@MainActor
protocol SizedByTheWindow: AnyObject {
    func takeTheWindowsSize()
}

extension NSHostingController: SizedByTheWindow {
    func takeTheWindowsSize() { sizingOptions = [] }
}
