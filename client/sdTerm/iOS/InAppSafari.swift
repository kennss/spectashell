//
//  @file        InAppSafari.swift
//  @description Safari inside the app (SFSafariViewController), where Port Forwarding's Open in Browser opens a
//               forwarded port on the iPad and iPhone (Docs/design/02-CONNECTIONS.md §5).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  Why not Safari itself: opening another app puts this one in the background, and the app stops its forwards there
//  (iOS suspends an app away from the screen, and its listening sockets with it). Safari took the page's first
//  response and nothing after it: ComfyUI's title, then an empty page. Safari inside the app keeps the app on screen,
//  so the forward carries the page's scripts and its WebSocket, with Safari's own downloads, image saving and file
//  uploads.
//
//  `BrowsedPage` is the page to show, for `.fullScreenCover(item:)`; Done ends it through the delegate.
//

import SafariServices
import SwiftUI

/// A page to open in Safari inside the app.
struct BrowsedPage: Identifiable {
    let url: URL
    var id: URL { url }
}

struct InAppSafari: UIViewControllerRepresentable {
    let url: URL
    /// Done was tapped.
    let done: () -> Void

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let configuration = SFSafariViewController.Configuration()
        configuration.entersReaderIfAvailable = false
        // A web app (ComfyUI's canvas), not an article: its bars stay where they are.
        configuration.barCollapsingEnabled = false
        let safari = SFSafariViewController(url: url, configuration: configuration)
        safari.dismissButtonStyle = .done
        safari.preferredControlTintColor = UIColor(SD.tint)
        safari.delegate = context.coordinator
        return safari
    }

    func updateUIViewController(_ safari: SFSafariViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        let done: () -> Void
        init(done: @escaping () -> Void) { self.done = done }

        func safariViewControllerDidFinish(_ controller: SFSafariViewController) { done() }
    }
}
