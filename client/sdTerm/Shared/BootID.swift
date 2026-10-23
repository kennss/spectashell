//
//  @file        BootID.swift
//  @description Which boot of this machine it is: the kernel's boot time (kern.boottime), the Mac's counterpart of
//               Linux's boot_id. A saved layout records it, so the next launch can tell a restart — which no shell
//               survives — from the app merely being quit (Docs/DESIGN.md §5.1).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//

import Darwin

enum BootID {
    /// "<seconds>.<microseconds>" of the last boot; "" when it cannot be read.
    static var current: String {
        var time = timeval()
        var size = MemoryLayout<timeval>.size
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &time, &size, nil, 0) == 0 else { return "" }
        return "\(time.tv_sec).\(time.tv_usec)"
    }
}
