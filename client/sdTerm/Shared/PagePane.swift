//
//  @file        PagePane.swift
//  @description What a window shows for a page beside a shell (Docs/design/05-WINDOWS.md §2): a bar — Back, Forward,
//               Reload, the address field (a port page's host before it), the last download, Open in Browser and Close
//               — over the page's web view, and over the page what keeps it from showing, with Try Again.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//
//  While a coding agent uses the page (05-WINDOWS.md §3, PageAgents), the bar names it, so the user knows the clicks
//  and typing on the page are not their own.
//
//  The web view is the page's (WebPage.webView), so a pane laid out again (a split made around it) shows the same page
//  rather than loading it anew. `focusRequest` raised gives it the keyboard on the Mac, as a terminal pane's does.
//  `covered` (the iPhone's tab switcher over it) takes the keyboard from the page, as from a terminal pane; uncovered,
//  the page's field is not focused again — the user taps it, as in a browser.
//
//  The address field (2026-10-27, the pane a browser) shows where the page is — a port's as its shell prints it
//  ("http://localhost:8188/lab"), so the address typed and the one shown are alike — and takes an address or words to
//  search for (WebPage.submit). It takes the keyboard for a new blank page and at Open Location (WebPage.wantsAddress);
//  left without Return, it shows where the page is again. The page's title is its tooltip.
//

import SwiftUI
import WebKit

struct PagePane: View {
    let page: WebPage
    /// What the address field holds while it is edited.
    @Environment(TerminalSettingsStore.self) private var settings
    @State private var typed = ""
    @FocusState private var addressFocused: Bool
    /// Each new value makes the page take the keyboard once.
    var focusRequest = 0
    /// Something is drawn over the pane: the page gives up the keyboard.
    var covered = false
    /// The page took the keyboard: its pane becomes the one in use.
    var tookFocus: () -> Void = {}
    /// Try Again: the forward held again and the page loaded.
    let retry: () -> Void
    /// Open in Browser: the page at its address here, in the platform's browser.
    let openInBrowser: (URL) -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            bar
            PageWebViewHost(page: page, focusRequest: focusRequest, covered: covered, tookFocus: tookFocus)
                .overlay {
                    if !page.problem.isEmpty { problem }
                }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(page.isWeb ? "page.web" : "page.\(page.port)")
    }

    private var bar: some View {
        HStack(spacing: 4) {
            button("chevron.left", "Back", enabled: page.canGoBack) { page.goBack() }
            button("chevron.right", "Forward", enabled: page.canGoForward) { page.goForward() }
            if page.isLoading {
                button("xmark", "Stop Loading", enabled: true) { page.stopLoading() }
            } else {
                button("arrow.clockwise", "Reload", enabled: true) { page.reload() }
            }
            addressField
                .padding(.leading, 4)
            if page.agentsStopped {
                agentCapsule("Agents stopped", symbol: "hand.raised", colour: SD.amber, action: "Allow",
                             help: "Let agents use this page again") {
                    page.agentsStopped = false
                }
                .accessibilityIdentifier("page.agentsStopped")
            } else if !page.agent.isEmpty {
                agentCapsule(page.agent + " is using this page", symbol: "sparkles", colour: SD.tint, action: "Stop",
                             help: "Stop agents using this page: their commands to it are refused") {
                    page.agentsStopped = true
                    page.agent = ""
                }
                .accessibilityIdentifier("page.agent")
            }
            if !page.downloaded.isEmpty {
                Text(page.downloaded).font(.system(size: 11)).foregroundStyle(SD.sub).lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityIdentifier("page.downloaded")
            }
            button("safari", "Open in Browser", enabled: page.urlOutside != nil) {
                if let url = page.urlOutside { openInBrowser(url) }
            }
            button("xmark.square", "Close Page", enabled: true, action: close)
                .accessibilityIdentifier("page.close")
        }
        .padding(.horizontal, 8)
        .frame(height: 36)
        .animation(.easeOut(duration: 0.2), value: page.agent)
        .animation(.easeOut(duration: 0.2), value: page.agentsStopped)
        .background(SD.chrome)
        .overlay(alignment: .bottom) { Rectangle().fill(SD.sep).frame(height: 1) }
    }

    /// Where the page is, editable: a port page's host first, then its address.
    private var addressField: some View {
        HStack(spacing: 6) {
            if !page.isWeb {
                Text(page.hostName).font(.system(size: 11, weight: .semibold)).foregroundStyle(SD.sub).lineLimit(1)
                    .fixedSize()
            }
            TextField("Search or enter an address", text: $typed)
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(SD.text)
                .focused($addressFocused)
                #if os(iOS)
                .keyboardType(.webSearch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                #endif
                .onSubmit {
                    page.submit(typed, search: settings.searchEngine)
                    addressFocused = false
                }
                .accessibilityIdentifier("page.address")
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 24, maxHeight: 24)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(SD.field))
        .help(page.title)
        .onAppear {
            typed = page.addressText
            takeAddress()
        }
        .onChange(of: page.addressText) { _, now in
            if !addressFocused { typed = now }
        }
        .onChange(of: page.wantsAddress) { _, _ in takeAddress() }
        // Left without Return: where the page is, again.
        .onChange(of: addressFocused) { _, focused in
            if !focused { typed = page.addressText }
        }
    }

    /// The address field takes the keyboard when the page asks (a new blank page, Open Location).
    private func takeAddress() {
        guard page.wantsAddress else { return }
        page.wantsAddress = false
        // After this pass: the field may only now be in its window.
        DispatchQueue.main.async { addressFocused = true }
    }

    /// What agents may do on the page, said in its bar, with the button that changes it (Stop, Allow).
    private func agentCapsule(_ text: String, symbol: String, colour: Color, action: String, help: String,
                              run: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Label(text, systemImage: symbol).lineLimit(1)
            Button(action, action: run)
                .buttonStyle(.plain).fontWeight(.semibold)
                .help(help)
                .accessibilityIdentifier("page.agent." + action.lowercased())
        }
        .font(.system(size: 11, weight: .medium)).foregroundStyle(colour)
        .padding(.horizontal, 8).frame(height: 22)
        .background(Capsule().fill(colour.opacity(0.14)))
        .transition(.opacity)
        .accessibilityElement(children: .contain)
    }

    private func button(_ symbol: String, _ label: String, enabled: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? SD.text : SD.faint)
        .disabled(!enabled)
        .accessibilityLabel(label)
        .help(label)
    }

    /// What keeps the page from showing, over it, with Try Again.
    private var problem: some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 22)).foregroundStyle(SD.amber)
            Text(verbatim: page.isWeb ? page.url?.host() ?? "" : "\(page.hostName) :\(page.port)")
                .font(.system(size: 14, weight: .semibold))
            Text(page.problem).font(.system(size: 12.5)).foregroundStyle(SD.sub).multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            Button("Try Again", action: retry)
                .buttonStyle(SDButtonStyle(kind: .primary, height: 30))
                .accessibilityIdentifier("page.retry")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SD.win)
    }
}

/// The page's own web view in the pane.
#if os(macOS)
private struct PageWebViewHost: NSViewRepresentable {
    let page: WebPage
    let focusRequest: Int
    let covered: Bool
    let tookFocus: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PageWebView {
        page.tookFocus = tookFocus
        return page.webView
    }

    func updateNSView(_ view: PageWebView, context: Context) {
        page.tookFocus = tookFocus
        if covered != context.coordinator.covered {
            context.coordinator.covered = covered
            if covered, let window = view.window, let held = window.firstResponder as? NSView, held.isDescendant(of: view) {
                window.makeFirstResponder(nil)
            }
        }
        guard context.coordinator.focusRequest != focusRequest else { return }
        context.coordinator.focusRequest = focusRequest
        // After this pass: the view may only now be put in its window.
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
    }

    final class Coordinator {
        var focusRequest = 0
        var covered = false
    }
}
#else
private struct PageWebViewHost: UIViewRepresentable {
    let page: WebPage
    let focusRequest: Int
    let covered: Bool
    let tookFocus: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PageWebView {
        page.tookFocus = tookFocus
        return page.webView
    }

    func updateUIView(_ view: PageWebView, context: Context) {
        page.tookFocus = tookFocus
        if covered != context.coordinator.covered {
            context.coordinator.covered = covered
            // The page's content, not the web view, holds the keyboard: ended from the web view, it ends there too.
            if covered { view.endEditing(true) }
        }
    }

    final class Coordinator {
        var covered = false
    }
}
#endif
