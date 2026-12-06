import AppKit
import ApplicationServices
import Combine
import Foundation
import ServiceManagement
import SwiftUI

/// Orchestrates the end-to-end Phase 1 Glint loop:
/// Option+Space -> safe context capture -> brain-server /route -> 3-card FloatingPanel
/// -> keyboard/mouse pick -> safe TextInjector -> async /feedback.
@MainActor
final class GlintCoordinator: ObservableObject {
    @Published private(set) var isAccessibilityGranted: Bool = AXIsProcessTrusted()
    @Published private(set) var isHotkeyRunning: Bool = false
    @Published private(set) var isRouting: Bool = false
    @Published private(set) var isLaunchAtLoginEnabled: Bool = (SMAppService.mainApp.status == .enabled)
    @Published private(set) var backendSummary: String = "检查中…"
    @Published private(set) var lastLatencyMs: Double?
    @Published private(set) var lastStatusMessage: String = "按 Fn+Space 在任意输入框呼出认知卡片"
    @Published var hotkeyPreset: GlintHotkeyPreset {
        didSet {
            UserDefaults.standard.set(hotkeyPreset.rawValue, forKey: Self.hotkeyDefaultsKey)
            inputMonitor.preset = hotkeyPreset
            lastStatusMessage = "快捷键已切换为 \(hotkeyPreset.shortLabel)"
        }
    }

    private static let hotkeyDefaultsKey = "glint.hotkeyPreset"

    private let brainClient = BrainClient()
    let seedController: SeedController
    let proactiveMonitor: ProactiveMonitor
    private let contextReader = ContextReader()
    private let textInjector = TextInjector()
    private let inputMonitor = HotkeyAndInputMonitor()
    private let panel = FloatingPanel()

    private var seedChangeCancellable: AnyCancellable?
    private var proactiveChangeCancellable: AnyCancellable?

    private var activeContext: CapturedContext?
    private var activeResponse: RouteResponse?
    private var readingCard: CardItem?
    private var selectedIndex: Int = 0
    private var isPopupVisible: Bool = false
    private var isLoadingPopupVisible: Bool = false
    private var isEditingCustomIntent: Bool = false
    private var inFlightTask: Task<Void, Never>?
    private var routingGeneration: Int = 0
    private var permissionTimer: Timer?
    private var outsideClickMonitor: Any?
    private var appSwitchObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?

    init() {
        let savedRaw = UserDefaults.standard.string(forKey: Self.hotkeyDefaultsKey)
        let resolvedPreset = savedRaw.flatMap(GlintHotkeyPreset.init(rawValue:)) ?? .doubleRightOption
        self.hotkeyPreset = resolvedPreset
        self.lastStatusMessage = "按 \(resolvedPreset.shortLabel) 在任意输入框呼出认知卡片"
        self.seedController = SeedController(brainClient: brainClient)
        self.proactiveMonitor = ProactiveMonitor(brainClient: brainClient, contextReader: contextReader)
        inputMonitor.preset = resolvedPreset

        seedChangeCancellable = seedController.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        proactiveChangeCancellable = proactiveMonitor.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }

        inputMonitor.onTriggerHotkey = { [weak self] in
            self?.handleTriggerHotkey()
        }
        inputMonitor.onPopupKeyCommand = { [weak self] command in
            self?.handlePopupKeyCommand(command)
        }
        inputMonitor.onTypingActivity = { [weak self] in
            self?.proactiveMonitor.handleTypingActivity()
        }

        proactiveMonitor.canProbeNow = { [weak self] in
            guard let self else { return false }
            return !self.isPopupVisible && !self.isLoadingPopupVisible && !self.isRouting && self.seedController.isEnabled
        }
        proactiveMonitor.isReaderOpen = { [weak self] in
            self?.seedController.isReaderOpen ?? false
        }
        proactiveMonitor.onLiveGlintMatched = { [weak self] suggestion in
            self?.seedController.presentLiveGlint(suggestion)
        }
        proactiveMonitor.onClearLiveGlint = { [weak self] in
            self?.seedController.dismissLiveGlint(manual: false)
        }
        seedController.onLiveGlintTimeout = { [weak self] in
            self?.proactiveMonitor.handleLiveGlintTimeout()
        }
        seedController.onLiveGlintEngaged = { [weak self] in
            self?.proactiveMonitor.recordUserEngaged()
        }
        seedController.onLiveGlintDismissed = { [weak self] in
            self?.proactiveMonitor.handleLiveGlintDismissed()
        }
        seedController.onInjectLiveGlint = { [weak self] suggestion, customPrompt in
            self?.injectLiveGlintSuggestion(suggestion, customPrompt: customPrompt)
        }
        start()
    }

    func start() {
        refreshPermissionsAndTaps()
        Task { await refreshBackendHealth() }
        DispatchQueue.main.async { [weak self] in
            self?.seedController.start()
            self?.proactiveMonitor.start()
        }

        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshPermissionsAndTaps()
            }
        }

        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    // Quietly re-warm the local 2B model after macOS sleep so the first trigger stays snappy.
                    await self.brainClient.warmup()
                    await self.refreshBackendHealth()
                    await self.seedController.refreshPool(preserveCurrentId: true)
                }
            }
        }
    }

    func stop() {
        proactiveMonitor.stop()
        seedController.stop()
        permissionTimer?.invalidate()
        permissionTimer = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        inFlightTask?.cancel()
        dismissPopup(recordNegativeFeedback: false)
        inputMonitor.stop()
        isHotkeyRunning = false
    }

    func refreshPermissionsAndTaps() {
        let trusted = AXIsProcessTrusted()
        isAccessibilityGranted = trusted
        if trusted {
            if !isHotkeyRunning {
                isHotkeyRunning = inputMonitor.start()
            }
        } else {
            if isHotkeyRunning {
                inputMonitor.stop()
                isHotkeyRunning = false
            }
        }
    }

    func requestAccessibilityPermission() {
        // Avoid triggering redundant macOS prompt dialogs when already trusted.
        if !AXIsProcessTrusted() {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            AXIsProcessTrustedWithOptions(options)
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
            isLaunchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
            lastStatusMessage = isLaunchAtLoginEnabled ? "已开启登录时自动启动" : "已关闭登录时自动启动"
        } catch {
            isLaunchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
            lastStatusMessage = "开机自启设置失败：请确保 Glint 位于 /Applications"
            NSLog("[Glint] SMAppService toggle failed: \(error.localizedDescription)")
        }
    }

    func openAdminConsole(fragment: String? = nil) {
        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = 18765
        components.path = "/admin/"
        components.fragment = fragment
        if let url = components.url {
            NSWorkspace.shared.open(url)
        } else {
            panel.presentToast(message: "无法打开 Glint 管理台", symbol: "exclamationmark.triangle")
        }
    }

    func openAdminImportFromClipboard() {
        openAdminConsole(fragment: "import")
    }

    func refreshBackendHealth() async {
        do {
            let health = try await brainClient.health()
            let ollamaLabel = health.ollama_reachable ? "Ollama 在线" : "Ollama 未连"
            backendSummary = "\(health.model) · \(health.cards_loaded) 张卡 · \(ollamaLabel)"
        } catch {
            backendSummary = "未连接 (localhost:18765)"
        }
    }

    // MARK: - Trigger & Routing

    private func handleTriggerHotkey() {
        if isPopupVisible {
            dismissPopup(recordNegativeFeedback: true)
            return
        }
        if isLoadingPopupVisible {
            cancelInFlightLoading()
            return
        }

        let t0 = CFAbsoluteTimeGetCurrent()
        // Keep an in-flight /proactive alive so the hotkey can reuse it instead of
        // colliding with the single MPS reranker.
        proactiveMonitor.beginHotkeyClaim()
        seedController.dismissLiveGlint(manual: false)
        inFlightTask?.cancel()
        inFlightTask = Task { [weak self] in
            defer { self?.proactiveMonitor.endHotkeyClaim() }
            guard let self else { return }
            let outcome = await self.contextReader.captureContext()
            let t1 = CFAbsoluteTimeGetCurrent()
            guard !Task.isCancelled else { return }

            let context: CapturedContext
            switch outcome {
            case .captured(let captured):
                context = captured
            case .silentIgnore:
                // Password managers / sensitive apps: stay completely invisible.
                return
            case .blockedSecureField:
                self.lastStatusMessage = "已在密码/敏感输入框自动忽略"
                return
            case .emptyText:
                self.lastStatusMessage = "未检测到可路由的文本"
                self.panel.presentToast(message: "未检测到文本", symbol: "text.cursor")
                return
            }

            // 0ms instant hit if ProactiveMonitor already computed the exact Top-3 within 15s
            if let cachedResponse = self.proactiveMonitor.consumeCachedRoute(
                appName: context.appName,
                inputText: context.inputText
            ) {
                self.activeContext = context
                self.activeResponse = cachedResponse
                self.selectedIndex = 0
                self.lastLatencyMs = 0
                self.lastStatusMessage = "已在 \(context.appName) 秒开缓存卡片 (0ms)"
                self.showPopup()
                let t3 = CFAbsoluteTimeGetCurrent()
                PerfLog.record(String(
                    format: "[PERF][e2e] app=%@ total=%.1fms (capture=%.1f cache_hit=true render=%.1f)",
                    context.appName, (t3 - t0) * 1000.0, (t1 - t0) * 1000.0, (t3 - t1) * 1000.0
                ))
                return
            }

            self.routingGeneration += 1
            let gen = self.routingGeneration
            self.isRouting = true
            self.isLoadingPopupVisible = true
            self.panel.allowsKeyFocus = false
            self.panel.present(
                rootView: CardLoadingPopupView(appName: context.appName),
                anchorAXRect: context.anchorRect
            )
            self.inputMonitor.setPopupInterceptionActive(true, loadingOnly: true)
            self.installDismissMonitors()
            let tReqStart = CFAbsoluteTimeGetCurrent()
            defer {
                if self.routingGeneration == gen {
                    self.isRouting = false
                    if self.isLoadingPopupVisible {
                        self.isLoadingPopupVisible = false
                        self.removeDismissMonitors()
                        self.inputMonitor.setPopupInterceptionActive(false)
                    }
                }
            }

            if let awaited = await self.proactiveMonitor.awaitInFlightRoute(
                appName: context.appName,
                inputText: context.inputText
            ) {
                guard !Task.isCancelled, !awaited.cards.isEmpty else {
                    if !self.isPopupVisible { self.panel.dismiss() }
                    return
                }
                self.activeContext = context
                self.activeResponse = awaited
                self.selectedIndex = 0
                self.lastLatencyMs = awaited.latency_ms
                self.lastStatusMessage = "已在 \(context.appName) 接上实时探测 (\(Int(awaited.latency_ms))ms)"
                self.showPopup()
                let t3 = CFAbsoluteTimeGetCurrent()
                PerfLog.record(String(
                    format: "[PERF][e2e] app=%@ total=%.1fms (capture=%.1f in_flight=true render=%.1f)",
                    context.appName, (t3 - t0) * 1000.0, (t1 - t0) * 1000.0, (t3 - t1) * 1000.0
                ))
                return
            }

            do {
                let response = try await self.brainClient.route(
                    inputText: context.inputText,
                    appName: context.appName
                )
                let t2 = CFAbsoluteTimeGetCurrent()
                guard !Task.isCancelled, !response.cards.isEmpty else {
                    if !self.isPopupVisible { self.panel.dismiss() }
                    return
                }
                self.activeContext = context
                self.activeResponse = response
                self.selectedIndex = 0
                self.lastLatencyMs = response.latency_ms
                self.backendSummary = "\(response.model) · 在线 (\(Int(response.latency_ms))ms)"
                self.lastStatusMessage = "已在 \(context.appName) 路由 \(response.cards.count) 张卡片 (\(Int(response.latency_ms))ms)"
                self.showPopup()
                let t3 = CFAbsoluteTimeGetCurrent()

                let captureMs = (t1 - t0) * 1000.0
                let loadingMs = (tReqStart - t1) * 1000.0
                let httpMs = (t2 - tReqStart) * 1000.0
                let renderMs = (t3 - t2) * 1000.0
                let totalMs = (t3 - t0) * 1000.0
                let ipcMs = httpMs - response.latency_ms
                let perfLine = String(
                    format: "[PERF][e2e] app=%@ total=%.1fms (capture=%.1f loading=%.1f http=%.1f[server=%.1f ipc=%.1f] render=%.1f)",
                    context.appName, totalMs, captureMs, loadingMs, httpMs, response.latency_ms, ipcMs, renderMs
                )
                PerfLog.record(perfLine)
            } catch {
                // Swallow task cancellation when the user re-triggers the hotkey mid-flight.
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                    if !self.isPopupVisible { self.panel.dismiss() }
                    return
                }
                if (error as? URLError)?.code == .timedOut {
                    self.lastStatusMessage = "本地模型响应超时，正在预热中，请再试一次"
                    self.panel.presentToast(message: "本地模型正在预热，请再试一次", symbol: "hourglass")
                } else {
                    self.backendSummary = "未连接 (localhost:18765)"
                    self.lastStatusMessage = "路由失败：请确认 brain-server 已启动 (\(error.localizedDescription))"
                    self.panel.presentToast(message: "brain-server 未启动 (18765)", symbol: "bolt.slash")
                }
                NSLog("[Glint] Route failed: \(error.localizedDescription)")
            }
        }
    }

    private func cancelInFlightLoading() {
        inFlightTask?.cancel()
        inFlightTask = nil
        isRouting = false
        isLoadingPopupVisible = false
        removeDismissMonitors()
        inputMonitor.setPopupInterceptionActive(false)
        if !isPopupVisible {
            panel.dismiss()
        }
    }

    private func showPopup() {
        guard let response = activeResponse, let context = activeContext else { return }
        isLoadingPopupVisible = false
        isPopupVisible = true
        isEditingCustomIntent = false
        panel.allowsKeyFocus = false
        renderPopup(response: response, context: context)
        inputMonitor.setPopupInterceptionActive(true, loadingOnly: false)
        installDismissMonitors()
    }

    private func installDismissMonitors() {
        removeDismissMonitors()

        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isPopupVisible || self.isLoadingPopupVisible else { return }
                let clickPoint = NSEvent.mouseLocation
                if !self.panel.frame.contains(clickPoint) {
                    if self.isLoadingPopupVisible {
                        self.cancelInFlightLoading()
                    } else {
                        self.dismissPopup(recordNegativeFeedback: true)
                    }
                }
            }
        }

        appSwitchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let activatedPID = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            Task { @MainActor [weak self] in
                guard let self, self.isPopupVisible || self.isLoadingPopupVisible else { return }
                // Ignore activating Glint itself when entering the 4th option's inline text field.
                if activatedPID == ProcessInfo.processInfo.processIdentifier {
                    return
                }
                if self.isLoadingPopupVisible {
                    self.cancelInFlightLoading()
                } else {
                    self.dismissPopup(recordNegativeFeedback: true)
                }
            }
        }
    }

    private func removeDismissMonitors() {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
        if let observer = appSwitchObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            appSwitchObserver = nil
        }
    }

    private func renderPopup(response: RouteResponse, context: CapturedContext) {
        let view = CardPopupView(
            cards: response.cards,
            selectedIndex: selectedIndex,
            latencyMs: response.latency_ms,
            appName: context.appName,
            isEditingCustomIntent: isEditingCustomIntent,
            onSelect: { [weak self] idx, forceWrap in
                self?.commitSelection(index: idx, forceWrap: forceWrap)
            },
            onOpenCustomInput: { [weak self] in
                self?.enterCustomIntentMode()
            },
            onSubmitCustomIntent: { [weak self] customText, shouldInject in
                self?.commitCustomIntent(customText, shouldInject: shouldInject)
            },
            onDismiss: { [weak self] in
                self?.dismissPopup(recordNegativeFeedback: true)
            }
        )
        panel.present(rootView: view, anchorAXRect: context.anchorRect)
    }

    private func handlePopupKeyCommand(_ command: PopupKeyCommand) {
        if isLoadingPopupVisible {
            switch command {
            case .cancel, .dismissAndPassThrough:
                cancelInFlightLoading()
            default:
                break
            }
            return
        }
        guard isPopupVisible, !isEditingCustomIntent,
              let response = activeResponse, let context = activeContext else { return }

        // Reader overlay mode for show_checklist / open_resource (never overwrites user input)
        if let card = readingCard {
            switch command {
            case .confirm(let forceWrap):
                if forceWrap {
                    injectReadingCard(card, context: context)
                } else {
                    copyReadingCard(card)
                }
            case .copySelected:
                copyReadingCard(card)
            case .cancel, .dismissAndPassThrough:
                dismissPopup(recordNegativeFeedback: false)
            default:
                break
            }
            return
        }

        let cardCount = response.cards.count
        let totalOptions = cardCount + 1 // 3 cards + 4th custom intent option
        guard cardCount > 0 else { return }

        switch command {
        case .selectIndex(let idx):
            guard idx < cardCount else { return }
            commitSelection(index: idx, forceWrap: false)
        case .openCustomInput:
            enterCustomIntentMode()
        case .moveUp:
            selectedIndex = (selectedIndex - 1 + totalOptions) % totalOptions
            renderPopup(response: response, context: context)
        case .moveDown:
            selectedIndex = (selectedIndex + 1) % totalOptions
            renderPopup(response: response, context: context)
        case .confirm(let forceWrap):
            if selectedIndex == cardCount {
                enterCustomIntentMode()
            } else {
                commitSelection(index: selectedIndex, forceWrap: forceWrap)
            }
        case .copySelected:
            if selectedIndex < cardCount {
                copySelection(index: selectedIndex)
            }
        case .cancel:
            dismissPopup(recordNegativeFeedback: true)
        case .dismissAndPassThrough:
            dismissPopup(recordNegativeFeedback: true)
        }
    }

    private func enterCustomIntentMode() {
        guard isPopupVisible, let response = activeResponse, let context = activeContext else { return }
        isEditingCustomIntent = true
        selectedIndex = response.cards.count
        // Release CGEventTap interception so the inline NSTextField & Chinese IME receive all keys normally.
        inputMonitor.setPopupInterceptionActive(false)
        panel.allowsKeyFocus = true
        renderPopup(response: response, context: context)
    }

    private func commitCustomIntent(_ customText: String, shouldInject: Bool) {
        guard let response = activeResponse, let context = activeContext else {
            dismissPopup(recordNegativeFeedback: false)
            return
        }

        let trimmed = customText.trimmingCharacters(in: .whitespacesAndNewlines)
        dismissPopup(recordNegativeFeedback: false)

        if shouldInject && !trimmed.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) { [weak self] in
                guard let self else { return }
                let outcome = self.textInjector.injectRawAppend(trimmed, context: context)
                if outcome == .copiedToClipboard {
                    self.panel.presentToast(message: "已复制，可 ⌘V 粘贴", symbol: "doc.on.clipboard")
                }
            }
            lastStatusMessage = "已记录并追加自定义指令"
        } else {
            lastStatusMessage = "已记录自定义需求到 usage.db"
            panel.presentToast(message: "已记录你的需求，用于后续迭代", symbol: "checkmark.circle")
        }

        let feedback = FeedbackRequest(
            app_name: context.appName,
            skill_type: response.skill_type,
            input_text: context.inputText,
            recommended_ids: response.cards.map(\.id),
            selected_id: "__custom__",
            inject_mode: shouldInject ? InjectMode.append.rawValue : nil,
            latency_ms: response.latency_ms,
            custom_intent: trimmed,
            predicted_primitive: response.intent?.primitive,
            predicted_goal: response.intent?.goal,
            predicted_clarity: response.intent?.clarity,
            release_version: response.release_version
        )
        Task { await brainClient.sendFeedback(feedback) }
    }

    private func commitSelection(index: Int, forceWrap: Bool) {
        guard let response = activeResponse,
              let context = activeContext,
              index >= 0, index < response.cards.count else {
            dismissPopup(recordNegativeFeedback: false)
            return
        }

        let card = response.cards[index]
        // Unified predictable default: always append cleanly after user input unless Shift+Return forces wrap.
        let effectiveMode: InjectMode = forceWrap ? .wrap : .append

        let feedback = FeedbackRequest(
            app_name: context.appName,
            skill_type: response.skill_type,
            input_text: context.inputText,
            recommended_ids: response.cards.map(\.id),
            selected_id: card.id,
            inject_mode: card.isReaderAction && !forceWrap ? nil : effectiveMode.rawValue,
            latency_ms: response.latency_ms,
            predicted_primitive: response.intent?.primitive,
            predicted_goal: response.intent?.goal,
            predicted_clarity: response.intent?.clarity,
            release_version: response.release_version
        )
        Task { await brainClient.sendFeedback(feedback) }

        // Only open_resource opens light reader without overwriting input; show_checklist appends directly.
        if card.isReaderAction && !forceWrap {
            readingCard = card
            lastStatusMessage = "正在阅读「\(card.title)」(不覆盖输入框)"
            let readerView = LensReaderView(
                card: card,
                onCopy: { [weak self] in
                    self?.copyReadingCard(card)
                },
                onInject: { [weak self] in
                    self?.injectReadingCard(card, context: context)
                },
                onClose: { [weak self] in
                    self?.dismissPopup(recordNegativeFeedback: false)
                }
            )
            panel.present(rootView: readerView, anchorAXRect: context.anchorRect)
            return
        }

        // Close popup and release key interception before injecting text.
        dismissPopup(recordNegativeFeedback: false)
        let injectOutcome = textInjector.inject(card: card, mode: effectiveMode, context: context)
        if injectOutcome == .copiedToClipboard {
            lastStatusMessage = "只读区域：已复制「\(card.title)」完整指令"
            panel.presentToast(message: "已复制，可 ⌘V 粘贴", symbol: "doc.on.clipboard")
        } else {
            lastStatusMessage = "已注入「\(card.title)」(\(effectiveMode.rawValue))"
        }
    }

    private func copySelection(index: Int) {
        guard let response = activeResponse,
              let context = activeContext,
              index >= 0, index < response.cards.count else {
            dismissPopup(recordNegativeFeedback: false)
            return
        }
        let card = response.cards[index]
        let feedback = FeedbackRequest(
            app_name: context.appName,
            skill_type: response.skill_type,
            input_text: context.inputText,
            recommended_ids: response.cards.map(\.id),
            selected_id: card.id,
            inject_mode: "copy",
            latency_ms: response.latency_ms,
            predicted_primitive: response.intent?.primitive,
            predicted_goal: response.intent?.goal,
            predicted_clarity: response.intent?.clarity,
            release_version: response.release_version
        )
        Task { await brainClient.sendFeedback(feedback) }

        dismissPopup(recordNegativeFeedback: false)
        textInjector.copyToClipboard(card: card, context: context)
        lastStatusMessage = "已复制「\(card.title)」到剪贴板"
        panel.presentToast(message: "已复制「\(card.title)」", symbol: "doc.on.clipboard")
    }

    private func copyReadingCard(_ card: CardItem) {
        let text = card.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        dismissPopup(recordNegativeFeedback: false)
        lastStatusMessage = "已复制「\(card.title)」到剪贴板"
        panel.presentToast(message: "已复制「\(card.title)」", symbol: "doc.on.clipboard")
    }

    private func injectReadingCard(_ card: CardItem, context: CapturedContext) {
        dismissPopup(recordNegativeFeedback: false)
        let outcome = textInjector.inject(card: card, mode: .append, context: context)
        if outcome == .copiedToClipboard {
            panel.presentToast(message: "已复制，可 ⌘V 粘贴", symbol: "doc.on.clipboard")
        }
        lastStatusMessage = "已追加注入「\(card.title)」"
    }

    /// Conservative Live Glint adoption: re-activate target app after reader confirmation, then append safely.
    private func injectLiveGlintSuggestion(_ suggestion: LiveGlintSuggestion, customPrompt: String?) {
        let context = suggestion.context
        let card = suggestion.card

        if let hostApp = NSRunningApplication(processIdentifier: context.appPID),
           NSWorkspace.shared.frontmostApplication?.processIdentifier != context.appPID {
            hostApp.activate(options: [])
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self else { return }
            let outcome: InjectOutcome
            if let customPrompt, !customPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                outcome = self.textInjector.injectRawAppend(customPrompt, context: context)
            } else {
                // Reuse battle-tested buildAppendText (deictic flipping + zero-friction var note)
                outcome = self.textInjector.inject(card: card, mode: .append, context: context)
            }
            if outcome == .copiedToClipboard {
                self.panel.presentToast(message: "已复制，可 ⌘V 粘贴", symbol: "doc.on.clipboard")
                self.lastStatusMessage = "已复制实时微光卡「\(card.title)」"
            } else {
                self.lastStatusMessage = "已注入实时微光卡「\(card.title)」到 \(context.appName)"
            }
        }

        let feedback = FeedbackRequest(
            app_name: context.appName,
            skill_type: "cognitive_cards",
            input_text: context.inputText,
            recommended_ids: suggestion.allCards.map(\.id),
            selected_id: card.id,
            inject_mode: InjectMode.append.rawValue,
            latency_ms: suggestion.latencyMs,
            predicted_primitive: suggestion.intent?.primitive,
            predicted_goal: suggestion.intent?.goal,
            predicted_clarity: suggestion.intent?.clarity,
            release_version: suggestion.releaseVersion
        )
        Task { await brainClient.sendFeedback(feedback) }
    }

    private func dismissPopup(recordNegativeFeedback: Bool) {
        let prevContext = activeContext
        let prevResponse = activeResponse
        let wasEditingCustom = isEditingCustomIntent

        isPopupVisible = false
        isLoadingPopupVisible = false
        isEditingCustomIntent = false
        readingCard = nil
        removeDismissMonitors()
        inputMonitor.setPopupInterceptionActive(false)
        panel.dismiss()
        activeContext = nil
        activeResponse = nil

        if wasEditingCustom, let context = prevContext,
           let hostApp = NSRunningApplication(processIdentifier: context.appPID) {
            hostApp.activate(options: [])
        }

        if recordNegativeFeedback, let context = prevContext, let response = prevResponse {
            lastStatusMessage = "已取消（已记录负反馈）"
            let feedback = FeedbackRequest(
                app_name: context.appName,
                skill_type: response.skill_type,
                input_text: context.inputText,
                recommended_ids: response.cards.map(\.id),
                selected_id: nil,
                inject_mode: nil,
                latency_ms: response.latency_ms,
                predicted_primitive: response.intent?.primitive,
                predicted_goal: response.intent?.goal,
                predicted_clarity: response.intent?.clarity,
                release_version: response.release_version
            )
            Task { await brainClient.sendFeedback(feedback) }
        }
    }
}
