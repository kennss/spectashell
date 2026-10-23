//
//  @file        LinkButtonStyle.swift
//  @description A button drawn as a link where the platform has that style (the Mac), and as a plain borderless button
//               elsewhere — the iPad and iPhone have no link button style.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//

import SwiftUI

extension View {
    /// The platform's link look for a button: `.link` on the Mac, `.borderless` on the iPad and iPhone.
    @ViewBuilder func linkButton() -> some View {
        #if os(macOS)
        buttonStyle(.link)
        #else
        buttonStyle(.borderless)
        #endif
    }
}
