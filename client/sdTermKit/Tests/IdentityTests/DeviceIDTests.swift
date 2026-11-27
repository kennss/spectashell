//
//  @file        DeviceIDTests.swift
//  @description This device's id (DeviceID.swift): the Keychain's, else the defaults' from a build before, else a new
//               one, kept where it is missing; a Keychain that cannot be read is not written.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-11-27
//  @lastUpdated 2026-11-27
//
//  The choice alone: nothing here touches the Keychain or the defaults.
//

import Testing
@testable import Identity

struct DeviceIDTests {
    @Test func theKeychainsIdWinsAndTheDefaultsFollow() {
        let kept = DeviceID.resolve(kept: "K", readable: true, defaults: "K", make: { "new" })
        #expect(kept.id == "K" && !kept.keep && !kept.setDefaults)
        // Installed again: the defaults are gone, the Keychain is not.
        let reinstalled = DeviceID.resolve(kept: "K", readable: true, defaults: nil, make: { "new" })
        #expect(reinstalled.id == "K" && !reinstalled.keep && reinstalled.setDefaults)
    }

    @Test func aBuildBeforeKeepsItsIdAndANewDeviceMakesOne() {
        let updated = DeviceID.resolve(kept: nil, readable: true, defaults: "D", make: { "new" })
        #expect(updated.id == "D" && updated.keep && !updated.setDefaults)
        let first = DeviceID.resolve(kept: nil, readable: true, defaults: nil, make: { "new" })
        #expect(first.id == "new" && first.keep && first.setDefaults)
        let empty = DeviceID.resolve(kept: "", readable: true, defaults: "", make: { "new" })
        #expect(empty.id == "new" && empty.keep)
    }

    @Test func aKeychainNotReadIsNotWritten() {
        let locked = DeviceID.resolve(kept: nil, readable: false, defaults: "D", make: { "new" })
        #expect(locked.id == "D" && !locked.keep)
    }
}
