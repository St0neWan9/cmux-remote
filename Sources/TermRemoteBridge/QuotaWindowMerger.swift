import Foundation
import TermRemoteCore

/// Monotonic, window-aware merger that prevents stale concurrent CLI sessions,
/// old screen banners, or transient fallback reads from dragging quota backwards.
///
/// Within the same active billing window (`resetsAt` within 120 seconds and still in
/// the future), quota usage is monotonically non-decreasing: an idle session carrying
/// an older snapshot cannot replace a newer higher-usage reading, and an expired window
/// (`resetsAt <= now`) can never replace an active future window. A strictly newer
/// future `resetsAt` always wins so genuine window rollovers take effect immediately.
public struct QuotaWindowMerger: Sendable {
    /// Two `resetsAt` timestamps within this tolerance represent the same billing window
    /// (accommodating rounding between statusLine, local cache, and banner timestamps).
    private static let sameWindowTolerance: TimeInterval = 120

    public init() {}

    /// Canonical key matching the same logical quota bucket across sources (`statusline`,
    /// local cache, and screen banner).
    public func canonicalKey(for window: AgentQuotaWindow, agent: String) -> String {
        if agent == "claude" {
            if window.scope == "five_hour", window.model == nil { return "claude:five_hour" }
            if window.scope == "weekly", window.model == nil { return "claude:seven_day" }
        }
        return window.id
    }

    /// Merges an incoming entry onto an existing entry for the same agent.
    public func merge(existing: AgentQuotaEntry, incoming: AgentQuotaEntry, now: Date) -> AgentQuotaEntry {
        guard existing.agent == incoming.agent else { return incoming }

        // A changed plan tier (when both are known) indicates an account switch — trust incoming as-is.
        if let oldTier = existing.planTier?.trimmingCharacters(in: .whitespacesAndNewlines), !oldTier.isEmpty,
           let newTier = incoming.planTier?.trimmingCharacters(in: .whitespacesAndNewlines), !newTier.isEmpty,
           oldTier.caseInsensitiveCompare(newTier) != .orderedSame {
            return incoming
        }

        // An API-billed session with no subscription windows must not wipe out an actively
        // ticking subscription session on the same host (e.g. mixed sessions). Only let it
        // take over once the subscription reading is quiet (> 10 minutes old) or already API.
        if incoming.billing == "api", incoming.windows.isEmpty,
           existing.billing != "api", !existing.windows.isEmpty {
            let existingFresh = existing.updatedAt.map { now.timeIntervalSince($0) < 600 } ?? false
            let hasActiveFuture = existing.windows.contains { ($0.resetsAt ?? .distantPast) > now }
            if existingFresh && hasActiveFuture {
                return existing
            }
            return incoming
        }

        let existingTime = existing.updatedAt ?? .distantPast
        let incomingTime = incoming.updatedAt ?? .distantPast

        var byKey: [String: (window: AgentQuotaWindow, updatedAt: Date)] = [:]
        for window in existing.windows {
            // Drop windows from long-dead past cycles (> 24h expired) if incoming doesn't renew them.
            if let reset = window.resetsAt, now.timeIntervalSince(reset) > 86_400 {
                continue
            }
            let key = canonicalKey(for: window, agent: existing.agent)
            byKey[key] = (window, existingTime)
        }

        for window in incoming.windows {
            let key = canonicalKey(for: window, agent: incoming.agent)
            if let prior = byKey[key] {
                let chosen = choose(existing: prior.window, existingUpdatedAt: prior.updatedAt,
                                    incoming: window, incomingUpdatedAt: incomingTime, now: now)
                byKey[key] = chosen
            } else {
                byKey[key] = (window, incomingTime)
            }
        }

        let mergedWindows = byKey.values.map(\.window).sorted(by: QuotaStatusLineParser.windowOrder)
        let newestUpdatedAt: Date?
        switch (existing.updatedAt, incoming.updatedAt) {
        case let (a?, b?): newestUpdatedAt = max(a, b)
        case let (a?, nil): newestUpdatedAt = a
        case let (nil, b?): newestUpdatedAt = b
        case (nil, nil): newestUpdatedAt = nil
        }

        return AgentQuotaEntry(
            agent: incoming.agent,
            planTier: incoming.planTier ?? existing.planTier,
            source: incoming.source,
            updatedAt: newestUpdatedAt,
            windows: mergedWindows,
            statuslineInstalled: incoming.statuslineInstalled ?? existing.statuslineInstalled,
            billing: incoming.billing ?? existing.billing
        )
    }

    /// Merges an incoming `statusLine` tick against an existing spooled entry using per-session
    /// and per-window tracking metadata so frozen idle sessions cannot drag quota backwards while
    /// genuine live server resets (such as a Claude quota reset card within the same billing
    /// window) take effect immediately.
    public func mergeWithMeta(
        existing: AgentQuotaEntry?,
        existingMeta: QuotaSpoolMeta?,
        incoming: AgentQuotaEntry,
        sessionTag: String?,
        now: Date
    ) -> (entry: AgentQuotaEntry, meta: QuotaSpoolMeta) {
        let incomingTime = incoming.updatedAt ?? now
        let incomingReadings = readings(for: incoming)

        guard let existing, existing.agent == incoming.agent else {
            var freshMeta = QuotaSpoolMeta()
            for window in incoming.windows {
                let key = canonicalKey(for: window, agent: incoming.agent)
                freshMeta.windowChangedAt[key] = incomingTime
                if let sessionTag { freshMeta.windowOwnerSession[key] = sessionTag }
            }
            if let sessionTag, !incomingReadings.isEmpty {
                freshMeta.sessions[sessionTag] = QuotaSpoolMeta.SessionRecord(updatedAt: now, windows: incomingReadings)
            }
            return (incoming, freshMeta)
        }

        // Account switch (different known plan tier) -> replace entry and reset metadata.
        if let oldTier = existing.planTier?.trimmingCharacters(in: .whitespacesAndNewlines), !oldTier.isEmpty,
           let newTier = incoming.planTier?.trimmingCharacters(in: .whitespacesAndNewlines), !newTier.isEmpty,
           oldTier.caseInsensitiveCompare(newTier) != .orderedSame {
            var freshMeta = QuotaSpoolMeta()
            for window in incoming.windows {
                let key = canonicalKey(for: window, agent: incoming.agent)
                freshMeta.windowChangedAt[key] = incomingTime
                if let sessionTag { freshMeta.windowOwnerSession[key] = sessionTag }
            }
            if let sessionTag, !incomingReadings.isEmpty {
                freshMeta.sessions[sessionTag] = QuotaSpoolMeta.SessionRecord(updatedAt: now, windows: incomingReadings)
            }
            return (incoming, freshMeta)
        }

        var meta = existingMeta ?? QuotaSpoolMeta()

        // Same API-session guard as `merge(existing:incoming:now:)`.
        if incoming.billing == "api", incoming.windows.isEmpty,
           existing.billing != "api", !existing.windows.isEmpty {
            let existingFresh = existing.updatedAt.map { now.timeIntervalSince($0) < 600 } ?? false
            let hasActiveFuture = existing.windows.contains { ($0.resetsAt ?? .distantPast) > now }
            if existingFresh && hasActiveFuture {
                return (existing, meta)
            }
            var freshMeta = QuotaSpoolMeta()
            if let sessionTag {
                freshMeta.sessions[sessionTag] = QuotaSpoolMeta.SessionRecord(updatedAt: now, windows: [:])
            }
            return (incoming, freshMeta)
        }

        let priorSession = sessionTag.flatMap { meta.sessions[$0] }
        let sessionIsUnchangedRepeat: Bool
        let sessionReportedChange: Bool
        if let priorSession, !incomingReadings.isEmpty {
            sessionIsUnchangedRepeat = readingsMatch(priorSession.windows, incomingReadings)
            sessionReportedChange = !sessionIsUnchangedRepeat
        } else {
            sessionIsUnchangedRepeat = false
            sessionReportedChange = false
        }
        if let sessionTag, !incomingReadings.isEmpty {
            meta.sessions[sessionTag] = QuotaSpoolMeta.SessionRecord(updatedAt: now, windows: incomingReadings)
            meta.pruneSessions()
        }

        let existingFallbackTime = existing.updatedAt ?? .distantPast
        var byKey: [String: (window: AgentQuotaWindow, updatedAt: Date)] = [:]
        for window in existing.windows {
            if let reset = window.resetsAt, now.timeIntervalSince(reset) > 86_400 {
                continue
            }
            let key = canonicalKey(for: window, agent: existing.agent)
            let changedAt = meta.windowChangedAt[key] ?? existingFallbackTime
            byKey[key] = (window, changedAt)
        }

        // Cross-window causal signals for first-seen sessions (or agents without session tags):
        // all windows in a single statusLine tick come from the same provider API response.
        var anyNonResetAdvanced = false
        var anyNonResetBehind = false
        for window in incoming.windows {
            let key = canonicalKey(for: window, agent: incoming.agent)
            guard let prior = byKey[key], meta.windowResetAt[key] == nil else { continue }
            if didWindowAdvance(existing: prior.window, incoming: window, now: now) {
                anyNonResetAdvanced = true
            }
            if isWindowStrictlyBehind(existing: prior.window, incoming: window, now: now) {
                anyNonResetBehind = true
            }
        }

        var anyAccepted = false
        for window in incoming.windows {
            let key = canonicalKey(for: window, agent: incoming.agent)
            guard let prior = byKey[key] else {
                byKey[key] = (window, incomingTime)
                meta.windowChangedAt[key] = incomingTime
                if let sessionTag { meta.windowOwnerSession[key] = sessionTag }
                anyAccepted = true
                continue
            }

            // An already-seen session repeating its exact frozen values is idle (terminal redraw).
            if sessionIsUnchangedRepeat {
                continue
            }

            let eReset = validReset(prior.window.resetsAt)
            let iReset = validReset(window.resetsAt)
            let eActive = eReset.map { $0 > now } ?? false
            let iActive = iReset.map { $0 > now } ?? false

            // Never let an already-expired window overwrite an active future window.
            if eActive && !iActive, let iReset, iReset <= now {
                continue
            }

            let eUsed = effectiveUsedPercent(prior.window)
            let iUsed = effectiveUsedPercent(window)
            let sameActivePeriod: Bool
            if let eReset, let iReset, eActive && iActive {
                sameActivePeriod = abs(iReset.timeIntervalSince(eReset)) <= Self.sameWindowTolerance
            } else {
                sameActivePeriod = false
            }

            let sameOwner = sessionTag != nil && meta.windowOwnerSession[key] == sessionTag
            let causalPeerAdvance = anyNonResetAdvanced && !hasShorterNonResetWindowBehind(
                targetKey: key,
                targetWindow: window,
                incoming: incoming,
                existingByKey: byKey,
                meta: meta,
                now: now
            )

            // Guard against a pre-reset idle session (first time seen) dragging a recently-reset
            // window back up while a non-reset peer window (e.g. 5h) is strictly behind.
            if !sessionReportedChange && !sameOwner && meta.windowResetAt[key] != nil && anyNonResetBehind && iUsed > eUsed + 0.05 {
                continue
            }

            let verifiedLiveSource = sessionReportedChange || sameOwner || causalPeerAdvance
            if verifiedLiveSource && sameActivePeriod && iUsed + 0.05 < eUsed {
                // Verified downward reset within the same billing period (e.g. Claude reset card).
                byKey[key] = (window, incomingTime)
                meta.windowChangedAt[key] = incomingTime
                meta.windowResetAt[key] = incomingTime
                if let sessionTag { meta.windowOwnerSession[key] = sessionTag }
                anyAccepted = true
                continue
            }

            // Unstarted reset-less bucket from a live session change (e.g. reset back to 0% with nil reset).
            if (sessionReportedChange || sameOwner) && eActive && iReset == nil && iUsed + 0.05 < eUsed {
                byKey[key] = (window, incomingTime)
                meta.windowChangedAt[key] = incomingTime
                meta.windowResetAt[key] = incomingTime
                if let sessionTag { meta.windowOwnerSession[key] = sessionTag }
                anyAccepted = true
                continue
            }

            let chosen = choose(existing: prior.window, existingUpdatedAt: prior.updatedAt,
                                incoming: window, incomingUpdatedAt: incomingTime, now: now)
            byKey[key] = chosen
            if didWindowMateriallyChange(from: prior.window, to: chosen.window) {
                meta.windowChangedAt[key] = incomingTime
                if let sessionTag { meta.windowOwnerSession[key] = sessionTag }
                // A genuine cycle rollover clears any prior same-cycle reset marker.
                if let eReset, let cReset = validReset(chosen.window.resetsAt),
                   cReset.timeIntervalSince(eReset) > Self.sameWindowTolerance {
                    meta.windowResetAt.removeValue(forKey: key)
                }
                anyAccepted = true
            } else if chosen.window == window {
                anyAccepted = true
            }
        }

        let mergedWindows = byKey.values.map(\.window).sorted(by: QuotaStatusLineParser.windowOrder)
        let newestUpdatedAt: Date?
        if anyAccepted || existing.updatedAt == nil {
            switch (existing.updatedAt, incoming.updatedAt) {
            case let (a?, b?): newestUpdatedAt = max(a, b)
            case let (a?, nil): newestUpdatedAt = a
            case let (nil, b?): newestUpdatedAt = b
            case (nil, nil): newestUpdatedAt = nil
            }
        } else {
            newestUpdatedAt = existing.updatedAt
        }

        let mergedEntry = AgentQuotaEntry(
            agent: incoming.agent,
            planTier: incoming.planTier ?? existing.planTier,
            source: incoming.source,
            updatedAt: newestUpdatedAt,
            windows: mergedWindows,
            statuslineInstalled: incoming.statuslineInstalled ?? existing.statuslineInstalled,
            billing: incoming.billing ?? existing.billing
        )
        return (mergedEntry, meta)
    }

    /// Selects the fresher, monotonic reading between two snapshots of the same quota bucket.
    public func choose(
        existing: AgentQuotaWindow,
        existingUpdatedAt: Date,
        incoming: AgentQuotaWindow,
        incomingUpdatedAt: Date,
        now: Date
    ) -> (window: AgentQuotaWindow, updatedAt: Date) {
        // Amount-only credit buckets have no rolling reset window; newer timestamp wins.
        if existing.remainingPercent == nil && incoming.remainingPercent == nil {
            return incomingUpdatedAt >= existingUpdatedAt
                ? (incoming, incomingUpdatedAt)
                : (existing, existingUpdatedAt)
        }

        let existingReset = validReset(existing.resetsAt)
        let incomingReset = validReset(incoming.resetsAt)
        let existingActive = existingReset.map { $0 > now } ?? false
        let incomingActive = incomingReset.map { $0 > now } ?? false

        // 1. An active future window always beats an already-expired window (`resetsAt <= now`).
        if existingActive && !incomingActive {
            if let incomingReset, incomingReset <= now {
                return (existing, existingUpdatedAt)
            }
            // An unstarted 100% bucket (`resetsAt == nil`) from an idle session must not wipe
            // out an active in-progress window whose reset is still in the future.
            if incomingReset == nil, effectiveUsedPercent(incoming) < effectiveUsedPercent(existing) {
                return (existing, existingUpdatedAt)
            }
        }
        if incomingActive && !existingActive {
            return (incoming, incomingUpdatedAt)
        }

        // 2. Both have active future reset timestamps: compare billing periods first.
        if let eReset = existingReset, let iReset = incomingReset, existingActive && incomingActive {
            let delta = iReset.timeIntervalSince(eReset)
            // Strictly newer billing period -> genuine window rollover, accept immediately.
            if delta > Self.sameWindowTolerance {
                return (incoming, incomingUpdatedAt)
            }
            // Strictly older billing period -> stale session from an earlier cycle, reject.
            if delta < -Self.sameWindowTolerance {
                return (existing, existingUpdatedAt)
            }
            // Same active billing period -> usage is monotonically non-decreasing.
            let eUsed = effectiveUsedPercent(existing)
            let iUsed = effectiveUsedPercent(incoming)
            if iUsed > eUsed + 0.05 {
                return (incoming, max(existingUpdatedAt, incomingUpdatedAt))
            }
            if eUsed > iUsed + 0.05 {
                return (existing, existingUpdatedAt)
            }
            // Equal usage within rounding: prefer the newer timestamp (preserves fresh metadata).
            return incomingUpdatedAt >= existingUpdatedAt
                ? (incoming, incomingUpdatedAt)
                : (existing, existingUpdatedAt)
        }

        // 3. Neither is an active future window (both expired or reset-less): prefer newer timestamp,
        //    breaking close ties (concurrent ticks within 5s) in favor of higher usage.
        let timeDelta = incomingUpdatedAt.timeIntervalSince(existingUpdatedAt)
        if abs(timeDelta) <= 5 {
            let eUsed = effectiveUsedPercent(existing)
            let iUsed = effectiveUsedPercent(incoming)
            if iUsed > eUsed + 0.05 { return (incoming, max(existingUpdatedAt, incomingUpdatedAt)) }
            if eUsed > iUsed + 0.05 { return (existing, existingUpdatedAt) }
        }
        return incomingUpdatedAt >= existingUpdatedAt
            ? (incoming, incomingUpdatedAt)
            : (existing, existingUpdatedAt)
    }

    private func readings(for entry: AgentQuotaEntry) -> [String: QuotaSpoolMeta.WindowReading] {
        var result: [String: QuotaSpoolMeta.WindowReading] = [:]
        for window in entry.windows where window.remainingPercent != nil || window.usedPercent != nil {
            let key = canonicalKey(for: window, agent: entry.agent)
            result[key] = QuotaSpoolMeta.WindowReading(
                usedPercent: effectiveUsedPercent(window),
                resetsAt: validReset(window.resetsAt)
            )
        }
        return result
    }

    private func readingsMatch(
        _ lhs: [String: QuotaSpoolMeta.WindowReading],
        _ rhs: [String: QuotaSpoolMeta.WindowReading]
    ) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for (key, a) in lhs {
            guard let b = rhs[key] else { return false }
            if abs(a.usedPercent - b.usedPercent) > 0.05 { return false }
            switch (a.resetsAt, b.resetsAt) {
            case (nil, nil): break
            case let (da?, db?):
                if abs(da.timeIntervalSince(db)) > Self.sameWindowTolerance { return false }
            default:
                return false
            }
        }
        return true
    }

    private func didWindowAdvance(existing: AgentQuotaWindow, incoming: AgentQuotaWindow, now: Date) -> Bool {
        guard existing.remainingPercent != nil || existing.usedPercent != nil,
              incoming.remainingPercent != nil || incoming.usedPercent != nil else { return false }
        let eReset = validReset(existing.resetsAt)
        let iReset = validReset(incoming.resetsAt)
        let eActive = eReset.map { $0 > now } ?? false
        let iActive = iReset.map { $0 > now } ?? false
        if iActive && !eActive { return true }
        if let eReset, let iReset, eActive && iActive {
            let delta = iReset.timeIntervalSince(eReset)
            if delta > Self.sameWindowTolerance { return true }
            if delta < -Self.sameWindowTolerance { return false }
            return effectiveUsedPercent(incoming) > effectiveUsedPercent(existing) + 0.05
        }
        return false
    }

    private func isWindowStrictlyBehind(existing: AgentQuotaWindow, incoming: AgentQuotaWindow, now: Date) -> Bool {
        guard existing.remainingPercent != nil || existing.usedPercent != nil,
              incoming.remainingPercent != nil || incoming.usedPercent != nil else { return false }
        let eReset = validReset(existing.resetsAt)
        let iReset = validReset(incoming.resetsAt)
        let eActive = eReset.map { $0 > now } ?? false
        let iActive = iReset.map { $0 > now } ?? false
        if eActive && !iActive {
            if let iReset, iReset <= now { return true }
            return effectiveUsedPercent(incoming) + 0.05 < effectiveUsedPercent(existing)
        }
        if let eReset, let iReset, eActive && iActive {
            let delta = iReset.timeIntervalSince(eReset)
            if delta < -Self.sameWindowTolerance { return true }
            if delta > Self.sameWindowTolerance { return false }
            return effectiveUsedPercent(incoming) + 0.05 < effectiveUsedPercent(existing)
        }
        return false
    }

    private func hasShorterNonResetWindowBehind(
        targetKey: String,
        targetWindow: AgentQuotaWindow,
        incoming: AgentQuotaEntry,
        existingByKey: [String: (window: AgentQuotaWindow, updatedAt: Date)],
        meta: QuotaSpoolMeta,
        now: Date
    ) -> Bool {
        let targetMinutes = targetWindow.windowMinutes ?? Int.max
        for window in incoming.windows {
            let key = canonicalKey(for: window, agent: incoming.agent)
            guard key != targetKey, meta.windowResetAt[key] == nil, let prior = existingByKey[key] else { continue }
            let minutes = window.windowMinutes ?? Int.max
            if minutes <= targetMinutes && isWindowStrictlyBehind(existing: prior.window, incoming: window, now: now) {
                return true
            }
        }
        return false
    }

    private func didWindowMateriallyChange(from prior: AgentQuotaWindow, to chosen: AgentQuotaWindow) -> Bool {
        if abs(effectiveUsedPercent(prior) - effectiveUsedPercent(chosen)) > 0.05 { return true }
        if prior.remainingAmount != chosen.remainingAmount { return true }
        switch (validReset(prior.resetsAt), validReset(chosen.resetsAt)) {
        case (nil, nil): return false
        case let (a?, b?): return abs(a.timeIntervalSince(b)) > Self.sameWindowTolerance
        default: return true
        }
    }

    private func validReset(_ date: Date?) -> Date? {
        guard let date, date.timeIntervalSince1970 > 86_400 else { return nil }
        return date
    }

    private func effectiveUsedPercent(_ window: AgentQuotaWindow) -> Double {
        if let used = window.usedPercent { return min(100, max(0, used)) }
        if let remaining = window.remainingPercent { return min(100, max(0, 100 - remaining)) }
        return 0
    }
}
