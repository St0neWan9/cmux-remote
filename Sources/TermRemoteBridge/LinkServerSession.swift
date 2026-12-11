import Foundation
import CryptoKit
import TermRemoteCore

/// One ordered encrypted session; authorization remains in the fixed resource router.
actor LinkServerSession {
    private let router: BridgeRouter
    private let authority: ConnectionAuthority
    private let expectedClientID: String?
    private let writer: LinkPacketWriter
    private var cipher: LinkCipher?
    private var clientID: String?
    private var closed = false
    private var requests: [String: Task<Void, Never>] = [:]
    private var subscriptions: [String: Task<Void, Never>] = [:]
    /// Response deliveries awaiting in-order acknowledgement of their chunks.
    private var deliveries: [String: LinkChunkDelivery] = [:]
    /// Chunks a response may have unacknowledged; a relayed path pays one round trip per window, not per chunk.
    static let chunkWindow = 4
    private var handshakeDeadline: Task<Void, Never>?
    init(router: BridgeRouter, authority: ConnectionAuthority, send: @escaping @Sendable (Data) async throws -> Void, terminate: @escaping @Sendable () -> Void, expectedClientID: String? = nil) {
        self.expectedClientID = expectedClientID; self.router = router; self.authority = authority; writer = LinkPacketWriter(send: send, terminate: terminate)
    }
    /// How long a channel may stay unauthenticated. The phone's own dial gives the relay ten seconds to
    /// authenticate, so a shorter deadline here drops exactly the dials that are slow but would have made it:
    /// the log shows channels closed five seconds in, with no client named, right after the relay reconnected.
    static let handshakeWindow: Duration = .seconds(12)
    func start() {
        guard handshakeDeadline == nil else { return }
        handshakeDeadline = Task { [weak self] in
            do { try await Task.sleep(for: Self.handshakeWindow) } catch { return }
            await self?.expireHandshake()
        }
    }
    private func expireHandshake() async {
        guard handshakeDeadline != nil, clientID == nil else { return }
        BridgeLog.shared.warning("link", "link handshake timed out after \(Self.handshakeWindow.components.seconds)s; closing the channel")
        await close()
    }
    func receive(_ data: Data) async {
        guard !closed else { return }
        do {
            if cipher == nil {
                guard data.count <= 8192 else { throw BridgeError("too_large", "Invalid handshake size.") }
                let proposal = try JSONDecoder().decode(SignedValue<LinkProposal>.self, from: data)
                let key = P256.KeyAgreement.PrivateKey()
                let acceptance = try await authority.acceptLink(proposal, key: key)
                guard !closed else { throw CancellationError() }
                cipher = try LinkCipher(key: key, peerKey: proposal.value.agreementKey, proposal: proposal, acceptance: acceptance, server: true)
                await writer.setCipher(cipher!)
                clientID = try IdentityCryptography().identityID(publicKey: proposal.value.clientPublicKey)
                guard expectedClientID == nil || expectedClientID == clientID else { throw BridgeError("unauthorized", "The relay channel belongs to another device.") }
                try await writer.write(JSONEncoder().encode(acceptance)); handshakeDeadline?.cancel(); handshakeDeadline = nil
                BridgeLog.shared.info("link", "link session opened client=\(self.clientID?.prefix(8) ?? "?") relayed=\(self.expectedClientID != nil)")
                return
            }
            let frame = try cipher!.open(data)
            switch frame.kind {
            case "ack":
                // Acknowledgements arrive in chunk order and only for chunks already sent; anything else ends the link.
                guard var item = deliveries[frame.id], frame.index == item.acknowledged, item.acknowledged < item.sent else { throw BridgeError("invalid_request", "Unexpected response acknowledgement.") }
                item.acknowledged += 1
                // The client frees its slot on the final chunk; free ours in the same ordered step, not when the
                // delivering task next runs, or a loaded Bridge rejects the client's next legitimate request.
                if item.acknowledged == item.count { requests[frame.id] = nil }
                let waiter = item.waiter; item.waiter = nil; deliveries[frame.id] = item; waiter?.resume()
            case "cancel":
                if let ended = subscriptions.removeValue(forKey: frame.id) {
                    ended.cancel()
                    BridgeLog.shared.debug("link", "link subscription cancelled client=\(clientID?.prefix(8) ?? "?") id=\(frame.id.prefix(8)) open=\(subscriptions.count)")
                }
                requests.removeValue(forKey: frame.id)?.cancel()
                deliveries.removeValue(forKey: frame.id)?.waiter?.resume(throwing: CancellationError())
            case "request", "subscribe":
                guard requests[frame.id] == nil, subscriptions[frame.id] == nil, requests.count < 8,
                      let method = frame.method, ["GET", "POST"].contains(method), let uri = frame.uri,
                      uri.hasPrefix("/v2/") || uri.hasPrefix("/v3/"), let clientID else { throw BridgeError("invalid_request", "Invalid resource request or full link.") }
                BridgeLog.shared.debug("link", "link request id=\(frame.id.prefix(8)) \(frame.kind) \(method) \(uri.split(separator: "?").first.map(String.init) ?? uri)")
                try router.verifyChannelIdentity(frame, clientID: clientID)
                if frame.kind == "subscribe" {
                    guard subscriptions.count < 16 else { throw BridgeError("too_large", "The subscription limit was reached.") }
                    let identity: String
                    do { identity = try await router.subscriptionIdentity(frame, clientID: clientID) }
                    catch let refusal as BridgeError where refusal.status == 401 || refusal.status == 403 {
                        // A stale epoch after a Bridge restart refuses this subscription only. Closing the link
                        // instead made the client redial and resubscribe under the same epoch, forever.
                        BridgeLog.shared.warning("link", "subscription refused id=\(frame.id.prefix(8)) code=\(refusal.code)")
                        try await send(LinkFrame(kind: "event", id: frame.id, data: Data(refusal.code.utf8), status: refusal.status, final: true))
                        return
                    }
                    subscriptions[frame.id] = Task { [weak self] in await self?.observe(frame, clientID: identity) }
                    // The count shows a client that opens the same subscription more than once.
                    BridgeLog.shared.debug("link", "link subscription open client=\(clientID.prefix(8)) id=\(frame.id.prefix(8)) open=\(subscriptions.count)")
                } else {
                    requests[frame.id] = Task { [weak self] in
                        guard let self else { return }
                        let baseline = try? await authority.currentClient(clientID)
                        let response = await router.respondResource(method: method, uri: uri, authorization: frame.authorization, body: frame.data ?? Data())
                        await self.finish(frame.id, response: response, baseline: uri.hasPrefix("/v2/enrollment/") || uri == "/v2/identity" ? nil : baseline)
                    }
                }
            default: throw BridgeError("invalid_request", "Unexpected client link message.")
            }
        } catch {
            BridgeLog.shared.warning("link", "link session closing client=\(clientID?.prefix(8) ?? "?") reason=\(error)")
            await close()
        }
    }
    func isRevoked() async -> Bool {
        guard let clientID else { return false }
        return await authority.enrolledClients().contains { $0.id == clientID && $0.revoked }
    }
    func close() async {
        guard !closed else { return }; closed = true
        BridgeLog.shared.info("link", "link session closed client=\(self.clientID?.prefix(8) ?? "?")")
        handshakeDeadline?.cancel(); handshakeDeadline = nil
        for task in requests.values { task.cancel() }; requests.removeAll()
        for task in subscriptions.values { task.cancel() }; subscriptions.removeAll()
        for item in deliveries.values { item.waiter?.resume(throwing: CancellationError()) }; deliveries.removeAll()
        cipher = nil; await writer.close()
    }
    private func finish(_ id: String, response: HTTPResourceResponse, baseline: EnrolledClient?) async {
        defer { requests[id] = nil }
        do {
            guard response.data.count <= 8_388_608 else { throw BridgeError("too_large", "The resource response exceeds its bound.") }
            let count = max(1, (response.data.count + 65_535) / 65_536)
            deliveries[id] = LinkChunkDelivery(count: count)
            defer { deliveries[id] = nil }
            for index in 0..<count {
                // At most `chunkWindow` chunks wait for acknowledgement; the oldest must clear before another is sent.
                try await acknowledged(id, atLeast: index - Self.chunkWindow + 1)
                try Task.checkCancellation()
                if let baseline {
                    let current = try await authority.currentClient(baseline.id)
                    guard current.grant.signature == baseline.grant.signature, current.scope == baseline.scope else { throw BridgeError("scope_denied", "The grant changed during response delivery.", status: 403) }
                }
                let start = min(index * 65_536, response.data.count), end = min(start + 65_536, response.data.count)
                guard deliveries[id] != nil else { throw CancellationError() }
                deliveries[id]?.sent = index + 1
                try await send(LinkFrame(kind: "response", id: id, data: response.data.subdata(in: start..<end), status: response.status, contentType: response.contentType, index: index, final: index == count - 1))
            }
            try await acknowledged(id, atLeast: count)
            BridgeLog.shared.debug("link", "link response id=\(id.prefix(8)) status=\(response.status) bytes=\(response.data.count)")
        } catch is CancellationError {
            // The client cancelled this request only; the link and its other requests continue.
            BridgeLog.shared.debug("link", "link response cancelled id=\(id.prefix(8))")
        } catch let timeout as LinkConsumerTimeout {
            // A consumer that stopped acknowledging loses this response only. Closing the channel here used to take
            // every other request and subscription with it, and the phone redialled over one slow read.
            BridgeLog.shared.warning("link", "link response expired id=\(id.prefix(8)) status=\(response.status) sent=\(timeout.sent) acknowledged=\(timeout.acknowledged); the response ends, the channel stays")
        } catch {
            BridgeLog.shared.warning("link", "link response failed id=\(id.prefix(8)) status=\(response.status) reason=\(error); closing session")
            await close()
        }
    }
    /// Waits until `count` chunks of a delivery are acknowledged. A consumer that makes no progress for
    /// twenty seconds is disconnected rather than buffered for.
    private func acknowledged(_ id: String, atLeast count: Int) async throws {
        while true {
            guard let item = deliveries[id] else { throw CancellationError() }
            if item.acknowledged >= count { return }
            let token = UUID()
            let deadline = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
                await self?.expire(id, token: token)
            }
            defer { deadline.cancel() }
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, any Error>) in
                    guard deliveries[id] != nil else { waiter.resume(throwing: CancellationError()); return }
                    deliveries[id]?.waiter = waiter; deliveries[id]?.token = token
                }
            } onCancel: { Task { await self.expire(id, token: token, error: CancellationError()) } }
        }
    }
    private func expire(_ id: String, token: UUID, error: (any Error)? = nil) {
        guard let item = deliveries[id], item.token == token, let waiter = item.waiter else { return }
        deliveries[id]?.waiter = nil
        waiter.resume(throwing: error ?? LinkConsumerTimeout(sent: item.sent, acknowledged: item.acknowledged))
    }
    private func observe(_ frame: LinkFrame, clientID: String) async {
        defer { subscriptions[frame.id] = nil }
        var digest: String?, stamp: String?, sequence = 0
        do {
            while !Task.isCancelled && !closed {
                // An unchanged stamp means the handler would answer what this subscription already sent, so
                // the tick costs no discovery, parse or encode. It is read before the handler: a change
                // racing the read is seen again next tick rather than lost. The first tick always runs.
                let current = await router.subscriptionStamp(uri: frame.uri!, clientID: clientID)
                if current == nil || current != stamp {
                    let response = await router.respondResource(method: "GET", uri: frame.uri!, authorization: nil, body: Data(), subscriptionClientID: clientID)
                    guard response.status == 200 else {
                        try await send(LinkFrame(kind: "event", id: frame.id, status: response.status, final: true)); return
                    }
                    stamp = current
                    let next = try LinkObservationDigest().digest(response.data)
                    if next != digest {
                        _ = try await authority.currentClient(clientID)
                        sequence += 1; digest = next
                        try await send(LinkFrame(kind: "event", id: frame.id, data: Data(authority.epoch.utf8), status: 200, index: sequence, final: false))
                    }
                }
                // Adaptive cadence: active conversations observe quickly via cheap metadata/text checks;
                // idle/list/feed subscriptions stay at their slower interval. Cancelled with the subscription.
                try await Task.sleep(for: await router.subscriptionInterval(uri: frame.uri!))
            }
        } catch { if !Task.isCancelled { await close() } }
    }
    private func send(_ frame: LinkFrame) async throws {
        guard !closed, cipher != nil else { throw CancellationError() }
        try await writer.write(frame)
    }
}
