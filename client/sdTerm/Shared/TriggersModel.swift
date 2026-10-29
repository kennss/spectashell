//
//  @file        TriggersModel.swift
//  @description The user's triggers in the app (Docs/design/04-APP.md §3, design ROUND3.md §9.2): the book, kept in a
//               file and synced through iCloud, given to every terminal whenever it changes, here or on another device.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  Kept in Application Support/sdTerm/triggers.json (Triggers' TriggerBookStore). A change made here is told to
//  `onChange`, for the sync to send; one from another device comes to `receive`. Either way the terminals get the
//  triggers that do something at once (TerminalSession.setTriggers). A pattern is checked with the core before it is
//  kept (`check`), as one RE2 cannot read would fail every terminal it is given to.
//

import Foundation
import Observation
import Triggers

@MainActor @Observable
final class TriggersModel {
    private(set) var book: TriggerBook
    /// The user changed a trigger here (not another device): for the sync to send.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let store: TriggerBookStore
    @ObservationIgnored private let session: TerminalSession

    init(store: TriggerBookStore, session: TerminalSession) {
        self.store = store
        self.session = session
        book = store.load()
        session.setTriggers(book.active)
    }

    func save(_ trigger: Trigger) {
        book.add(trigger)
        changed(notify: true)
    }

    /// Removes one of the user's triggers; a default is turned off.
    func remove(_ id: String) {
        book.remove(id)
        changed(notify: true)
    }

    /// Triggers another device added, changed or removed.
    func receive(_ triggers: [Trigger], removing removed: [String]) {
        for trigger in triggers { book.receive(trigger) }
        for id in removed { book.receiveRemoval(id) }
        changed(notify: false)
    }

    /// Whether RE2 reads `pattern`: `answer` gets why not, or "" when it does.
    func check(_ pattern: String, _ answer: @escaping (String) -> Void) {
        session.checkPattern(pattern, answer)
    }

    private func changed(notify: Bool) {
        do {
            try store.save(book)
        } catch {
            NSLog("sdTerm: the triggers could not be saved: %@", String(describing: error))
        }
        session.setTriggers(book.active)
        if notify { onChange?() }
    }
}
