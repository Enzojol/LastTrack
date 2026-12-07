import LastTrackCore
import Foundation
import Testing

func line<T: Encodable>(_ value: T) throws -> String {
    String(decoding: try ControlWire.encodeLine(value), as: UTF8.self)
}

@Suite struct RequestShapes {
    @Test(arguments: [
        (ControlRequest.status, #"{"cmd":"status"}"#),
        (.setLidAwake(on: true, scope: nil), #"{"cmd":"setLidAwake","on":true}"#),
        (.setLidAwake(on: false, scope: .always), #"{"cmd":"setLidAwake","on":false,"scope":"always"}"#),
        (.setKeepAwakeWhileWorking(on: false), #"{"cmd":"setKeepAwakeWhileWorking","on":false}"#),
        (.setKeepAwakeWhileWorking(on: true), #"{"cmd":"setKeepAwakeWhileWorking","on":true}"#),
        (.armShutdown(grace: nil), #"{"cmd":"armShutdown"}"#),
        (.armShutdown(grace: 300), #"{"cmd":"armShutdown","grace":300}"#),
        (.disarmShutdown, #"{"cmd":"disarmShutdown"}"#),
        (.cancelCountdown, #"{"cmd":"cancelCountdown"}"#),
        (.doctor, #"{"cmd":"doctor"}"#),
    ])
    func encodesToOneStableLine(request: ControlRequest, json: String) throws {
        #expect(try line(request) == json + "\n")
        #expect(try ControlWire.decodeLine(ControlRequest.self, from: Data((json + "\r\n").utf8)) == request)
    }

    @Test(arguments: [#"{"cmd":"reboot"}"#, #"{"on":true}"#, #"{"cmd":"setLidAwake"}"#, #"{"cmd":"setKeepAwakeWhileWorking"}"#, #"{"cmd":"armShutdown","grace":-1}"#, "not json"])
    func rejectsBadLines(json: String) {
        #expect(throws: (any Error).self) {
            try ControlWire.decodeLine(ControlRequest.self, from: Data(json.utf8))
        }
    }

    @Test func theDryRunRequirementTravelsAsAFieldAndDefaultsToFalse() throws {
        let wrapped = ControlRequest.armShutdown(grace: 300).requiringDryRun()
        #expect(try line(wrapped) == #"{"cmd":"armShutdown","grace":300,"requireDryRun":true}"# + "\n")
        #expect(try ControlWire.decodeLine(ControlRequest.self, from: try ControlWire.encodeLine(wrapped)) == wrapped)
        #expect(wrapped.requireDryRun && wrapped.unwrapped == .armShutdown(grace: 300))
        #expect(wrapped.userCommand == .armShutdown(grace: 300))

        // A request from an older CLI has no field: it is the plain request.
        let old = try ControlWire.decodeLine(ControlRequest.self, from: Data(#"{"cmd":"disarmShutdown"}"#.utf8))
        #expect(old == .disarmShutdown && !old.requireDryRun)
        let explicitFalse = try ControlWire.decodeLine(
            ControlRequest.self, from: Data(#"{"cmd":"setLidAwake","on":true,"requireDryRun":false}"#.utf8))
        #expect(explicitFalse == .setLidAwake(on: true, scope: nil))

        // Every switching request can carry it; read-only ones are left plain.
        for request in [ControlRequest.setLidAwake(on: true, scope: nil), .armShutdown(grace: nil), .disarmShutdown, .cancelCountdown] {
            #expect(request.requiringDryRun().requireDryRun)
        }
        #expect(ControlRequest.status.requiringDryRun() == .status)
        #expect(ControlRequest.doctor.requiringDryRun() == .doctor)
        let readOnly = try ControlWire.decodeLine(ControlRequest.self, from: Data(#"{"cmd":"status","requireDryRun":true}"#.utf8))
        #expect(readOnly == .status)
    }

    @Test func userCommandMapping() {
        #expect(ControlRequest.status.userCommand == nil)
        #expect(ControlRequest.doctor.userCommand == nil)
        #expect(ControlRequest.armShutdown(grace: 60).userCommand == .armShutdown(grace: 60))
        #expect(ControlRequest.setLidAwake(on: true, scope: .agents).userCommand == .setLidAwake(on: true, scope: .agents))
        #expect(ControlRequest.cancelCountdown.userCommand == .cancelCountdown)
    }
}

@Suite struct ResponseShapes {
    @Test func failureLine() throws {
        let response = ControlResponse.failure(.permissionMissing, "Permission needed.")
        #expect(try line(response)
            == #"{"doctor":null,"error":{"code":"permissionMissing","message":"Permission needed."},"ok":false,"status":null}"# + "\n")
        #expect(ControlErrorCode.permissionMissing.exitCode == .refused)
        #expect(ControlErrorCode.badRequest.exitCode == .usage)
    }

    @Test func doctorRoundTrip() throws {
        let doctor = DoctorReport(
            privilegeRule: .missing, appleEventPermission: .wouldPrompt, loginItem: .enabled, appVersion: "0.1.0",
            cliVersion: "0.1.0", macOSVersion: "26.6.1", claudeVersion: nil, dryRun: true, ownsSleepDisabled: false)
        let data = try ControlWire.encodeLine(ControlResponse.success(doctor))
        #expect(String(decoding: data, as: UTF8.self).contains(#""claudeVersion":null"#))
        #expect(String(decoding: data, as: UTF8.self).contains(#""bootResetInstalled":false"#))
        #expect(try ControlWire.decodeLine(ControlResponse.self, from: data) == .success(doctor))
        // An older app's doctor has no bootResetInstalled.
        let old = String(decoding: data, as: UTF8.self).replacingOccurrences(of: #""bootResetInstalled":false,"#, with: "")
        #expect(try ControlWire.decodeLine(ControlResponse.self, from: Data(old.utf8)).doctor?.bootResetInstalled == false)
    }

    @Test func statusResponseRoundTrip() throws {
        let report = StatusReport(
            app: .running, snapshot: .sampleBusyNight(now: t0), now: t0, settings: Settings(lidAwake: true),
            policy: PolicyState(lidAwake: .holding, shutdown: .countdown(grace: 120, endsAt: t0 + 43)),
            power: .unknown, dryRun: true)
        let data = try ControlWire.encodeLine(ControlResponse.success(report))
        #expect(data.filter { $0 == 0x0A }.count == 1)
        #expect(try ControlWire.decodeLine(ControlResponse.self, from: data) == .success(report))
    }
}

@Suite struct StatusShape {
    @Test func appNotRunningHasNullSwitches() throws {
        let report = StatusReport(app: .notRunning, snapshot: .empty(at: t0), now: t0)
        #expect(try line(report) == #"""
            {"app":"notRunning","display":null,"dryRun":null,"generatedAt":"2026-12-06T02:32:20Z","idleSleep":null,"lidAwake":null,"manualHold":null,"power":null,"schema":1,"sessions":[],"shutdown":null,"waiting":[],"work":{"agentCount":0,"present":false,"scanFailed":false,"sessionCount":0,"uncertainCount":0,"waitingCount":0,"waitingHoldSeconds":null}}
            """# + "\n")
    }

    @Test func runningAppDocumentedShape() throws {
        let snapshot = Snapshot(takenAt: t0, sessions: [
            AgentSession(
                id: "s1", pid: 11773, name: "Build", status: .busy, since: t0 - 3840, cwd: "/Users/me/Code/LastTrack",
                children: [
                    AgentChild(id: "c2", name: "build:ui", kind: .workflow, phase: "Build", since: t0 - 60),
                    AgentChild(id: "c1", name: "probe", kind: .agent, since: t0 - 600),
                ]),
            AgentSession(id: "s2", pid: 3220, name: "gym-tracker", status: .waiting, since: t0 - 120, cwd: "/Users/me/Code/gym-tracker", waitingFor: "input needed"),
            AgentSession(id: "s3", pid: 4000, name: "Idle", status: .idle, since: t0 - 5, cwd: "/tmp"),
        ])
        let report = StatusReport(
            app: .running, snapshot: snapshot, now: t0, settings: Settings(lidAwake: true),
            policy: PolicyState(
                lidAwake: .holding, shutdown: .armed(grace: 120, workSeen: true, idleSince: nil), idleAssertionHeld: true,
                idleAwake: .holding),
            power: PowerReadings(onBattery: true, batteryPercent: nil, thermal: .fair, lidClosed: true, sleepDisabled: true),
            dryRun: false)
        let expected = #"""
            {"app":"running","display":{"held":false,"setting":false},"dryRun":false,"generatedAt":"2026-12-06T02:32:20Z",\#
            "idleSleep":{"detail":"idle sleep prevented: agents at work","prevented":true,"setting":true,"state":"holding"},\#
            "lidAwake":{"capHours":12,"detail":"on","enabled":true,"problem":null,"scope":"agents","state":"holding"},\#
            "manualHold":{"active":false,"detail":"off","endsAt":null,"secondsLeft":null},\#
            "power":{"batteryPercent":null,"batteryUnreadable":false,"externalDisplayConnected":false,"lidClosed":true,"onBattery":true,"sleepDisabled":true,"thermal":"fair"},\#
            "schema":1,\#
            "sessions":[{"activeShells":0,"backgroundShells":0,"children":[\#
            {"elapsedSeconds":600,"id":"c1","kind":"agent","name":"probe","phase":null,"since":"2026-12-06T02:22:20Z"},\#
            {"elapsedSeconds":60,"id":"c2","kind":"workflow","name":"build:ui","phase":"Build","since":"2026-12-06T02:31:20Z"}],\#
            "cwd":"/Users/me/Code/LastTrack","elapsedSeconds":3840,"id":"s1","idleShells":0,"name":"Build","pid":11773,"profile":null,\#
            "since":"2026-12-06T01:28:20Z","source":"sessionFile","status":"busy","suspended":false,"tool":"claudeCode"}],\#
            "shutdown":{"detail":"armed, shuts down 2 min after the last agent","endAction":"shutdown","graceSeconds":120,"pendingFallback":null,"secondsLeft":null,"state":"armed","willSleep":false},\#
            "waiting":[{"elapsedSeconds":120,"id":"s2","name":"gym-tracker","pid":3220,"profile":null,"since":"2026-12-06T02:30:20Z","tool":"claudeCode","waitingFor":"input needed"}],\#
            "work":{"agentCount":3,"present":true,"scanFailed":false,"sessionCount":1,"uncertainCount":0,"waitingCount":1,"waitingHoldSeconds":480}}
            """#
        #expect(try line(report) == expected + "\n")
    }

    @Test func waitingAloneIsWorkWithinPatience() {
        let snapshot = Snapshot(takenAt: t0, sessions: [session("w", status: .waiting, since: t0 - 60)])
        #expect(StatusReport(app: .notRunning, snapshot: snapshot, now: t0).work.present)
        #expect(!StatusReport(app: .notRunning, snapshot: snapshot, now: t0 + 600).work.present)
    }
}
