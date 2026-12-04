import AppKit
import Foundation

/// Drives low-interference, read-only real-time proactive probing ("Live Glint"):
/// - Only runs inside scene-whitelisted apps (AI/Dev, Browsers, Note/Writing)
/// - Debounces typing activity (2.0s pause) without reading raw keystrokes
/// - Enforces strict dedup, per-card 10-minute cooldown, and adaptive backoff on ignores
/// - Caches the full Top-3 result for 15s so pressing the hotkey renders in 0ms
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
                clearLiveGlint(countedAsIgnore: false)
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

    private var debounceWorkItem: DispatchWorkItem?
    private var probeTask: Task<Void, Never>?
    private var appSwitchObserver: NSObjectProtocol?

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
                    self.clearLiveGlint(countedAsIgnore: false)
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

        // If user kept typing while a Live Glint was showing (and reader isn't open),
        // gracefully revert HUD back to normal Seed and reschedule for the next pause.
        if hasUnactedLiveGlint && isReaderOpen?() != true {
            clearLiveGlint(countedAsIgnore: true)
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

    func cancelPending() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        probeTask?.cancel()
        probeTask = nil
    }

    // MARK: - Private

    private var minProbeIntervalSeconds: TimeInterval {
        if consecutiveIgnoredCount >= 5 { return 60.0 }
        if consecutiveIgnoredCount >= 3 { return 25.0 }
        return 6.0
    }

    private func scheduleDebouncedProbe() {
        debounceWorkItem?.cancel()
        probeTask?.cancel()
        probeTask = nil

        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                await self?.runProbe()
            }
        }
        debounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pauseDelaySeconds, execute: work)
    }

    private func clearLiveGlint(countedAsIgnore: Bool) {
        if countedAsIgnore && hasUnactedLiveGlint {
            consecutiveIgnoredCount = min(6, consecutiveIgnoredCount + 1)
        }
        hasUnactedLiveGlint = false
        onClearLiveGlint?()
    }

    private func runProbe() async {
        guard isEnabled else { return }
        guard canProbeNow?() ?? true else { return }
        guard isReaderOpen?() != true else { return }

        let now = Date()
        guard now.timeIntervalSince(lastProbeAttemptAt) >= minProbeIntervalSeconds else {
            return
        }

        probeTask?.cancel()
        probeTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await self.contextReader.captureContextReadOnly()
            guard !Task.isCancelled else { return }

            guard case .captured(let context) = outcome else { return }
            let trimmed = context.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 10 && trimmed.count <= 600 else { return }

            let probeNow = Date()
            if trimmed == self.lastProbedText && probeNow.timeIntervalSince(self.lastProbedAt) < Self.sameTextDedupSeconds {
                return
            }

            self.lastProbeAttemptAt = probeNow
            self.lastProbedText = trimmed
            self.lastProbedAt = probeNow

            do {
                let res = try await self.brainClient.proactive(
                    inputText: trimmed,
                    appName: context.appName,
                    minCELogit: self.sensitivity.minCELogit
                )
                guard !Task.isCancelled else { return }
                guard res.triggered,
                      let card = res.card,
                      let seedItem = res.seed_item
                else {
                    return
                }

                // Per-card cooldown so the same card doesn't flash repeatedly
                let hitNow = Date()
                if let prevShown = self.cardShownAt[card.id],
                   hitNow.timeIntervalSince(prevShown) < Self.sameCardCooldownSeconds {
                    return
                }

                // Make sure the user didn't switch apps or open the popup while the request was in flight
                guard self.canProbeNow?() ?? true,
                      self.isReaderOpen?() != true,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == context.appPID
                else {
                    return
                }

                self.cardShownAt[card.id] = hitNow
                let suggestion = LiveGlintSuggestion(
                    seedItem: seedItem,
                    card: card,
                    allCards: res.cards.isEmpty ? [card] : res.cards,
                    context: context,
                    top1CE: res.top1_ce,
                    latencyMs: res.latency_ms,
                    model: res.model,
                    intent: res.intent,
                    releaseVersion: res.release_version,
                    createdAt: hitNow
                )
                self.cachedSuggestion = suggestion
                self.hasUnactedLiveGlint = true
                PerfLog.record(String(
                    format: "[PERF][proactive] app=%@ card=%@ ce=%.2f ms=%.1f",
                    context.appName, card.id, res.top1_ce ?? 0.0, res.latency_ms
                ))
                self.onLiveGlintMatched?(suggestion)
            } catch {
                // Proactive failures are strictly silent and never show toasts or alerts.
                return
            }
        }
    }
}
