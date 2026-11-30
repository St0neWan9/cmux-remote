import Foundation
import Testing
import TermRemoteCore
import TermRemoteClient
@testable import TermRemoteBridge

@Suite struct AgentQuotaTests {
    @Test func parsesClaudeStatusLineRateLimits() throws {
        let now = Date(timeIntervalSince1970: 1_770_000_000)
        let json = """
        {
          "session_id": "abc",
          "rate_limits": {
            "five_hour": { "used_percentage": 23.5, "resets_at": 1770010000 },
            "seven_day": { "used_percentage": 41.2, "resets_at": 1770500000 },
            "seven_day_sonnet": { "used_percentage": 12.0, "resets_at": 1770500000 },
            "seven_day_opus": { "used_percentage": 85.0, "resets_at": 1770500000 }
          }
        }
        """
        let entry = try #require(QuotaStatusLineParser().parseStatusLine(agent: "claude", data: Data(json.utf8), now: now))
        #expect(entry.agent == "claude")
        #expect(entry.source == "statusline")
        #expect(entry.windows.count == 4)

        let five = try #require(entry.windows.first { $0.id == "claude:five_hour" })
        #expect(five.scope == "five_hour")
        #expect(five.usedPercent == 23.5)
        #expect(five.remainingPercent == 76.5)
        #expect(five.resetsAt == Date(timeIntervalSince1970: 1_770_010_000))

        let seven = try #require(entry.windows.first { $0.id == "claude:seven_day" })
        #expect(seven.scope == "weekly")
        #expect(abs((seven.remainingPercent ?? 0) - 58.8) < 0.01)

        let sonnet = try #require(entry.windows.first { $0.id == "claude:seven_day_sonnet" })
        #expect(sonnet.scope == "weekly")
        #expect(sonnet.model == "Sonnet")
        #expect(sonnet.remainingPercent == 88.0)

        let opus = try #require(entry.windows.first { $0.id == "claude:seven_day_opus" })
        #expect(opus.model == "Opus")
        #expect(opus.remainingPercent == 15.0)
    }

    @Test func parsesClaudeAPIStatusLineWithoutSubscriptionWindows() throws {
        let now = Date(timeIntervalSince1970: 1_770_000_000)
        let json = """
        {
          "session_id": "abc",
          "subscription_type": null,
          "rate_limits_available": false,
          "rate_limits": null
        }
        """
        let entry = try #require(QuotaStatusLineParser().parseStatusLine(agent: "claude", data: Data(json.utf8), now: now))
        #expect(entry.agent == "claude")
        #expect(entry.source == "statusline")
        #expect(entry.billing == "api")
        #expect(entry.planTier == nil)
        #expect(entry.windows.isEmpty)
    }

    @Test func parsesClaudeAPIStatusLineWithGatewaySpendLimit() throws {
        let now = Date(timeIntervalSince1970: 1_770_000_000)
        let json = """
        {
          "subscription_type": null,
          "rate_limits_available": false,
          "rate_limits": {
            "spend_limit": { "used_percentage": 25, "resets_at": 1770010000 }
          }
        }
        """
        let entry = try #require(QuotaStatusLineParser().parseStatusLine(agent: "claude", data: Data(json.utf8), now: now))
        #expect(entry.billing == "api")
        let spend = try #require(entry.windows.first)
        #expect(spend.id == "claude:spend_limit")
        #expect(spend.usedPercent == 25)
        #expect(spend.remainingPercent == 75)
    }

    @Test func apiStatusLineSupersedesStaleClaudeSubscriptionCache() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let state = root.appendingPathComponent("state", isDirectory: true)
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let config = root.appendingPathComponent(".claude.json")
        let claudeJSON = """
        {
          "oauthAccount": { "organizationRateLimitTier": "default_claude_max_20x" },
          "cachedUsageUtilization": {
            "fetchedAtMs": 1795970933799,
            "utilization": {
              "limits": [
                { "kind": "session", "group": "session", "percent": 4, "resets_at": "2026-12-01T17:40:00Z" },
                { "kind": "weekly_all", "group": "weekly", "percent": 76, "resets_at": "2026-12-08T05:00:00Z" }
              ]
            }
          }
        }
        """
        try Data(claudeJSON.utf8).write(to: config)

        let now = try Date("2026-11-30T12:00:00Z", strategy: .iso8601)
        let spool = QuotaSpool(directory: state.appendingPathComponent("quota", isDirectory: true))
        try spool.write(AgentQuotaEntry(agent: "claude", source: "statusline", updatedAt: now, windows: [], statuslineInstalled: true, billing: "api"))

        let service = AgentQuotaService(stateDirectory: state, home: root, claudeConfigFile: config)
        let snapshot = await service.snapshot(now: now)
        let claude = try #require(snapshot.agents.first { $0.agent == "claude" })
        #expect(claude.billing == "api")
        #expect(claude.source == "statusline")
        #expect(claude.planTier == nil)
        #expect(claude.windows.isEmpty)
    }

    @Test func parsesAntigravityStatusLineQuotaMap() throws {
        let now = Date(timeIntervalSince1970: 1_770_000_000)
        let json = """
        {
          "plan_tier": "Pro",
          "quota": {
            "gemini-weekly": {
              "remaining_fraction": 0.9378,
              "reset_time": "2026-07-06T07:50:32Z",
              "reset_in_seconds": 560580
            },
            "claude-5h": {
              "remaining_fraction": 0.42,
              "reset_in_seconds": 7200
            },
            "ai-credits": {
              "remaining_amount": 1250.5
            }
          }
        }
        """
        let entry = try #require(QuotaStatusLineParser().parseStatusLine(agent: "antigravity", data: Data(json.utf8), now: now))
        #expect(entry.agent == "antigravity")
        #expect(entry.planTier == "Pro")
        #expect(entry.source == "statusline")
        #expect(entry.windows.count == 3)

        let weekly = try #require(entry.windows.first { $0.id == "antigravity:gemini-weekly" })
        #expect(weekly.scope == "weekly")
        #expect(abs((weekly.remainingPercent ?? 0) - 93.78) < 0.01)
        #expect(weekly.resetsAt != nil)

        let five = try #require(entry.windows.first { $0.id == "antigravity:claude-5h" })
        #expect(five.scope == "five_hour")
        #expect(abs((five.remainingPercent ?? 0) - 42.0) < 0.01)
        #expect(five.resetsAt == now.addingTimeInterval(7200))

        let credits = try #require(entry.windows.first { $0.id == "antigravity:ai-credits" })
        #expect(credits.scope == "credits")
        #expect(credits.remainingAmount == 1250.5)
    }

    @Test func parsesClaudeScreenWarningBanner() throws {
        let now = Date(timeIntervalSince1970: 1_770_000_000)
        let lines = [
            "Some conversation text",
            "You've used 90% of your 5-hour limit · resets 12:40am (Asia/Ho_Chi_Minh)",
            "❯ "
        ]
        let entry = try #require(QuotaStatusLineParser().parseClaudeScreenBanner(lines: lines, now: now))
        #expect(entry.agent == "claude")
        #expect(entry.source == "screen")
        let window = try #require(entry.windows.first)
        #expect(window.scope == "five_hour")
        #expect(window.usedPercent == 90)
        #expect(window.remainingPercent == 10)
        #expect(window.resetsAt != nil)
    }

    @Test func readsAndDeduplicatesCodexSessionRateLimits() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dayDir = root.appendingPathComponent(".codex/sessions/2026/11/29", isDirectory: true)
        try FileManager.default.createDirectory(at: dayDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let olderFile = dayDir.appendingPathComponent("rollout-older.jsonl")
        let newerFile = dayDir.appendingPathComponent("rollout-newer.jsonl")
        let olderLine = """
        {"timestamp":"2026-11-29T10:00:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":40.0,"window_minutes":300,"resets_at":1795960000},"secondary":{"used_percent":20.0,"window_minutes":10080,"resets_at":1796500000},"credits":{"has_credits":true,"unlimited":false,"balance":"500.0"},"plan_type":"pro"}}}
        """ + "\n"
        let newerLine = """
        {"timestamp":"2026-11-29T12:00:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":71.0,"window_minutes":300,"resets_at":1795960000},"secondary":{"used_percent":35.0,"window_minutes":10080,"resets_at":1796500000},"credits":{"has_credits":true,"unlimited":false,"balance":"420.5"},"plan_type":"pro"}}}
        {"timestamp":"2026-11-29T12:01:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex_bengalfox","limit_name":"GPT-5.3-Codex-Spark","primary":{"used_percent":10.0,"window_minutes":10080,"resets_at":1796500000},"plan_type":"pro"}}}
        not-valid-json
        """ + "\n"
        try Data(olderLine.utf8).write(to: olderFile)
        try Data(newerLine.utf8).write(to: newerFile)

        let entry = CodexQuotaReader(home: root).read()
        #expect(entry.agent == "codex")
        #expect(entry.source == "transcript")
        #expect(entry.planTier == "Pro")
        let five = try #require(entry.windows.first { $0.id == "codex:codex:primary" })
        #expect(five.scope == "five_hour")
        #expect(five.remainingPercent == 29.0)
        let weekly = try #require(entry.windows.first { $0.id == "codex:codex:secondary" })
        #expect(weekly.scope == "weekly")
        #expect(weekly.remainingPercent == 65.0)
        let spark = try #require(entry.windows.first { $0.id == "codex:codex_bengalfox:primary" })
        #expect(spark.scope == "weekly")
        #expect(spark.model == "GPT-5.3-Codex-Spark")
        #expect(spark.remainingPercent == 90.0)
        let credits = try #require(entry.windows.first { $0.scope == "credits" })
        #expect(credits.remainingAmount == 420.5)
    }

    @Test func quotaSpoolEnforcesPermissionsAndRejectsSymlinks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let spool = QuotaSpool(directory: root.appendingPathComponent("quota", isDirectory: true))
        let entry = AgentQuotaEntry(
            agent: "claude",
            planTier: "Max",
            source: "statusline",
            updatedAt: Date(timeIntervalSince1970: 1_770_000_000),
            windows: [AgentQuotaWindow(id: "claude:five_hour", label: "5-hour window", scope: "five_hour", remainingPercent: 80, usedPercent: 20)]
        )
        try spool.write(entry)
        let readBack = try #require(spool.read(agent: "claude"))
        #expect(readBack.planTier == "Max")
        #expect(readBack.windows.first?.remainingPercent == 80)

        let filePath = spool.directory.appendingPathComponent("claude.json").path
        let perms = try FileManager.default.attributesOfItem(atPath: filePath)[.posixPermissions] as? Int
        #expect(perms == 0o600)

        // Unsupported agent is rejected.
        #expect(throws: BridgeError.self) {
            try spool.write(AgentQuotaEntry(agent: "../etc", source: "statusline", windows: []))
        }

        // Symlink in spool directory is ignored by O_NOFOLLOW.
        let outside = root.appendingPathComponent("outside.json")
        try Data("{\"agent\":\"antigravity\",\"source\":\"statusline\",\"windows\":[]}".utf8).write(to: outside)
        let symlink = spool.directory.appendingPathComponent("antigravity.json")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: outside)
        #expect(spool.read(agent: "antigravity") == nil)
    }

    @Test func statusLineInstallerChainsAndReversiblyRestoresCustomCommands() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let claudeDir = home.appendingPathComponent(".claude", isDirectory: true)
        let agyDir = home.appendingPathComponent(".gemini/antigravity-cli", isDirectory: true)
        try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: agyDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }

        // Claude already has a custom statusLine command.
        let claudeSettings = claudeDir.appendingPathComponent("settings.json")
        let originalClaude = """
        {
          "theme": "dark",
          "statusLine": {
            "type": "command",
            "command": "echo 'my-custom-bar'"
          }
        }
        """
        try Data(originalClaude.utf8).write(to: claudeSettings)

        // Antigravity ships with an empty placeholder statusLine (`type: ""`, `command: ""`, `enabled: true`).
        let agySettings = agyDir.appendingPathComponent("settings.json")
        try Data("{\"theme\": \"light\", \"statusLine\": {\"type\": \"\", \"command\": \"\", \"enabled\": true}}".utf8).write(to: agySettings)

        let installer = QuotaStatusLineInstaller()
        let claudeOutcome = try installer.install(agent: "claude", home: home, executable: "/usr/local/bin/term-remote", statePath: "/tmp/state")
        let agyOutcome = try installer.install(agent: "antigravity", home: home, executable: "/usr/local/bin/term-remote", statePath: "/tmp/state")
        #expect(claudeOutcome == .installed)
        #expect(agyOutcome == .installed)
        #expect(installer.isInstalled(agent: "claude", home: home))
        #expect(installer.isInstalled(agent: "antigravity", home: home))

        // Verify Claude chained original command and preserved theme.
        let claudeObj = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: claudeSettings)) as? [String: Any])
        #expect(claudeObj["theme"] as? String == "dark")
        let claudeStatus = try #require(claudeObj["statusLine"] as? [String: Any])
        let taggedClaudeCmd = try #require(claudeStatus["command"] as? String)
        #expect(taggedClaudeCmd.contains(AgentQuotaService.statusLineMarker))
        #expect(QuotaStatusLineInstaller.decodeChainedCommand(from: taggedClaudeCmd) == "echo 'my-custom-bar'")

        // Verify Antigravity repaired empty `type` to `"command"`, kept `enabled: true`, and set `stack_with_default: true`.
        let agyObj = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: agySettings)) as? [String: Any])
        let agyStatus = try #require(agyObj["statusLine"] as? [String: Any])
        #expect(agyStatus["type"] as? String == "command")
        #expect(agyStatus["enabled"] as? Bool == true)
        #expect(agyStatus["stack_with_default"] as? Bool == true)

        // Idempotent second install returns .unchanged.
        #expect(try installer.install(agent: "claude", home: home, executable: "/usr/local/bin/term-remote", statePath: "/tmp/state") == .unchanged)

        // Remove restores original custom command for Claude and removes statusLine completely for Antigravity.
        #expect(try installer.remove(agent: "claude", home: home) == .removed)
        #expect(try installer.remove(agent: "antigravity", home: home) == .removed)
        #expect(!installer.isInstalled(agent: "claude", home: home))
        #expect(!installer.isInstalled(agent: "antigravity", home: home))

        let restoredClaude = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: claudeSettings)) as? [String: Any])
        #expect((restoredClaude["statusLine"] as? [String: Any])?["command"] as? String == "echo 'my-custom-bar'")
        let restoredAgy = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: agySettings)) as? [String: Any])
        #expect(restoredAgy["statusLine"] == nil)
    }

    @Test func bridgeAndOwnerRoutesExposeQuotaAndEnforceAuthorization() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let state = BridgeState(directory: root)
        try state.initialize()
        let authority = try state.authority(name: "Quota Host")
        let transcript = root.appendingPathComponent("demo.jsonl")
        try Data().write(to: transcript)
        let demo = DemoCmux(transcript: transcript.path, project: root.path)
        let service = SessionService(cmux: demo, home: root, transcriptRoots: [root])
        let quota = AgentQuotaService(stateDirectory: root, home: root, executablePath: "/usr/local/bin/term-remote")
        await quota.observeClaudeScreen(lines: ["You've used 75% of your 5-hour limit · resets 11:30pm"])

        // Owner control route returns snapshot.
        let owner = OwnerControlRouter(authority: authority, service: service, quota: quota)
        let ownerResponse = await owner.respond(.object(["id": .string("q1"), "method": .string("bridge.quota"), "params": .object([:])]))
        #expect(ownerResponse["ok"].bool == true)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let ownerSnapshot = try decoder.decode(AgentQuotaSnapshot.self, from: JSONEncoder().encode(ownerResponse["result"]))
        #expect(ownerSnapshot.agents.first { $0.agent == "claude" }?.windows.first?.remainingPercent == 25.0)

        // End-to-end TLS + signed RemoteClient.quota() + revocation.
        let listening = AsyncThrowingStream<Int, any Error>.makeStream()
        let router = BridgeRouter(service: service, authority: authority, quota: quota)
        let server = Task {
            do {
                try await HTTPServer().run(host: "127.0.0.1", port: 0, certificate: state.certificate, key: state.key, router: router,
                                           onListening: { listening.continuation.yield($0); listening.continuation.finish() })
            } catch {
                listening.continuation.finish(throwing: error)
                throw error
            }
        }
        defer { server.cancel() }
        var iterator = listening.stream.makeAsyncIterator()
        let port = try #require(await iterator.next())

        let bootstrap = try await authority.open(endpoint: BridgeEndpoint(host: "127.0.0.1", port: port), workspaces: ["11111111-1111-4111-8111-111111111111"])
        let phone = try EnrollmentClient(bootstrap: bootstrap, privateKey: IdentityCryptography().generatePrivateKey(), name: "Phone", kind: "iphone")
        defer { phone.close() }
        #expect(try await phone.submit().state == "pending")
        let scope = ClientScope(workspaces: ["11111111-1111-4111-8111-111111111111"], capabilities: [.workspaceRead])
        try await authority.approve(requestID: phone.request.value.requestID, scope: scope)
        let connection = try phone.connection(from: await phone.status())
        let client = try RemoteClient(connection: connection)
        defer { client.close() }

        let snapshot = try await client.quota()
        #expect(snapshot.agents.count == 3)
        #expect(snapshot.agents.first { $0.agent == "claude" }?.windows.first?.remainingPercent == 25.0)

        // Revoking the device immediately rejects quota reads.
        try await authority.revoke(clientID: connection.grant.value.clientID)
        do {
            _ = try await client.quota()
            Issue.record("Expected revoked client to be rejected")
        } catch {
            #expect((error as? BridgeError)?.status == 401 || (error as? BridgeError)?.code == "unauthorized")
        }
    }

    @Test func claudeCacheReadsPlanTierFableAndResetsExpiredWindows() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let config = root.appendingPathComponent(".claude.json")
        let claudeJSON = """
        {
          "oauthAccount": {
            "organizationType": "claude_max",
            "organizationRateLimitTier": "default_claude_max_5x"
          },
          "cachedUsageUtilization": {
            "fetchedAtMs": 1795970933799,
            "utilization": {
              "limits": [
                { "kind": "session", "group": "session", "percent": 100, "resets_at": "2026-11-29T17:40:00Z", "scope": null },
                { "kind": "weekly_all", "group": "weekly", "percent": 48, "resets_at": "2026-11-30T05:00:00Z", "scope": null },
                { "kind": "weekly_scoped", "group": "weekly", "percent": 26, "resets_at": "2026-11-30T05:00:00Z", "scope": { "model": { "display_name": "Fable" } } }
              ]
            }
          }
        }
        """
        try Data(claudeJSON.utf8).write(to: config)

        let service = AgentQuotaService(stateDirectory: root, home: root, claudeConfigFile: config)
        // Evaluate after 5h reset (17:40Z) but before 7d reset (05:00Z next day).
        let after5hReset = try Date("2026-11-29T23:00:00Z", strategy: .iso8601)
        let snapshot = await service.snapshot(now: after5hReset)
        let claude = try #require(snapshot.agents.first { $0.agent == "claude" })
        #expect(claude.planTier == "Max 5x")
        #expect(claude.windows.map(\.id) == ["claude:five_hour", "claude:seven_day", "claude:seven_day_fable"])
        #expect(claude.windows[0].remainingPercent == 100)
        #expect(claude.windows[0].resetsAt == nil)
        #expect(claude.windows[1].remainingPercent == 52)
        #expect(claude.windows[2].model == "Fable")
        #expect(claude.windows[2].remainingPercent == 74)
    }

    @Test func antigravityGroupsByPoolAndStripsEpochZeroReset() throws {
        let now = Date(timeIntervalSince1970: 1_795_980_000)
        let json = """
        {
          "plan_tier": "Google AI Ultra",
          "quota": {
            "3p-5h": { "remaining_fraction": 1.0, "reset_time": "1970-01-01T00:00:00Z" },
            "3p-weekly": { "remaining_fraction": 0.13, "reset_time": "2026-12-03T12:45:29Z" },
            "gemini-5h": { "remaining_fraction": 0.18, "reset_time": "2026-11-30T04:00:00Z" },
            "gemini-weekly": { "remaining_fraction": 0.15, "reset_time": "2026-12-03T07:05:54Z" }
          }
        }
        """
        let entry = try #require(QuotaStatusLineParser().parseStatusLine(agent: "antigravity", data: Data(json.utf8), now: now))
        // Gemini 5h & 7d together first, then 3P 5h & 7d together.
        #expect(entry.windows.map(\.id) == [
            "antigravity:gemini-5h",
            "antigravity:gemini-weekly",
            "antigravity:3p-5h",
            "antigravity:3p-weekly"
        ])
        #expect(entry.windows[2].model == "Third-Party")
        #expect(entry.windows[2].resetsAt == nil)
    }

    @Test func codexAppServerReaderParsesLiveRateLimitsAndOverridesStaleTranscript() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let rpcResponse = """
        {
          "id": 2,
          "result": {
            "rateLimitsByLimitId": {
              "codex": {
                "limitId": "codex",
                "limitName": null,
                "primary": { "usedPercent": 11, "windowDurationMins": 10080, "resetsAt": 1796577666 },
                "secondary": null,
                "credits": { "hasCredits": true, "unlimited": false, "balance": "57989.8840050000" },
                "planType": "pro"
              },
              "codex_spark": {
                "limitId": "codex_spark",
                "limitName": "GPT-5.3-Codex-Spark",
                "primary": { "usedPercent": 20, "windowDurationMins": 300, "resetsAt": 1796000000 },
                "secondary": { "usedPercent": 5, "windowDurationMins": 10080, "resetsAt": 1796577666 },
                "planType": "pro"
              }
            }
          }
        }
        """
        let liveReader = CodexAppServerQuotaReader(query: { Data(rpcResponse.utf8) })
        let service = AgentQuotaService(stateDirectory: root, home: root, codexAppServer: liveReader)
        let snapshot = await service.snapshot()
        let codex = try #require(snapshot.agents.first { $0.agent == "codex" })
        #expect(codex.source == "app_server")
        #expect(codex.planTier == "Pro")
        #expect(codex.windows.map(\.id) == [
            "codex:codex:primary",
            "codex:codex_spark:primary",
            "codex:codex_spark:secondary",
            "codex:credits"
        ])
        #expect(codex.windows[0].remainingPercent == 89)
        #expect(codex.windows[1].remainingPercent == 80)
        #expect(codex.windows[2].remainingPercent == 95)
        #expect(codex.windows[3].remainingAmount == 57989.884005)
    }
}
