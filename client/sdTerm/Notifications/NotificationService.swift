//
//  @file        NotificationService.swift
//  @description The Notification Service Extension (Docs/design/08-PUSH.md §6), the iPhone's and iPad's and the Mac's:
//               opens a host's notification, sealed on the host to this device's seal key, and shows it in the app's
//               words — the title from the device's own record of the host the signing key belongs to, never the
//               host's word.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-30
//
//  It links Push alone (CryptoKit and Foundation), never the core: an extension has about 24 MB and 30 seconds.
//
//  `k` is the key id the relay added from the key that signed; `s` the sealed bytes. A key this device no longer has, a
//  payload it cannot open, or one out of time (an hour old, five minutes ahead, older than the last shown for its
//  keeper) leaves the relay's fallback text ("SpectaShell" / "A shell needs you"): the extension cannot drop a
//  notification without Apple's filtering entitlement, so the keeper is where duplicates are prevented (§4.3).
//
//  The keys are read from the access group the app shares with it (Info.plist's SpectaShellPushGroup, the team's
//  prefix written in by the build), readable after the first unlock: the extension runs while the device is locked.
//  One source for both platforms (client/project.yml's sdTerm-Notifications and sdTerm-MacNotifications).
//

import CryptoKit
import Foundation
import Push
import UserNotifications

final class NotificationService: UNNotificationServiceExtension {
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var fallback: UNNotificationContent?

    override func didReceive(_ request: UNNotificationRequest,
                             withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        self.contentHandler = contentHandler
        fallback = request.content
        let content = Self.opened(request.content) ?? request.content
        contentHandler(content)
        self.contentHandler = nil
    }

    override func serviceExtensionTimeWillExpire() {
        if let contentHandler, let fallback { contentHandler(fallback) }
        contentHandler = nil
    }

    /// The notification opened and worded, or nil to leave the fallback.
    private static func opened(_ content: UNNotificationContent) -> UNNotificationContent? {
        let info = content.userInfo
        guard let keyID = info["k"] as? String, let s = info["s"] as? String,
              let sealed = Data(base64Encoded: s),
              let group = Bundle.main.object(forInfoDictionaryKey: "SpectaShellPushGroup") as? String else { return nil }
        let secrets = PushKeychain(ownGroup: nil, sharedGroup: group)
        guard let host = try? secrets.host(keyID: keyID), let key = try? secrets.existingSealKey(),
              let note = try? PushWire.open(sealed, privateKey: key, keyID: keyID) else { return nil }
        let now = Int64(Date().timeIntervalSince1970)
        guard note.isFresh(now: now, lastShown: secrets.lastShown(keeper: note.keeper)) else { return nil }
        secrets.setLastShown(note.at, keeper: note.keeper)
        let shown = PushContent(note, from: host)
        guard let out = content.mutableCopy() as? UNMutableNotificationContent else { return nil }
        out.title = shown.title
        out.body = shown.body
        out.threadIdentifier = shown.threadIdentifier
        out.targetContentIdentifier = shown.targetContentIdentifier
        // What a tap opens (Attention): the saved host and the keeper; and the state, for the app's notice of it. The
        // sealed bytes are not kept.
        out.userInfo = ["hostRef": host.hostRef, "keeper": note.keeper, "state": note.state]
        return out
    }
}
