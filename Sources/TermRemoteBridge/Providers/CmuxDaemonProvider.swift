import Foundation
import CryptoKit
import TermRemoteCore

/// Exposes local `cmux-tui` daemon workspaces and terminals through the provider-neutral `/v3` API.
public actor CmuxDaemonProvider: TerminalProvider {
    private let identity: ProviderDescriptor
    private let router: CmuxBackendRouter
    private let mutations: MutationLedger

    public init(descriptor: ProviderDescriptor, router: CmuxBackendRouter, mutations: MutationLedger) {
        self.identity = descriptor
        self.router = router
        self.mutations = mutations
    }

    public var descriptor: ProviderDescriptor { identity }

    public func spaces() async throws -> [SpaceDescriptor] {
        let daemons = try await router.discoveredDaemons()
        var spaces: [SpaceDescriptor] = []
        var seen = Set<String>()
        for daemon in daemons {
            guard let items = try? await daemon.mirrorSpaces(providerID: identity.id) else { continue }
            for item in items where seen.insert(item.id).inserted {
                spaces.append(item)
            }
        }
        return spaces
    }

    public func terminals(spaceID: String) async throws -> [TerminalDescriptor] {
        let daemons = try await router.discoveredDaemons()
        for daemon in daemons {
            if let items = try? await daemon.mirrorTerminals(spaceID: spaceID, providerID: identity.id), !items.isEmpty {
                return items
            }
        }
        return []
    }

    public func layout(spaceID: String) async throws -> LayoutSnapshot {
        let items = try await terminals(spaceID: spaceID)
        var nodes: [LayoutNode] = []
        var panes = Set<String>()
        for item in items {
            let parent = item.layoutID
            if let parent, panes.insert(parent).inserted {
                nodes.append(LayoutNode(id: parent, kind: "pane"))
            }
            nodes.append(LayoutNode(id: "terminal:" + item.id, kind: "terminal", terminalID: item.id, parentID: parent, title: item.title))
        }
        let signature = nodes.map { [$0.id, $0.kind, $0.terminalID ?? "", $0.parentID ?? "", $0.title ?? ""].joined(separator: "\u{0}") }
            .joined(separator: "\u{1}")
        let digest = SHA256.hash(data: Data(signature.utf8)).map { String(format: "%02x", $0) }.joined()
        return LayoutSnapshot(providerID: identity.id, spaceID: spaceID.lowercased(), revision: digest, nodes: nodes)
    }

    public func terminal(_ id: String) async throws -> TerminalDescriptor {
        let daemons = try await router.discoveredDaemons()
        for daemon in daemons {
            if let match = try? await daemon.mirrorTerminal(id, providerID: identity.id) {
                return match
            }
        }
        throw BridgeError("terminal_not_found", "Unknown daemon terminal.", status: 404)
    }

    public func snapshot(terminalID: String) async throws -> TerminalSnapshot {
        let daemons = try await router.discoveredDaemons()
        for daemon in daemons {
            if let snap = try await daemon.mirrorSnapshot(terminalID: terminalID, providerID: identity.id) {
                return snap
            }
        }
        throw BridgeError("terminal_not_found", "Unknown daemon terminal.", status: 404)
    }

    public func send(_ input: TerminalInputRequest, clientID: String, terminalID: String,
                     authorize: @Sendable () async throws -> Void) async throws -> MutationReceipt {
        let daemons = try await router.discoveredDaemons()
        for daemon in daemons {
            if let receipt = try await daemon.mirrorSend(input, clientID: clientID, terminalID: terminalID,
                                                         providerID: identity.id, mutations: mutations, authorize: authorize) {
                return receipt
            }
        }
        throw BridgeError("terminal_not_found", "Unknown daemon terminal.", status: 404)
    }
}
