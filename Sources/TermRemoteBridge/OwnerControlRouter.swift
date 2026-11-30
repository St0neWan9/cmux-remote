import Foundation
import TermRemoteCore

/// Local owner commands require access to the owner-only Unix socket, never a network grant.
struct OwnerControlRouter: Sendable {
    let authority: ConnectionAuthority
    let service: SessionService
    var mac: (any LocalMacControlling)? = nil
    var sharing: ManagedSharingService? = nil
    /// The owner's shared project folders, off unless the resident Bridge keeps them.
    var allowedDirectories: AllowedDirectoryRepository? = nil
    /// Provider-neutral spaces join the owner's sharing selection; devices still
    /// need an explicit grant for each derived UUID.
    var providers: ProviderDirectory? = nil
    var quota: AgentQuotaService? = nil
    func respond(_ request: JSONValue) async -> JSONValue {
        let id = request["id"]
        do {
            let params = request["params"]
            let value: JSONValue
            switch request["method"].string {
            case "bridge.status", "bridge.start", "bridge.stop":
                guard let sharing else { throw BridgeError("sharing_unsupported", "Upgrade the resident Bridge to manage sharing.") }
                switch request["method"].string {
                case "bridge.start": value = try await sharing.start(port: params["port"].int)
                case "bridge.stop": value = await sharing.stop()
                default: value = await sharing.status()
                }
            case "relay.configure":
                guard let sharing else { throw BridgeError("sharing_unsupported", "Upgrade the Bridge to configure relay access.") }
                value = try await sharing.configureRelay(origin: params["origin"].string, keyFile: params["key_file"].string)
            case "directories.allowed":
                guard let store = allowedDirectories else { throw BridgeError("sharing_unsupported", "Upgrade the resident Bridge to choose allowed folders.") }
                value = .object(["directories": .array(store.load().map { .string(display($0)) })])
            case "directories.set_allowed":
                guard let store = allowedDirectories else { throw BridgeError("sharing_unsupported", "Upgrade the resident Bridge to choose allowed folders.") }
                guard let chosen = params["directories"].array else { throw BridgeError("invalid_input", "Choose the folders to allow.", status: 422) }
                try store.save(chosen.compactMap(\.string))
                value = .object(["directories": .array(store.load().map { .string(display($0)) })])
            case "bridge.workspaces":
                // Pairing and approval list every shareable space: cmux workspaces
                // plus provider spaces. Provider rows carry their source name so
                // the companion can label them, and the mirror table, which is
                // cmux-only, never offers them as a mirror target.
                value = .object(["workspaces": .array(try await availableWorkspaces())])
            case "bridge.quota":
                let force = params["force"].bool == true
                let snapshot = await quota?.snapshot(forceRefresh: force) ?? AgentQuotaSnapshot(agents: [])
                value = try isoJSON(snapshot)
            case "bridge.quota_install":
                guard let quota else { throw BridgeError("quota_unavailable", "Upgrade the Bridge to manage quota hooks.") }
                let agents = params["agent"].string.map { [$0] }
                value = try isoJSON(try await quota.installStatusLine(agents: agents))
            case "bridge.quota_remove":
                guard let quota else { throw BridgeError("quota_unavailable", "Upgrade the Bridge to manage quota hooks.") }
                let agents = params["agent"].string.map { [$0] }
                value = try isoJSON(try await quota.removeStatusLine(agents: agents))
            case "providers.list":
                guard let providers else { throw BridgeError("providers_unsupported", "Upgrade the Bridge to list terminal providers.") }
                value = try json(await providers.descriptors())
            case "providers.spaces":
                guard let providers else { throw BridgeError("providers_unsupported", "Upgrade the Bridge to list terminal spaces.") }
                let list = try await providers.spaces(providerID: params["provider"].string)
                var mapped: [JSONValue] = []
                for space in list.spaces {
                    var object: [String: JSONValue] = ["id": .string(space.id), "provider_id": .string(space.providerID),
                                                       "title": .string(space.title)]
                    if let kind = space.kind { object["kind"] = .string(kind) }
                    mapped.append(.object(object))
                }
                value = .object(["spaces": .array(mapped),
                                 "provider_errors": .array(list.providerErrors.map { .string($0) })])
            case "providers.terminals":
                guard let providers, let space = params["space"].string else { throw BridgeError("invalid_input", "Choose a space.") }
                value = try json(await providers.terminals(spaceID: space))
            case "providers.screen":
                guard let providers, let terminal = params["terminal"].string else { throw BridgeError("invalid_input", "Choose a terminal.") }
                value = try json(await providers.snapshot(terminalID: terminal))
            case "providers.input":
                guard let providers, let terminal = params["terminal"].string else { throw BridgeError("invalid_input", "Choose a terminal.") }
                let text = params["text"].string ?? ""
                let submit = params["submit"].bool ?? false
                let operation = params["operation_id"].string.flatMap(UUID.init(uuidString:)) ?? UUID()
                let receipt = try await providers.send(terminalID: terminal,
                                                       request: TerminalInputRequest(text: text, submit: submit, operationID: operation),
                                                       clientID: "owner", authorize: {})
                value = try json(receipt)
            case "enrollment.open":
                guard let host = params["host"].string, let port = params["port"].int else { throw BridgeError("invalid_input", "Choose the host endpoint.") }
                let available = try await availableWorkspaces()
                let existingIDs = Set(available.compactMap { $0["id"].string?.lowercased() })
                let chosen = params["workspaces"].array?.compactMap(\.string).map { $0.lowercased() } ?? Array(existingIDs)
                guard Set(chosen).isSubset(of: existingIDs) else { throw BridgeError("invalid_scope", "Choose current spaces.") }
                value = try json(await authority.open(endpoint: BridgeEndpoint(host: host, port: port), workspaces: chosen, seconds: params["seconds"].int ?? 300))
            case "enrollment.close": await authority.closeEnrollment(); value = .object(["closed": .bool(true)])
            case "enrollment.pending": value = try json(await authority.pendingRequests())
            case "enrollment.approve":
                guard let requestID = params["request_id"].string, let scopeJSON = params["scope"].object else { throw BridgeError("invalid_input", "Approve an exact request and explicit scope.") }
                let scope = try JSONDecoder().decode(ClientScope.self, from: JSONEncoder().encode(JSONValue.object(scopeJSON)))
                let available = try await availableWorkspaces()
                let IDs = Set(available.compactMap { $0["id"].string?.lowercased() })
                guard Set(scope.workspaces).isSubset(of: IDs) else { throw BridgeError("invalid_scope", "The selected workspace no longer exists.") }
                try await authority.approve(requestID: requestID, scope: scope); value = .object(["approved": .bool(true)])
            case "enrollment.deny":
                guard let requestID = params["request_id"].string else { throw BridgeError("invalid_input", "Choose an exact request.") }
                try await authority.deny(requestID: requestID); value = .object(["denied": .bool(true)])
            case "clients.list": value = try json(await authority.enrolledClients())
            case "clients.revoke":
                guard let clientID = params["client_id"].string else { throw BridgeError("invalid_input", "Choose an exact client.") }
                try await authority.revoke(clientID: clientID); value = .object(["revoked": .bool(true)])
            default:
                guard let method = request["method"].string, method.hasPrefix("mac.") || method.hasPrefix("mirror."), let mac else {
                    throw BridgeError("not_found", "Unknown owner operation.", status: 404)
                }
                value = try await mac.request(method, params: params)
            }
            return .object(["id": id, "ok": .bool(true), "result": value])
        } catch {
            var failure = (error as? BridgeError) ?? BridgeError("invalid_request", "The owner request could not be processed.")
            if request["method"].string == "mirror.replay", failure.code == "mirror_remote_unavailable" {
                // Existing viewers recognize this read-only reconnect code.
                // Preserve them across a Bridge upgrade; never alias writes.
                failure = BridgeError("socket_unavailable", failure.message, status: 503)
            }
            return .object(["id": id, "ok": .bool(false), "error": .object(["code": .string(failure.code), "message": .string(failure.message)])])
        }
    }
    private func json<T: Encodable>(_ value: T) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value)) }
    private func isoJSON<T: Encodable>(_ value: T) throws -> JSONValue {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = [.sortedKeys]
        return try JSONDecoder().decode(JSONValue.self, from: encoder.encode(value))
    }
    /// cmux workspaces plus every provider's spaces, which the owner may share
    /// with the same explicit UUID grant.
    private func availableWorkspaces() async throws -> [JSONValue] {
        // A daemon workspace whose terminals all exited stays in its inventory for old conversations
        // but cannot be shared with a new device. Attachment distinguishes an orphaned workspace only
        // while some client is viewing one; a fully detached daemon would otherwise lose every
        // workspace, so liveness alone decides then. Desktop cmux rows carry neither field and stay.
        let listed = try await service.workspaces()["workspaces"].array ?? []
        let attachmentKnown = listed.contains { $0["attached"].bool == true }
        var rows = listed
            .filter { $0["live"].bool != false && (!attachmentKnown || $0["attached"].bool != false) }
            .map { row -> JSONValue in
                guard var fields = row.object else { return row }
                if fields["source"] == nil { fields["source"] = .string("cmux") }
                return .object(fields)
            }
        if let providers, let list = try? await providers.spaces(providerID: nil) {
            let names = Dictionary(uniqueKeysWithValues: await providers.descriptors().map { ($0.id, $0.name) })
            rows += list.spaces.map { space in
                .object(["id": .string(space.id), "title": .string(space.title),
                         "provider_id": .string(space.providerID),
                         "source": .string(names[space.providerID] ?? "Terminal")])
            }
        }
        var seen = Set<String>()
        return Array(rows.filter { row in
            guard let id = row["id"].string?.lowercased() else { return false }
            return seen.insert(id).inserted
        }.prefix(100))
    }
    /// The home directory shows as `~` wherever a folder is named.
    private func display(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return url.path.hasPrefix(home + "/") ? "~" + url.path.dropFirst(home.count) : url.path
    }
}
