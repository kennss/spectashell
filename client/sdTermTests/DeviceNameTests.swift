//
//  @file        DeviceNameTests.swift
//  @description This device's default name (DeviceName.swift): the Mac's own; an iPad's or iPhone's model by its
//               identifier, from the table Xcode's device types make (DeviceModels.swift) — two iPads were both "iPad".
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-25
//

#if os(macOS)
import AppKit
import Testing
@testable import sdTerm

@MainActor
struct DeviceNameTests {
    @Test func theMacIsNamedAsItsOwnerNamedIt() {
        #expect(DeviceName.defaultName == (Host.current().localizedName ?? ProcessInfo.processInfo.hostName))
        #expect(!DeviceName.modelIdentifier.isEmpty)
    }

    @Test func eachDeviceOfKenntsHasItsModelsName() {
        #expect(DeviceModels.names["iPad17,1"] == "iPad Pro 11-inch (M5)")
        #expect(DeviceModels.names["iPad8,9"] == "iPad Pro (11-inch) (2nd generation)")
        #expect(DeviceModels.names["iPhone14,5"] == "iPhone 13")
    }
}
#endif
