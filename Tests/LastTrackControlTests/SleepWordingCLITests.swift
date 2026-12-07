import LastTrackCore
import Foundation
import Testing

@testable import LastTrackControl

// While the end action is "shut down" and the Automation permission is not granted, the Mac is put
// to sleep instead: the CLI's status and arm replies say sleep, and status carries one line about it.

private func armedReport(_ permission: AppleEventPermission, action: EndAction = .shutdown, armed: Bool = true) -> StatusReport {
    var settings = Settings.defaults
    settings.endAction = action
    let policy = armed
        ? PolicyState(shutdown: .armed(grace: 120, workSeen: true, idleSince: referenceDate - 30)) : PolicyState.initial
    return StatusReport(
        app: .running, snapshot: Snapshot(takenAt: referenceDate, sessions: []), now: referenceDate, settings: settings,
        policy: policy, power: .unknown, dryRun: false, automationPermission: permission)
}

private func withoutWarning(_ text: String) -> String {
    text.components(separatedBy: "\n").filter { !$0.contains(AutomationConsent.notGrantedWarning) && !$0.hasPrefix("  Warning") && !$0.hasPrefix("  Attention") }
        .joined(separator: "\n")
}

@Test(arguments: [AppleEventPermission.wouldPrompt, .denied, .unknown])
func statusSaysSleepAndCarriesOneWarningLineWhenTheShutdownIsArmedWithoutTheConsent(_ permission: AppleEventPermission) {
    let text = CLIRender.status(armedReport(permission))
    #expect(text.contains("armed, sleeps 2 min after the last agent"))
    // The warning line is the one place that names the shutdown, as what is given up.
    #expect(!withoutWarning(text).lowercased().contains("shut"))
    #expect(text.contains("  Sleep  "), "the row is labelled with the action the Mac will take")
    #expect(text.contains("Warning  "))
    #expect(text.components(separatedBy: AutomationConsent.notGrantedWarning).count == 2, "the line appears once")

    let inFrench = french { CLIRender.status(armedReport(permission)) }
    #expect(inFrench.contains("armé, veille 2 min après le dernier agent"))
    #expect(!withoutWarning(inFrench).lowercased().contains("extinction"))
    #expect(inFrench.contains("  Mise en veille  "))
    #expect(french { AutomationConsent.notGrantedWarning }.contains("veille au lieu de s’éteindre"))
    #expect(inFrench.contains(french { AutomationConsent.notGrantedWarning }))
}

@Test func statusKeepsTheShutdownWordsWithTheConsentGranted() {
    let text = CLIRender.status(armedReport(.granted))
    #expect(text.contains("armed, shuts down 2 min after the last agent"))
    #expect(!text.contains("Warning"))
    #expect(!text.contains(AutomationConsent.notGrantedWarning))
}

@Test func statusHasNoConsentLineWhenDisarmedOrWhenTheActionIsSleep() {
    #expect(!CLIRender.status(armedReport(.denied, armed: false)).contains(AutomationConsent.notGrantedWarning))
    // The end action sleep needs no consent: its own row says sleep and nothing more is said.
    let sleep = CLIRender.status(armedReport(.denied, action: .sleep))
    #expect(sleep.contains("armed, sleeps 2 min after the last agent"))
    #expect(!sleep.contains(AutomationConsent.notGrantedWarning))
}

@Test func theArmedReminderSaysSleepWhenTheMacWillSleep() {
    let report = armedReport(.denied)
    let text = CLIRender.shutdownConfirmation(report)
    #expect(text.contains("The Mac will sleep after the last agent. To cancel: lasttrack shutdown disarm"))
    #expect(!text.lowercased().contains("shut down"))
    let inFrench = french { CLIRender.shutdownConfirmation(report) }
    #expect(inFrench.contains("Le Mac se mettra en veille après le dernier agent"))
    #expect(!inFrench.lowercased().contains("éteindra"))
    #expect(!inFrench.lowercased().contains("extinction"))

    let granted = CLIRender.shutdownConfirmation(armedReport(.granted))
    #expect(granted.contains("The Mac will shut down after the last agent."))
    #expect(granted.contains("Shut down when everyone is done"))
}

@Test(arguments: [AppleEventPermission.denied, .unknown])
func anArmReplyWithoutTheConsentSaysSleepAndWarnsOnce(_ permission: AppleEventPermission) async throws {
    let consent: AutomationConsent = permission == .denied ? .denied : .unknown
    let socket = TempSocket()
    let server = try startServer(on: socket) { _ in
        var response = ControlResponse.success(armedReport(permission))
        response.automationConsent = consent
        response.warning = consent == .denied ? AutomationConsent.deniedWarning : AutomationConsent.notGrantedWarning
        return response
    }
    defer { server.stop() }
    let capture = Capture()
    let env = makeEnvironment(socket: socket.path, capture: capture)

    let code = await offThePool { CLI.run(arguments: ["shutdown", "arm"], environment: env) }

    #expect(code == 0)
    #expect(capture.out.contains("armed, sleeps 2 min after the last agent"))
    #expect(capture.out.contains("The Mac will sleep after the last agent"))
    #expect(capture.out.contains("Sleep when everyone is done: armed"), "the reply is titled with the action that will happen")
    #expect(!capture.out.lowercased().contains("shut down"))
    #expect(!capture.out.lowercased().contains("shuts down"))
    let warning = consent == .denied ? AutomationConsent.deniedWarning : AutomationConsent.notGrantedWarning
    #expect(capture.out.components(separatedBy: warning).count == 2)
}

@Test func theJSONStatusCarriesWillSleepWithoutChangingTheChosenAction() async throws {
    let socket = TempSocket()
    let server = try startServer(on: socket) { _ in .success(armedReport(.denied)) }
    defer { server.stop() }
    let capture = Capture()
    let env = makeEnvironment(socket: socket.path, capture: capture)

    let code = await offThePool { CLI.run(arguments: ["status", "--json"], environment: env) }

    #expect(code == 0)
    let object = try #require(JSONSerialization.jsonObject(with: Data(capture.out.utf8)) as? [String: Any])
    let shutdown = try #require(object["shutdown"] as? [String: Any])
    #expect(shutdown["endAction"] as? String == "shutdown")
    #expect(shutdown["willSleep"] as? Bool == true)
    #expect((shutdown["detail"] as? String)?.contains("sleeps") == true)
}
