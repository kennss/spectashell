//
//  @file        SavedDestination+Core.swift
//  @description A saved pane's host (Layout's SavedDestination) made from where its shell connects (SDCore's
//               Destination), for the saved layout.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  Layout knows nothing of SDCore's messages (sdTermKit's targets stay apart); the app joins the two here.
//

import Layout
import SDCoreBridge

extension SavedDestination {
    init(_ destination: SCDestination) {
        self.init(host: destination.host, user: destination.user, port: Int(destination.port), jump: destination.jump,
                  forwardAgent: destination.forwardAgent)
    }
}
