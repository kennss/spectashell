//
//  @file        CopyButton.swift
//  @description A button that copies text and says it did: its label turns to "Copied" with a check for a moment, and
//               VoiceOver hears it. Show Logs' Copy did its work with no sign of it, so a tap looked missed (Kennt,
//               2026-10-27).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-27
//  @lastUpdated 2026-10-27
//
//  The text is read when the button is pressed, not when it is drawn: a log that grows meanwhile is copied whole. A menu
//  item needs none of this — its menu closing is the sign — so menus keep Clipboard.copy.
//
//  `shownFor` is how long "Copied" stays (seconds); a second press starts it again.
//

import SwiftUI

struct CopyButton: View {
    let title: String
    var systemImage: String?
    let text: () -> String

    @State private var copied = false
    /// Which press's "Copied" is shown: a later press keeps it up for its own full time.
    @State private var press = 0

    static let shownFor: Double = 1.5

    init(_ title: String = "Copy", systemImage: String? = nil, text: @escaping () -> String) {
        self.title = title
        self.systemImage = systemImage
        self.text = text
    }

    var body: some View {
        Button {
            Clipboard.copy(text())
            press += 1
            let this = press
            withAnimation(.easeOut(duration: 0.15)) { copied = true }
            AccessibilityNotification.Announcement("Copied").post()
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.shownFor) {
                guard press == this else { return }
                withAnimation(.easeOut(duration: 0.2)) { copied = false }
            }
        } label: {
            if let systemImage {
                Label(copied ? "Copied" : title, systemImage: copied ? "checkmark" : systemImage)
            } else {
                Text(copied ? "Copied" : title)
            }
        }
        .accessibilityValue(copied ? "Copied" : "")
    }
}
