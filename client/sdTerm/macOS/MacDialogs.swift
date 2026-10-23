//
//  @file        MacDialogs.swift
//  @description Shows sdTerm's dialog (SDDialog, design ROUND3.md §2.6) on the Mac: a sheet on the window it is about,
//               or a panel of its own when it is about no window.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  A dialog is closed by its buttons, by Escape (its cancel), or by `dismiss` from outside — a connection's question
//  withdrawn when its connection stopped. Escape and an outside dismissal never run a button's action.
//

import AppKit
import SwiftUI

@MainActor
final class MacDialog {
    private let sheet: NSWindow
    private weak var parent: NSWindow?
    private var closed = false
    var onClose: () -> Void = {}

    /// Shows `content` on `window` (a sheet), or alone when it is nil.
    @discardableResult
    static func show(_ content: DialogContent, on window: NSWindow?) -> MacDialog {
        let dialog = MacDialog(content: content, parent: window)
        dialog.present()
        return dialog
    }

    private init(content: DialogContent, parent: NSWindow?) {
        self.parent = parent
        sheet = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 470, height: 200), styleMask: [.titled, .docModalWindow],
                        backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        let view = SDDialog(content: content, dismiss: { [weak self] in self?.close() })
        let host = NSHostingController(rootView: view.tint(SD.tint))
        host.sizingOptions = [.preferredContentSize]
        sheet.contentViewController = host
    }

    private func present() {
        if let parent {
            parent.beginSheet(sheet)
        } else {
            sheet.styleMask = [.titled]
            sheet.center()
            NSApp.activate()
            sheet.makeKeyAndOrderFront(nil)
        }
    }

    /// Closes the dialog without running any of its actions.
    func close() {
        guard !closed else { return }
        closed = true
        if let parent = sheet.sheetParent ?? parent, parent.attachedSheet === sheet {
            parent.endSheet(sheet)
        } else {
            sheet.orderOut(nil)
        }
        onClose()
    }
}
