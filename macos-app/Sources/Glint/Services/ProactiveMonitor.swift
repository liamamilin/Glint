import AppKit
import Foundation

/// Drives low-interference, read-only real-time proactive probing ("Live Glint"):
/// - Only runs in editors and note apps that expose AX text
/// - Debounces typing activity (2.0s pause) without reading raw keystrokes
/// - Dedups a snippet for 90s only after a finished verdict; timeouts and a busy reranker can retry
/// - Continued typing hides the glint and does not count as an ignore
/// - Caches Top-3 for 15s, and a hotkey waits for an in-flight probe instead of cancelling it
@MainActor
final class ProactiveMonitor: ObservableObject {
    private static let enabledKey = "glint.proactive.enabled"
    private static let sensitivityKey = "glint.proactive.sensitivity"

    private static let pauseDelaySeconds: TimeInterval = 2.0
    private static let sameTextDedupSeconds: TimeInterval = 90.0
    private static let sameCardCooldownSeconds: TimeInterval = 600.0
    private static let hotkeyCacheTTLSeconds: TimeInterval = 15.0

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
                if !isEnabled {
                cancelPending()
                clearLiveGlint()
            }
        }
    }

    @Published var sensitivity: ProactiveSensitivity {
        didSet {
            UserDefaults.standard.set(sensitivity.rawValue, forKey: Self.sensitivityKey)
        }
    }

    /// Callbacks wired by GlintCoordinator
    var canProbeNow: (@MainActor () -> Bool)?
    var isReaderOpen: (@MainActor () -> Bool)?
    var onLiveGlintMatched: (@MainActor (LiveGlintSuggestion) -> Void)?
    var onClearLiveGlint: (@MainActor () -> Void)?

    private let brainClient: BrainClient
    private let contextReader: ContextReader

    private struct InFlightProbe {
        let text: String
        let appName: String
        let task: Task<ProactiveResponse?, Never>
    }

    private var debounceWorkItem: DispatchWorkItem?
    private var runTask: Task<Void, Never>?
    private var probeTask: Task<Void, Never>?
    private var inFlightProbe: InFlightProbe?
    private var appSwitchObserver: NSObjectProtocol?
    private var probeGeneration: Int = 0
    private var scheduleToken: Int = 0
    private var isCapturingForProbe = false
    /// >0 while a hotkey capture/route is in progress. Overlapping probes must not raise the HUD.
    private var hotkeyClaimDepth: Int = 0

    private var lastProbedText: String = ""
    private var lastProbedAt: Date = .distantPast
    private var lastProbeAttemptAt: Date = .distantPast
    private var cardShownAt: [String: Date] = [:]
    private var consecutiveIgnoredCount: Int = 0
    private var hasUnactedLiveGlint: Bool = false
    private var cachedSuggestion: LiveGlintSuggestion?

    init(brainClient: BrainClient, contextReader: ContextReader) {
        self.brainClient = brainClient
        self.contextReader = contextReader

        if UserDefaults.standard.object(forKey: Self.enabledKey) == nil {
            self.isEnabled = true
        } else {
            self.isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        }

        let rawSens = UserDefaults.standard.string(forKey: Self.sensitivityKey)
        self.sensitivity = rawSens.flatMap(ProactiveSensitivity.init(rawValue:)) ?? .balanced
    }

    func start() {
        guard appSwitchObserver == nil else { return }
        appSwitchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let activatedPID = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Ignore activating Glint itself (e.g. clicking Seed HUD / Reader)
                if activatedPID == ProcessInfo.processInfo.processIdentifier {
                    return
                }
                self.cancelPending()
                if self.isReaderOpen?() != true {
                    self.clearLiveGlint()
                }
            }
        }
    }

    func stop() {
        cancelPending()
        if let observer = appSwitchObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            appSwitchObserver = nil
        }
    }

    /// Called on throttled typing activity pulse (no keycode/text).
    func handleTypingActivity() {
        guard isEnabled else { return }
        guard canProbeNow?() ?? true else { return }

        // Quick frontmost whitelist check before scheduling anything
        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              frontApp.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let appName = frontApp.localizedName,
              ContextReader.isProactiveWhitelistedApp(appName)
        else {
            return
        }

        // Resuming a sentence hides the glint. That is the default writing motion,
        // so it must not feed the ignore backoff.
        if hasUnactedLiveGlint && isReaderOpen?() != true {
            clearLiveGlint()
        }

        scheduleDebouncedProbe()
    }

    /// Record positive engagement (user clicked Live Glint or invoked hotkey).
    func recordUserEngaged() {
        consecutiveIgnoredCount = 0
        hasUnactedLiveGlint = false
    }

    /// Called when the 20s Live Glint countdown expires without user interaction.
    func handleLiveGlintTimeout() {
        if hasUnactedLiveGlint {
            consecutiveIgnoredCount = min(6, consecutiveIgnoredCount + 1)
            hasUnactedLiveGlint = false
        }
    }

    /// Called when the user explicitly dismisses a Live Glint via "× / 返回认知种子".
    func handleLiveGlintDismissed() {
        consecutiveIgnoredCount = min(6, consecutiveIgnoredCount + 1)
        hasUnactedLiveGlint = false
        cachedSuggestion = nil
    }

    /// Returns cached 3-card RouteResponse for 0ms hotkey rendering when text matches within 15s.
    func consumeCachedRoute(appName: String, inputText: String) -> RouteResponse? {
        guard let cached = cachedSuggestion else { return nil }
        let age = Date().timeIntervalSince(cached.createdAt)
        guard age <= Self.hotkeyCacheTTLSeconds else {
            cachedSuggestion = nil
            return nil
        }
        let normInput = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        let normCached = cached.context.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cached.context.appName == appName,
              normInput == normCached,
              !cached.allCards.isEmpty
        else {
            return nil
        }
        cachedSuggestion = nil
        recordUserEngaged()
        return cached.asRouteResponse
    }

    /// Drops a not-yet-fired debounce, but keeps an in-flight `/proactive` so the hotkey can reuse it.
    func beginHotkeyClaim() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        hotkeyClaimDepth += 1
        if hasUnactedLiveGlint {
            recordUserEngaged()
        }
    }

    func endHotkeyClaim() {
        hotkeyClaimDepth = max(0, hotkeyClaimDepth - 1)
    }

    /// Waits out a probe already reading or scoring this snippet, then returns its cards when the text matches.
    /// A different snippet, a miss, or a transport failure returns nil so the caller can `/route` after the lock is free.
    func awaitInFlightRoute(appName: String, inputText: String) async -> RouteResponse? {
        if inFlightProbe == nil && isCapturingForProbe {
            let deadline = Date().addingTimeInterval(1.0)
            while inFlightProbe == nil && isCapturingForProbe && Date() < deadline {
                if Task.isCancelled { return nil }
                try? await Task.sleep(nanoseconds: 40_000_000)
            }
        }
        guard let probe = inFlightProbe else { return nil }
        let normalized = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        let sameText = probe.appName == appName && probe.text == normalized
        let response = await probe.task.value
        guard sameText, let response, response.triggered, let card = response.card else { return nil }
        let cards = response.cards.isEmpty ? [card] : response.cards
        guard !cards.isEmpty else { return nil }
        recordUserEngaged()
        return RouteResponse(
            skill_type: "cognitive_cards",
            cards: cards,
            latency_ms: response.latency_ms,
            model: response.model,
            used_fallback: false,
            intent: response.intent,
            release_version: response.release_version
        )
    }

    func cancelPending() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        runTask?.cancel()
        runTask = nil
        invalidateInFlightProbe()
        isCapturingForProbe = false
    }

    // MARK: - Private

    /// Verdicts that describe the text itself. Transport failures and a busy reranker stay retryable.
    private static func isDefinitiveProbeReason(_ reason: String) -> Bool {
        switch reason {
        case "matched", "too_short", "too_long", "non_prose_noise", "stage1_prefilter",
             "no_candidates", "empty_cards", "below_ce_gate":
            return true
        default:
            return false
        }
    }

    private var minProbeIntervalSeconds: TimeInterval {
        if consecutiveIgnoredCount >= 5 { return 60.0 }
        if consecutiveIgnoredCount >= 3 { return 25.0 }
        return 6.0
    }

    private func invalidateInFlightProbe() {
        probeGeneration += 1
        inFlightProbe?.task.cancel()
        inFlightProbe = nil
        probeTask?.cancel()
        probeTask = nil
    }

    private func scheduleDebouncedProbe() {
        debounceWorkItem?.cancel()
        runTask?.cancel()
        runTask = nil
        invalidateInFlightProbe()
        scheduleToken += 1
        let token = scheduleToken

        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.scheduleToken == token else { return }
                let task = Task { @MainActor [weak self] in
                    guard let self, self.scheduleToken == token else { return }
                    await self.runProbe()
                }
                guard self.scheduleToken == token else {
                    task.cancel()
                    return
                }
                self.runTask = task
            }
        }
        debounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pauseDelaySeconds, execute: work)
    }

    private func clearLiveGlint() {
        hasUnactedLiveGlint = false
        onClearLiveGlint?()
    }

    private func markProbed(_ text: String) {
        lastProbedText = text
        lastProbedAt = Date()
    }

    private func runProbe() async {
        guard isEnabled else { return }
        guard canProbeNow?() ?? true else { return }
        guard isReaderOpen?() != true else { return }

        let now = Date()
        guard now.timeIntervalSince(lastProbeAttemptAt) >= minProbeIntervalSeconds else {
            return
        }

        let generation = probeGeneration
        isCapturingForProbe = true
        defer { isCapturingForProbe = false }

        let outcome = await contextReader.captureContextReadOnly()
        guard generation == probeGeneration, !Task.isCancelled else { return }
        guard case .captured(let context) = outcome else { return }
        let trimmed = context.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 10 && trimmed.count <= 600 else { return }
        guard generation == probeGeneration else { return }

        let probeNow = Date()
        if trimmed == lastProbedText && probeNow.timeIntervalSince(lastProbedAt) < Self.sameTextDedupSeconds {
            return
        }
        guard isEnabled, canProbeNow?() ?? true, isReaderOpen?() != true else { return }

        lastProbeAttemptAt = probeNow
        let minCE = sensitivity.minCELogit
        let appName = context.appName
        let requestTask = Task { [brainClient] () -> ProactiveResponse? in
            do {
                return try await brainClient.proactive(
                    inputText: trimmed,
                    appName: appName,
                    minCELogit: minCE
                )
            } catch {
                return nil
            }
        }
        inFlightProbe = InFlightProbe(text: trimmed, appName: appName, task: requestTask)
        probeTask = Task { [weak self] in
            let response = await requestTask.value
            self?.finishProbe(generation: generation, response: response, context: context, text: trimmed)
        }
    }

    private func finishProbe(
        generation: Int,
        response: ProactiveResponse?,
        context: CapturedContext,
        text: String
    ) {
        guard generation == probeGeneration else { return }
        inFlightProbe = nil
        guard let response else { return }

        let definitive = Self.isDefinitiveProbeReason(response.reason)
        guard response.triggered, let card = response.card, let seedItem = response.seed_item else {
            if definitive { markProbed(text) }
            return
        }

        let hitNow = Date()
        let suggestion = LiveGlintSuggestion(
            seedItem: seedItem,
            card: card,
            allCards: response.cards.isEmpty ? [card] : response.cards,
            context: context,
            top1CE: response.top1_ce,
            latencyMs: response.latency_ms,
            model: response.model,
            intent: response.intent,
            releaseVersion: response.release_version,
            createdAt: hitNow
        )

        if hotkeyClaimDepth > 0 {
            if definitive { markProbed(text) }
            cachedSuggestion = suggestion
            return
        }

        if let prevShown = cardShownAt[card.id],
           hitNow.timeIntervalSince(prevShown) < Self.sameCardCooldownSeconds {
            if definitive { markProbed(text) }
            return
        }

        // Focus left this field while the request was in flight: leave the snippet retryable.
        guard canProbeNow?() ?? true,
              isReaderOpen?() != true,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == context.appPID
        else {
            return
        }

        if definitive { markProbed(text) }
        cardShownAt[card.id] = hitNow
        cachedSuggestion = suggestion
        hasUnactedLiveGlint = true
        PerfLog.record(String(
            format: "[PERF][proactive] app=%@ card=%@ ce=%.2f ms=%.1f",
            context.appName, card.id, response.top1_ce ?? 0.0, response.latency_ms
        ))
        onLiveGlintMatched?(suggestion)
    }
}
