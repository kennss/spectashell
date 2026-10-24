//
//  @file        HostIconsTests.swift
//  @description The host tiles' pictures (HostIcons.xcassets, scripts/make-host-icons.py): every host kind has its icon,
//               the operating systems SDCore's probe names on Kennt's hosts have their logo with its colours, and a
//               system with no logo (Synology's is its name written out) shows no badge.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-25
//

#if os(macOS)
import AppKit
import Hosts
import Testing
@testable import sdTerm

@MainActor
struct HostIconsTests {
    @Test func everyKindHasItsIcon() {
        for kind in HostKind.allCases {
            #expect(NSImage(named: kind.iconName) != nil, "\(kind)")
        }
    }

    @Test func theSystemsOfTheHostsHaveTheirLogos() {
        for os in ["macos", "ubuntu", "debian", "raspbian", "fedora", "linux", "openwrt", "freebsd"] {
            #expect(OSLogo.exists(os), "\(os)")
            #expect(NSColor(named: "os.\(os).fill") != nil && NSColor(named: "os.\(os).mark") != nil, "\(os)")
        }
        #expect(!OSLogo.exists("synology") && !OSLogo.exists("qnap") && !OSLogo.exists("plan9"))
    }
}
#endif
