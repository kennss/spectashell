//
//  @file        BootID.swift
//  @description Which boot of this machine it is: the kernel's boot time (kern.boottime), the Mac's counterpart of
//               Linux's boot_id. A saved layout records it, so the next launch can tell a restart — which no shell
//               survives — from the app merely being quit (Docs/design/02-CONNECTIONS.md §1).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  The microseconds are written in six digits, as the core's hostboot gives this Mac's boot to the Running section
//  (and a host's keeper program its own): one shell listed both as this Mac's and through a host of the book that is
//  this Mac is one shell only when the two boots read the same.
//

import Foundation

enum BootID {
    /// "<seconds>.<microseconds>" of the last boot; "" when it cannot be read.
    static var current: String {
        var time = timeval()
        var size = MemoryLayout<timeval>.size
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &time, &size, nil, 0) == 0 else { return "" }
        return String(format: "%ld.%06d", time.tv_sec, time.tv_usec)
    }
}
