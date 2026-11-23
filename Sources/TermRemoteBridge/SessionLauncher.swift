import Foundation
import CryptoKit
import TermRemoteCore

/// Opens a new terminal running a fixed agent command inside one approved desktop workspace.
/// Folders come only from the workspace itself; a client picks a root by its opaque ID, never by host path.
public actor SessionLauncher {
    private enum WorkspaceTarget {
        case cmux(JSONValue)
        case rex(SpaceDescriptor)
    }

    private let cmux: any CmuxControlling
    private let rex: RexProvider?
    private let files: ProjectFilePolicy
    private let home: URL
    private let mutations: MutationLedger
    private let sessions: @Sendable () async throws -> [SessionDescriptor]
    /// The owner's shared folders, read per request so a change needs no Bridge restart.
    private let sharedRoots: @Sendable () -> [URL]
    static let rootLimit = 32
    static let listingLimit = 500

    public init(cmux: any CmuxControlling, home: URL, mutations: MutationLedger, sessions: @escaping @Sendable () async throws -> [SessionDescriptor],
                sharedRoots: @escaping @Sendable () -> [URL] = { [] }, rex: RexProvider? = nil) {
        self.cmux = cmux; self.rex = rex; self.home = home.resolvingSymlinksInPath().standardizedFileURL
        files = ProjectFilePolicy(home: home); self.mutations = mutations; self.sessions = sessions; self.sharedRoots = sharedRoots
    }

    public func directories(workspaceID: String, access: SessionAccess) async throws -> [LaunchDirectory] {
        try await access.require(.conversationStart, workspace: workspaceID)
        let found = try await roots(workspaceID: workspaceID)
        try await access.require(.conversationStart, workspace: workspaceID)
        return found.map { LaunchDirectory(id: $0.id, path: display($0.url)) }
    }

    public func listing(workspaceID: String, rootID: String, path: String, access: SessionAccess) async throws -> LaunchDirectoryListing {
        try await access.require(.conversationStart, workspace: workspaceID)
        guard let root = try await roots(workspaceID: workspaceID).first(where: { $0.id == rootID }) else {
            throw BridgeError("stale_binding", "This folder is no longer part of the workspace.", status: 409)
        }
        let base = normalized(path)
        let folder = try files.directory(root: root.url.path, relativePath: base)
        let entries = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        var names: [String] = []
        // A link counts only when it is a folder that stays inside the root.
        for entry in entries where !entry.lastPathComponent.hasPrefix(".") {
            guard (try? files.directory(root: root.url.path, relativePath: (base.isEmpty ? "" : base + "/") + entry.lastPathComponent)) != nil else { continue }
            names.append(entry.lastPathComponent)
            if names.count > Self.listingLimit { break }
        }
        names.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        try await access.require(.conversationStart, workspace: workspaceID)
        let truncated = names.count > Self.listingLimit
        return LaunchDirectoryListing(rootID: rootID, path: base, directories: Array(names.prefix(Self.listingLimit)), truncated: truncated)
    }

    /// Records the intent before cmux is asked; a lost reply is reported as unknown and never retried.
    public func start(workspaceID: String, request: StartSessionRequest, access: SessionAccess) async throws -> StartSessionReceipt {
        let workspace = workspaceID.lowercased()
        let commandLine = AgentCommandLine()
        let prompt = try commandLine.validatedPrompt(request.prompt)
        guard prompt != nil || !request.agent.requiresPrompt else { throw BridgeError("prompt_required", "Codex needs a first message to start its conversation.") }
        // Only a digest of the message enters the durable record, as with sends.
        var payloadFields: [String: JSONValue] = ["root": .string(request.rootID), "path": .string(normalized(request.path)), "agent": .string(request.agent.rawValue)]
        if let prompt { payloadFields["prompt"] = .string(IdentityCryptography().digest(Data(prompt.utf8))) }
        let payload: JSONValue = .object(payloadFields)
        let signature = try MutationLedger.fingerprint(action: "session.start", resource: workspace, payload: payload)
        if let prior = try await mutations.prior(clientID: access.clientID, operationID: request.operationID, fingerprint: signature) {
            return try await replay(prior, access: access)
        }
        try await access.require(.conversationStart, workspace: workspace)
        _ = try await folder(workspaceID: workspace, rootID: request.rootID, path: request.path)
        try await access.require(.conversationStart, workspace: workspace)
        // Recheck after actor suspension so simultaneous duplicates cannot both open a terminal.
        if let prior = try await mutations.begin(clientID: access.clientID, operationID: request.operationID, fingerprint: signature,
                                                 workspaceID: workspace, capability: .conversationStart) {
            return try await replay(prior, access: access)
        }
        // The folder and the grant are read again after the durable write, right before cmux/Rex acts.
        let target = try await folder(workspaceID: workspace, rootID: request.rootID, path: request.path)
        let workspaceTarget = try await resolveWorkspace(workspace)
        try await access.require(.conversationStart, workspace: workspace)
        do {
            let surface: String
            switch workspaceTarget {
            case .cmux(let row):
                var params: [String: JSONValue] = [
                    "workspace_id": .string(workspace), "type": .string("terminal"), "working_directory": .string(target.path),
                    "initial_input": .string(commandLine.line(request.agent, prompt: prompt) + "\r"), "focus": .bool(false)]
                if row["backend"].string == "cmux-tui" {
                    // A daemon runs the fixed command itself and deduplicates by key, so a retried write cannot open two terminals.
                    params["launch_agent"] = .string(request.agent.rawValue)
                    if let prompt { params["launch_prompt"] = .string(prompt) }
                    params["operation_key"] = .string(IdentityCryptography().digest(Data((access.clientID + ":" + request.operationID.uuidString).utf8)))
                }
                let result = try await cmux.request("surface.create", params: params)
                guard let id = result["surface_id"].string, UUID(uuidString: id) != nil else {
                    throw BridgeError("outcome_unknown", "cmux did not confirm the new terminal; check the workspace before trying again.", status: 409)
                }
                surface = id
            case .rex(let space):
                guard let rex else {
                    throw BridgeError("not_found", "The workspace no longer exists.", status: 404)
                }
                let argv = commandLine.arguments(request.agent, prompt: prompt)
                let created = try await rex.start(spaceID: space.id, command: argv, cwd: target.path)
                guard UUID(uuidString: created.id) != nil else {
                    throw BridgeError("outcome_unknown", "Rex did not confirm the new terminal; check the workspace before trying again.", status: 409)
                }
                surface = created.id
            }
            let receipt = try await mutations.complete(clientID: access.clientID, operationID: request.operationID)
            return StartSessionReceipt(operationID: receipt.operationID, accepted: receipt.accepted, surfaceID: surface.lowercased())
        } catch {
            throw BridgeError("outcome_unknown", "The new terminal may or may not exist; check the workspace before trying again.", status: 409)
        }
    }

    private func replay(_ prior: MutationLedger.Entry, access: SessionAccess) async throws -> StartSessionReceipt {
        try await access.require(prior.capability, workspace: prior.workspaceID)
        guard let receipt = prior.receipt else { throw BridgeError("outcome_unknown", "Check the workspace before starting another session.", status: 409) }
        return StartSessionReceipt(operationID: receipt.operationID, accepted: receipt.accepted, surfaceID: nil)
    }

    private func folder(workspaceID: String, rootID: String, path: String) async throws -> URL {
        guard let root = try await roots(workspaceID: workspaceID).first(where: { $0.id == rootID }) else {
            throw BridgeError("stale_binding", "This folder is no longer part of the workspace.", status: 409)
        }
        return try files.directory(root: root.url.path, relativePath: normalized(path))
    }

    /// The owner's shared folders first, then the workspace's own directory, then the folders of its
    /// conversations, most recent first, then its other terminals' folders (a daemon workspace has no
    /// directory of its own). Shared folders are offered up front because the owner chose them explicitly;
    /// they are not exempt from the policy below, so a folder the owner cannot normally open stays out.
    func roots(workspaceID: String) async throws -> [(id: String, url: URL)] {
        let workspace = workspaceID.lowercased()
        let target = try await resolveWorkspace(workspace)
        let conversations = try await sessions().filter { $0.workspaceID?.lowercased() == workspace }
            .sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
        let candidates: [String?]
        switch target {
        case .cmux(let row):
            let terminals = (row["directories"].array ?? []).map(\.string)
            candidates = sharedRoots().map(\.path) + [row["current_directory"].string] + conversations.map(\.cwd) + terminals
        case .rex(let space):
            let terminals = (try? await rex?.terminals(spaceID: space.id)) ?? []
            candidates = sharedRoots().map(\.path) + conversations.map(\.cwd) + terminals.map(\.workingDirectory)
        }
        var found: [(id: String, url: URL)] = []
        for candidate in candidates {
            guard let candidate, !candidate.isEmpty, let url = try? files.projectRoot(candidate),
                  !found.contains(where: { $0.url.path == url.path }) else { continue }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            found.append((SHA256.hash(data: Data(url.path.utf8)).map { String(format: "%02x", $0) }.joined(), url))
            if found.count == Self.rootLimit { break }
        }
        return found
    }

    private func resolveWorkspace(_ workspace: String) async throws -> WorkspaceTarget {
        guard UUID(uuidString: workspace) != nil else { throw BridgeError("invalid_input", "Use an explicit workspace UUID.") }
        let cmuxRows: [JSONValue]
        if rex != nil {
            cmuxRows = (try? await cmux.request("workspace.list", params: [:])["workspaces"].array) ?? []
        } else {
            cmuxRows = try await cmux.request("workspace.list", params: [:])["workspaces"].array ?? []
        }
        if let row = cmuxRows.first(where: { $0["id"].string?.lowercased() == workspace.lowercased() }) {
            return .cmux(row)
        }
        if let rex,
           let spaces = try? await rex.spaces(),
           let space = spaces.first(where: { $0.id.lowercased() == workspace.lowercased() }) {
            return .rex(space)
        }
        throw BridgeError("not_found", "The workspace no longer exists.", status: 404)
    }

    private func normalized(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: true).joined(separator: "/")
    }
    private func display(_ url: URL) -> String {
        url.path.hasPrefix(home.path + "/") ? "~" + url.path.dropFirst(home.path.count) : url.path
    }
}
