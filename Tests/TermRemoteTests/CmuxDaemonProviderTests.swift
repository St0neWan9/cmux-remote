import Foundation
import Testing
import TermRemoteCore
import TermRemoteGhostty
@testable import TermRemoteBridge

@Suite struct CmuxDaemonProviderTests {
    private func makeProvider(source: TuiResourceFixture, ledger: MutationLedger = MutationLedger()) -> CmuxDaemonProvider {
        let home = URL(fileURLWithPath: "/nonexistent-fixture")
        let adapter = TuiControlAdapter(
            client: source,
            transcripts: .init(claudeRoot: home.appendingPathComponent(".claude"), codexRoot: home.appendingPathComponent(".codex")),
            decisions: ledger,
            restoreChecks: 2,
            restoreInterval: .milliseconds(5)
        )
        let router = CmuxBackendRouter(desktop: nil, daemon: adapter)
        let descriptor = ProviderDescriptor(
            id: ProviderIdentity.providerID(kind: .cmuxDaemon, instance: "fixture-host"),
            kind: .cmuxDaemon,
            name: "cmux-tui",
            hostID: "fixture-host",
            hostName: "Fixture Mac",
            capabilities: [.spaces, .layout, .terminals, .screen, .input]
        )
        return CmuxDaemonProvider(descriptor: descriptor, router: router, mutations: ledger)
    }

    @Test func exposesDaemonTerminalsWithVTSnapshotsAndOrderedInput() async throws {
        let source = TuiResourceFixture()
        let provider = makeProvider(source: source)

        let spaces = try await provider.spaces()
        let space = try #require(spaces.first)
        let terminals = try await provider.terminals(spaceID: space.id)
        let terminal = try #require(terminals.first)

        let snapshot = try await provider.snapshot(terminalID: terminal.id)
        #expect(snapshot.format == "vt")
        #expect(snapshot.columns == 80)
        #expect(snapshot.rows == 8)
        let vt = try #require(snapshot.vt)
        #expect(!vt.isEmpty)

        // Feed the daemon's VT replay directly into libghostty-vt.
        let engine = try GhosttyTerminalEngine(columns: snapshot.columns, rows: snapshot.rows)
        let frame = engine.loadSnapshot(columns: snapshot.columns, rows: snapshot.rows, vt: vt, fallbackText: snapshot.text)
        #expect(frame.bracketedPaste)
        #expect(frame.plainText.contains("Try a task"))

        let opID = UUID()
        let input = TerminalInputRequest(text: "\u{1b}[A", submit: false, operationID: opID)
        let receipt = try await provider.send(input, clientID: "phone-1", terminalID: terminal.id, authorize: {})
        #expect(receipt.operationID == opID)
        #expect(receipt.accepted)
        #expect(await source.effects.count == 1)
        #expect(await source.effects.first?.1["text"]?.string == "\u{1b}[A")

        // Retrying the same operationID returns the cached receipt without duplicating the keypress.
        let replayed = try await provider.send(input, clientID: "phone-1", terminalID: terminal.id, authorize: {})
        #expect(replayed.operationID == opID)
        #expect(await source.effects.count == 1)
    }

    @Test func rejectsStoppedTerminalAndOutcomeUnknownWrite() async throws {
        let source = TuiResourceFixture()
        let provider = makeProvider(source: source)
        let space = try #require(try await provider.spaces().first)
        let terminal = try #require(try await provider.terminals(spaceID: space.id).first)

        // Outcome-unknown write must fail and never replay under the same operationID.
        await source.configure(lost: true)
        let opID = UUID()
        do {
            _ = try await provider.send(TerminalInputRequest(text: "x", submit: false, operationID: opID),
                                        clientID: "phone-1", terminalID: terminal.id, authorize: {})
            Issue.record("Expected outcome_unknown error")
        } catch let error as BridgeError {
            #expect(error.code == "outcome_unknown")
        }

        await source.configure(lost: false)
        do {
            _ = try await provider.send(TerminalInputRequest(text: "x", submit: false, operationID: opID),
                                        clientID: "phone-1", terminalID: terminal.id, authorize: {})
            Issue.record("Expected cached outcome_unknown error without retrying")
        } catch let error as BridgeError {
            #expect(error.code == "outcome_unknown")
        }
        #expect(await source.effects.count == 1)

        // Stopped terminal refuses both mirror snapshots and input.
        await source.stopTerminal()
        do {
            _ = try await provider.snapshot(terminalID: terminal.id)
            Issue.record("Expected mirror_unsupported for stopped terminal")
        } catch let error as BridgeError {
            #expect(error.code == "mirror_unsupported")
        }
        do {
            _ = try await provider.send(TerminalInputRequest(text: "y", submit: false, operationID: UUID()),
                                        clientID: "phone-1", terminalID: terminal.id, authorize: {})
            Issue.record("Expected stale_binding for stopped terminal")
        } catch let error as BridgeError {
            #expect(error.code == "stale_binding")
        }
    }
}
