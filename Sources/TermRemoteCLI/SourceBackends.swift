import Foundation
import TermRemoteCore
import TermRemoteBridge

/// Resolves local services; the aggregate controller keeps discovering a
/// desktop cmux and cmux-tui daemons that open after the Bridge started.
struct SourceBackends {
    let controller: any CmuxControlling
    let desktop: (any CmuxControlling)?
    let desktopSocket: String?
    /// Resolves a local cmux that was not running at launch. The resident keeps
    /// this alive so a cmux app opened later still joins the Bridge.
    let resolveDesktop: (@Sendable () async -> (any CmuxControlling)?)?
    init(options: CLIOptions, environment: [String: String], home: URL, transcripts: TuiTranscriptLocator, directory: URL?, mutations: MutationLedger) async throws {
        let explicitSocket = options.value("socket")
        let cli = options.value("cli") ?? "/Applications/cmux.app/Contents/Resources/bin/cmux"
        let directSocket = options.contains("direct-socket")
        let resolver: @Sendable () async -> (any CmuxControlling)? = {
            // The socket location is resolved on every pass: cmux may start with a
            // new socket after the app updates or the machine wakes.
            guard let socket = try? SocketDiscovery().resolve(explicit: explicitSocket, environment: environment, home: home) else { return nil }
            let candidate: any CmuxControlling = !directSocket && FileManager.default.isExecutableFile(atPath: cli)
                ? CLIControlClient(executable: URL(fileURLWithPath: cli), socketPath: socket, environment: environment)
                : UnixSocketClient(path: socket, password: environment["CMUX_REMOTE_SOCKET_PASSWORD"], capability: environment["CMUX_SOCKET_CAPABILITY"])
            guard (try? await candidate.request("system.ping", params: [:])) != nil else { return nil }
            return candidate
        }
        let local = await resolver()
        desktop = local
        desktopSocket = local == nil ? nil : (try? SocketDiscovery().resolve(explicit: explicitSocket, environment: environment, home: home))
        resolveDesktop = resolver
        let router = CmuxBackendRouter(desktop: local, resolveDesktop: resolver,
                                       discovery: TuiSocketDiscovery(explicit: options.values("tui-socket"))) { socket in
            TuiControlAdapter(client: TuiResourceSocketClient(path: socket), transcripts: transcripts, attachments: directory.map { TuiAttachmentStore(directory: $0) }, decisions: mutations, archive: directory.map { TuiBindingRepository(directory: $0) })
        }
        // A Rex-only Mac has no cmux backend at all. The router answers the
        // generic inventory empty and reports cmux-only writes as unsupported,
        // so provider sources stay usable and a later cmux joins automatically.
        controller = router
    }
}
