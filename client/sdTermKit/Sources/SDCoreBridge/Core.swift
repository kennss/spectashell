//
//  @file        Core.swift
//  @description The app's handle on SDCore, the Go core linked into it (Docs/design/01-DESIGN.md §4.2): starts it,
//               sends it AppToCore messages and hands every CoreToApp message it sends back to one handler.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  SDCore's C interface is three functions: sdcore_start(callback, context), sdcore_send(bytes, length) and
//  sdcore_stop(). There is one core per process, so there is at most one Core running at a time; starting a second
//  while one runs is a programming error.
//
//  The callback runs on SDCore's goroutines, one call at a time, and must not block: it copies the bytes, decodes
//  them and calls the handler there. The handler hands the message to whatever owns it (the main actor, for
//  terminals) and returns; it never waits for the main thread, which may itself be inside sdcore_send.
//
//  The Core is retained by the C side from start to stop (the context pointer), so a running core is never freed
//  under SDCore's feet.
//

import Foundation
import os
import SDCore
import SwiftProtobuf

/// SDCore, running in this process.
public final class Core: @unchecked Sendable {
    /// Receives each message SDCore sends, on SDCore's thread.
    public typealias Handler = @Sendable (SCCoreToApp) -> Void

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "sdTerm", category: "core")
    private static let running = OSAllocatedUnfairLock(initialState: false)

    private let handler: Handler
    private let state = OSAllocatedUnfairLock(initialState: State.idle)

    private enum State {
        case idle
        case running
        case stopped
    }

    /// A core whose messages go to handler. It does nothing until start.
    public init(handler: @escaping Handler) {
        self.handler = handler
    }

    /// Starts SDCore and sends it Start; Ready follows through the handler.
    public func start(_ settings: SCStart) {
        let starting = state.withLock { state -> Bool in
            guard case .idle = state else { return false }
            state = .running
            return true
        }
        guard starting else { return }
        let first = Core.running.withLock { running -> Bool in
            defer { running = true }
            return !running
        }
        precondition(first, "only one SDCore runs in a process")
        let context = Unmanaged.passRetained(self).toOpaque()
        sdcore_start({ context, bytes, length in
            guard let context else { return }
            let core = Unmanaged<Core>.fromOpaque(context).takeUnretainedValue()
            let data = bytes.map { Data(bytes: $0, count: length) } ?? Data()
            core.receive(data)
        }, context)
        send(SCAppToCore.with { $0.start = settings })
    }

    /// Sends SDCore one message. The bytes are copied before this returns.
    public func send(_ message: SCAppToCore) {
        guard state.withLock({ if case .running = $0 { return true } else { return false } }) else { return }
        let data: Data
        do {
            data = try message.serializedData()
        } catch {
            Core.log.error("a message for SDCore could not be encoded: \(error, privacy: .public)")
            return
        }
        data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            sdcore_send(UnsafeMutablePointer(mutating: base), buffer.count)
        }
    }

    /// Lets go of every terminal, leaving each program to its keeper, and stops SDCore. Nothing is received after.
    public func stop() {
        let stopping = state.withLock { state -> Bool in
            guard case .running = state else { return false }
            state = .stopped
            return true
        }
        guard stopping else { return }
        sdcore_stop()
        Unmanaged.passUnretained(self).release()
        Core.running.withLock { $0 = false }
    }

    private func receive(_ data: Data) {
        guard state.withLock({ if case .running = $0 { return true } else { return false } }) else { return }
        do {
            handler(try SCCoreToApp(serializedBytes: data))
        } catch {
            Core.log.error("a message from SDCore could not be decoded: \(error, privacy: .public)")
        }
    }
}
