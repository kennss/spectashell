//
//  @file        PushViews.swift
//  @description Settings ▸ Notifications (Docs/design/08-PUSH.md §3.3): this device's switch, Notify This Device, and
//               the user's rules, the same on every device and for every host — what is announced (Needs You,
//               Finished, From Programs, A Command Ends), what comes while the user is at a device, and when the Mac is
//               away.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-30
//
//  It reads the app's PushModel from the environment and shows nothing where it is absent (the app's tests). Nothing
//  is set host by host (§2): a host the user reaches is written for every receiving device by itself.
//

import Hosts
import Push
import SwiftUI

/// Settings ▸ Notifications.
struct NotificationsSettings: View {
    @Environment(PushModel.self) private var push: PushModel?

    var body: some View {
        if let push {
            deviceSection(push)
            rulesSection(push)
            awaySection(push)
        }
    }

    private func deviceSection(_ push: PushModel) -> some View {
        Section {
            Toggle("Notify This Device", isOn: Binding(get: { push.receives }, set: { on in
                Task { await push.setEnabled(on) }
            }))
            if push.waitingForApple {
                LabeledContent("This Device", value: "Waiting for Apple…")
            }
            if let notAllowed = push.notAllowed {
                Text(notAllowed).font(.footnote).foregroundStyle(.red)
            }
            if let problem = push.device.problem {
                Text(problem).font(.footnote).foregroundStyle(.red)
            }
            ForEach(failures(push), id: \.0) { title, problem in
                LabeledContent(title) {
                    Text(problem).font(.footnote).foregroundStyle(.red)
                }
            }
        } footer: {
            Text("When you are away from all your devices, the hosts whose shells are kept tell every device with this "
                 + "on that a program needs you — through SpectaShell's relay, which cannot read what they say. A host "
                 + "is ready once one of your devices has opened a shell there.")
        }
    }

    private func rulesSection(_ push: PushModel) -> some View {
        Section {
            Toggle("Needs You", isOn: rule(push, \.needsYou))
            Toggle("Finished", isOn: rule(push, \.finished))
            Toggle("From Programs", isOn: rule(push, \.fromPrograms))
            Picker("A Command Ends", selection: rule(push, \.commandSeconds)) {
                ForEach(PushRules.commandChoices, id: \.self) { Text(Self.commandName($0)).tag($0) }
            }
        } header: {
            Text("Notify Me When")
        } footer: {
            Text("Needs You is a program asking for your permission, an answer or a sign-in. Finished is a program's "
                 + "run that ended; A Command Ends needs shell integration. These rules are the same on all your "
                 + "devices and for every host.")
        }
    }

    private func awaySection(_ push: PushModel) -> some View {
        Section {
            Picker("While I'm Using SpectaShell", selection: rule(push, \.holdWhileLooking)) {
                Text("Hold Them").tag(true)
                Text("Notify Anyway").tag(false)
            }
            Picker("The Mac Is Away", selection: rule(push, \.macAwayMinutes)) {
                ForEach(PushRules.macAwayChoices, id: \.self) { Text(Self.awayName($0)).tag($0) }
            }
        } footer: {
            Text("Hold Them keeps what comes while you are at one of your devices, and sends it once you have left them "
                 + "all, if the program still needs you. Using the Mac counts while its screen is unlocked and awake, "
                 + "whichever app is in front.")
        }
    }

    /// A rule as a binding: set, it is the user's on every device.
    private func rule<Value>(_ push: PushModel, _ path: WritableKeyPath<PushRules, Value>) -> Binding<Value> {
        Binding(get: { push.rules[keyPath: path] }, set: { value in
            var rules = push.rules
            rules[keyPath: path] = value
            push.setRules(rules)
        })
    }

    /// The hosts whose files could not be written, by their name.
    private func failures(_ push: PushModel) -> [(String, String)] {
        push.failures.map { ref, problem in (push.hostTitle(ref) ?? "A host", problem) }.sorted { $0.0 < $1.0 }
    }

    static func commandName(_ seconds: Int) -> String {
        switch seconds {
        case 0: "Never"
        case 60: "After 1 Minute"
        case let s where s % 60 == 0: "After \(s / 60) Minutes"
        default: "After \(seconds) Seconds"
        }
    }

    static func awayName(_ minutes: Int) -> String {
        minutes == 0 ? "When Locked or Asleep" : "Also After \(minutes) Minutes Idle"
    }
}
