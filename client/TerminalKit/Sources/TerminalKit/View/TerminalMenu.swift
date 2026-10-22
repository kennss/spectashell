//
//  @file        TerminalMenu.swift
//  @description A menu as data (TerminalMenuItem), built like SwiftUI views (TerminalMenuBuilder) and shown as the
//               platform's menu: NSMenu in the Mac's terminal view, UIMenu in the iPad's and iPhone's. The terminal's
//               context menu, its paste history and the key row's Snippets and Hosts are built once as items; the
//               engine's user gives the key row its items in the same form.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-16
//  @lastUpdated 2026-10-23
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Menus/DeskMenu.swift on 2026-10-23: its portable
//  part, renamed — the item, its builder, `tidy`, and the AppKit and UIKit menus. Left out: what only SiliconDesk's own
//  menus used (mnemonics, radio indicators and shortcuts shown in its Motif menus, menus made from an app's widgets).
//
//  An item's closure runs on the main actor after the menu has closed and the keyboard has gone back to where it was,
//  so editing actions (copy:, paste:) reach the terminal that held it.
//

import Foundation

/// One entry of a menu.
public struct TerminalMenuItem: Identifiable {
    public enum Kind {
        /// Runs when chosen.
        case action(@MainActor () -> Void)
        /// Opens another menu.
        case submenu([TerminalMenuItem])
        case divider
        /// A line of text that cannot be chosen: a title, or a status ("Connected to …").
        case header
    }

    public let id = UUID()
    public var label: String
    public var kind: Kind
    /// nil: not checkable; true/false: its state, shown with a check mark.
    public var checked: Bool?
    public var isEnabled: Bool
    public var isDestructive: Bool

    public init(_ label: String, checked: Bool? = nil, enabled: Bool = true, destructive: Bool = false,
                action: @escaping @MainActor () -> Void) {
        self.label = label
        self.kind = .action(action)
        self.checked = checked
        self.isEnabled = enabled
        self.isDestructive = destructive
    }

    public static func submenu(_ label: String, enabled: Bool = true,
                               @TerminalMenuBuilder _ items: () -> [TerminalMenuItem]) -> TerminalMenuItem {
        var item = TerminalMenuItem(label, enabled: enabled) {}
        item.kind = .submenu(items())
        return item
    }

    public static var divider: TerminalMenuItem {
        var item = TerminalMenuItem("") {}
        item.kind = .divider
        return item
    }

    public static func header(_ label: String) -> TerminalMenuItem {
        var item = TerminalMenuItem(label, enabled: false) {}
        item.kind = .header
        return item
    }

    public var submenuItems: [TerminalMenuItem]? {
        if case .submenu(let items) = kind { return items }
        return nil
    }
}

/// Builds menus in the way SwiftUI builds views: items, `if`, `for` and lists of items.
@resultBuilder
public enum TerminalMenuBuilder {
    public static func buildExpression(_ item: TerminalMenuItem) -> [TerminalMenuItem] { [item] }
    public static func buildExpression(_ items: [TerminalMenuItem]) -> [TerminalMenuItem] { items }
    public static func buildBlock(_ parts: [TerminalMenuItem]...) -> [TerminalMenuItem] { parts.flatMap { $0 } }
    public static func buildOptional(_ part: [TerminalMenuItem]?) -> [TerminalMenuItem] { part ?? [] }
    public static func buildEither(first: [TerminalMenuItem]) -> [TerminalMenuItem] { first }
    public static func buildEither(second: [TerminalMenuItem]) -> [TerminalMenuItem] { second }
    public static func buildArray(_ parts: [[TerminalMenuItem]]) -> [TerminalMenuItem] { parts.flatMap { $0 } }
}

public enum TerminalMenu {
    /// A menu written with the builder.
    public static func items(@TerminalMenuBuilder _ build: () -> [TerminalMenuItem]) -> [TerminalMenuItem] {
        tidy(build())
    }

    /// The items without dividers at either end or two in a row (an `if` that left nothing between them).
    public static func tidy(_ items: [TerminalMenuItem]) -> [TerminalMenuItem] {
        var out: [TerminalMenuItem] = []
        for item in items {
            if case .divider = item.kind {
                if out.isEmpty { continue }
                if case .divider = out.last!.kind { continue }
            }
            out.append(item)
        }
        if let last = out.last, case .divider = last.kind { out.removeLast() }
        return out
    }
}

// MARK: - The platform's menus

#if os(macOS)
import AppKit

@MainActor
extension NSMenu {
    /// Items as an AppKit menu, for a view's own context menu (`menu(for:)`) or a menu it pops up.
    public convenience init(terminalItems items: [TerminalMenuItem]) {
        self.init()
        autoenablesItems = false
        for item in items {
            switch item.kind {
            case .divider:
                addItem(.separator())
            case .header:
                let header = NSMenuItem(title: item.label, action: nil, keyEquivalent: "")
                header.isEnabled = false
                addItem(header)
            case .submenu(let sub):
                let entry = NSMenuItem(title: item.label, action: nil, keyEquivalent: "")
                entry.submenu = NSMenu(terminalItems: sub)
                entry.isEnabled = item.isEnabled
                addItem(entry)
            case .action(let run):
                let entry = TerminalClosureMenuItem(item.label, run: run)
                entry.isEnabled = item.isEnabled
                if let checked = item.checked { entry.state = checked ? .on : .off }
                addItem(entry)
            }
        }
    }
}

/// An AppKit menu item that runs a closure.
@MainActor
private final class TerminalClosureMenuItem: NSMenuItem {
    private let run: @MainActor () -> Void

    init(_ title: String, run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(runAction), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func runAction() { run() }
}
#endif

#if os(iOS)
import UIKit

@MainActor
extension UIMenu {
    /// Items as a UIKit menu, for a view's edit menu or a button's menu. Dividers split the items into sections.
    public static func terminal(_ items: [TerminalMenuItem], title: String = "") -> UIMenu {
        var sections: [[UIMenuElement]] = [[]]
        for item in items {
            switch item.kind {
            case .divider:
                if !(sections.last ?? []).isEmpty { sections.append([]) }
            case .header:
                sections[sections.count - 1].append(UIAction(title: item.label, attributes: .disabled) { _ in })
            case .submenu(let sub):
                let entry: UIMenuElement = item.isEnabled
                    ? UIMenu.terminal(sub, title: item.label)
                    : UIAction(title: item.label, attributes: .disabled) { _ in }
                sections[sections.count - 1].append(entry)
            case .action(let run):
                var attributes: UIMenuElement.Attributes = []
                if !item.isEnabled { attributes.insert(.disabled) }
                if item.isDestructive { attributes.insert(.destructive) }
                let state: UIMenuElement.State = item.checked == true ? .on : .off
                let action = UIAction(title: item.label, attributes: attributes, state: state) { _ in run() }
                sections[sections.count - 1].append(action)
            }
        }
        let groups = sections.filter { !$0.isEmpty }
        if groups.count <= 1 { return UIMenu(title: title, children: groups.first ?? []) }
        return UIMenu(title: title, children: groups.map { UIMenu(options: .displayInline, children: $0) })
    }
}
#endif
