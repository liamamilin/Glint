import CoreGraphics
import Foundation

enum InjectMode: String, Codable, Sendable {
    case append
    case wrap
}

struct IntentPrediction: Codable, Equatable, Sendable {
    let primitive: String
    let goal: String
    let clarity: String
    let used_embed: Bool?
}

struct CardItem: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let dimension: String
    let intent: String
    let mode: InjectMode
    let prompt: String
    let preview: String
    let action_type: String?
    let primitive: String?
    let source: String?
    let is_exploration: Bool?
    let workflow_id: String?
    let workflow_step: Int?
    let is_workflow_next: Bool?
    let is_l3_breakthrough: Bool?

    var isReaderAction: Bool {
        // Only open_resource (pure tool/reminder references) opens the reader overlay by default;
        // show_checklist cards now append directly into editable inputs just like inject_prompt.
        action_type == "open_resource"
    }
}

struct RouteRequest: Codable, Sendable {
    let input_text: String
    let app_name: String
    let skill_hint: String?

    init(inputText: String, appName: String, skillHint: String? = nil) {
        self.input_text = inputText
        self.app_name = appName
        self.skill_hint = skillHint
    }
}

struct RouteResponse: Codable, Sendable {
    let skill_type: String
    let cards: [CardItem]
    let latency_ms: Double
    let model: String
    let used_fallback: Bool
    let intent: IntentPrediction?
    let release_version: String?
}

struct FeedbackRequest: Codable, Sendable {
    let app_name: String
    let skill_type: String
    let input_text: String
    let recommended_ids: [String]
    let selected_id: String?
    let inject_mode: String?
    let latency_ms: Double?
    let custom_intent: String?
    let predicted_primitive: String?
    let predicted_goal: String?
    let predicted_clarity: String?
    let release_version: String?

    init(
        app_name: String,
        skill_type: String,
        input_text: String,
        recommended_ids: [String],
        selected_id: String?,
        inject_mode: String?,
        latency_ms: Double?,
        custom_intent: String? = nil,
        predicted_primitive: String? = nil,
        predicted_goal: String? = nil,
        predicted_clarity: String? = nil,
        release_version: String? = nil
    ) {
        self.app_name = app_name
        self.skill_type = skill_type
        self.input_text = input_text
        self.recommended_ids = recommended_ids
        self.selected_id = selected_id
        self.inject_mode = inject_mode
        self.latency_ms = latency_ms
        self.custom_intent = custom_intent
        self.predicted_primitive = predicted_primitive
        self.predicted_goal = predicted_goal
        self.predicted_clarity = predicted_clarity
        self.release_version = release_version
    }
}

struct HealthResponse: Codable, Sendable {
    let status: String
    let model: String
    let cards_loaded: Int
    let ollama_reachable: Bool
}

enum CaptureScope: String, Sendable {
    case selection
    case line
    case paragraph
    case fullField
}

struct CapturedContext: Sendable {
    let appName: String
    let appPID: pid_t
    let inputText: String
    let captureScope: CaptureScope
    let anchorRect: CGRect?
    let isEditable: Bool
    /// When AX reads a full paragraph while the caret is in the middle or at the start,
    /// stores the exact prefix before the caret so `.wrap` matches `Cmd+Shift+Up` cleanly.
    let wrapParagraphPrefix: String?

    init(
        appName: String,
        appPID: pid_t,
        inputText: String,
        captureScope: CaptureScope,
        anchorRect: CGRect?,
        isEditable: Bool,
        wrapParagraphPrefix: String? = nil
    ) {
        self.appName = appName
        self.appPID = appPID
        self.inputText = inputText
        self.captureScope = captureScope
        self.anchorRect = anchorRect
        self.isEditable = isEditable
        self.wrapParagraphPrefix = wrapParagraphPrefix
    }
}

// MARK: - Glint Seed (Ambient HUD Carousel)

enum SeedPoolMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case smartMix = "smart_mix"
    case pinnedOnly = "pinned_only"
    case l4All = "l4_all"
    case l3Discovery = "l3_discovery"
    case tierS = "tier_s"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .smartMix: return "全域智能混播 (精读 + L4 + L3探索)"
        case .pinnedOnly: return "📌 仅播我的精读清单"
        case .l4All: return "仅 L4 在架 (S/A/B加权)"
        case .l3Discovery: return "仅 L3 休眠探索"
        case .tierS: return "仅 S 级核心心法"
        }
    }

    var shortLabel: String {
        switch self {
        case .smartMix: return "智能混播"
        case .pinnedOnly: return "精读清单"
        case .l4All: return "L4 在架"
        case .l3Discovery: return "L3 探索"
        case .tierS: return "S 级核心"
        }
    }
}

struct SeedItem: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let tagline: String
    let pain_point: String
    let prompt: String
    let primitive: String
    let category: String
    let tier: String
    let layer: String?
    let source: String
    let trigger_utterances: [String]
    let weight: Double?
    let probability_pct: Double?
    let recall_count_30d: Int?
    let reason_tag: String?
    let is_pinned: Bool?

    var isL3Discovery: Bool {
        (layer ?? "L4").uppercased() == "L3"
    }

    var isPinned: Bool {
        is_pinned == true
    }

    func withPinned(_ pinned: Bool) -> SeedItem {
        SeedItem(
            id: id,
            title: title,
            tagline: tagline,
            pain_point: pain_point,
            prompt: prompt,
            primitive: primitive,
            category: category,
            tier: tier,
            layer: layer,
            source: source,
            trigger_utterances: trigger_utterances,
            weight: weight,
            probability_pct: probability_pct,
            recall_count_30d: recall_count_30d,
            reason_tag: reason_tag,
            is_pinned: pinned
        )
    }
}

struct SeedPoolResponse: Codable, Sendable {
    let items: [SeedItem]
    let mode: String?
    let total_l4: Int
    let total_l3: Int?
    let muted_count: Int
    let snoozed_count: Int
    let pinned_count: Int?
    let release_version: String?
}

struct SeedDrawRequest: Codable, Sendable {
    let mode: String
    let exclude_ids: [String]
}

struct SeedDrawResponse: Codable, Sendable {
    let item: SeedItem?
    let mode: String
    let eligible_count: Int
    let total_l4: Int
    let total_l3: Int
    let muted_count: Int
    let snoozed_count: Int
    let pinned_count: Int?
    let release_version: String?
}

// MARK: - Proactive Live Glint (Real-time Context Whisper)

enum ProactiveSensitivity: String, CaseIterable, Identifiable, Codable, Sendable {
    case strict = "strict"
    case balanced = "balanced"
    case sensitive = "sensitive"

    var id: String { rawValue }

    var minCELogit: Double {
        switch self {
        case .strict: return 1.0
        case .balanced: return 0.5
        case .sensitive: return 0.0
        }
    }

    var label: String {
        switch self {
        case .strict: return "克制 (极低打扰 · CE ≥ 1.0)"
        case .balanced: return "均衡 (推荐 · CE ≥ 0.5)"
        case .sensitive: return "灵敏 (高覆盖 · CE ≥ 0.0)"
        }
    }

    var shortLabel: String {
        switch self {
        case .strict: return "克制"
        case .balanced: return "均衡"
        case .sensitive: return "灵敏"
        }
    }
}

struct ProactiveRequest: Codable, Sendable {
    let input_text: String
    let app_name: String
    let min_ce_logit: Double
    let min_chars: Int
    let min_stage1_cosine: Double
    let min_stage1_bm25: Double

    init(
        inputText: String,
        appName: String,
        minCELogit: Double = 0.5,
        minChars: Int = 10,
        minStage1Cosine: Double = 0.50,
        minStage1BM25: Double = 4.0
    ) {
        self.input_text = inputText
        self.app_name = appName
        self.min_ce_logit = minCELogit
        self.min_chars = minChars
        self.min_stage1_cosine = minStage1Cosine
        self.min_stage1_bm25 = minStage1BM25
    }
}

struct ProactiveResponse: Codable, Sendable {
    let triggered: Bool
    let reason: String
    let card: CardItem?
    let seed_item: SeedItem?
    let cards: [CardItem]
    let top1_ce: Double?
    let top1_cosine: Double?
    let top1_bm25: Double?
    let latency_ms: Double
    let model: String
    let intent: IntentPrediction?
    let release_version: String?
}

struct LiveGlintSuggestion: Sendable {
    let seedItem: SeedItem
    let card: CardItem
    let allCards: [CardItem]
    let context: CapturedContext
    let top1CE: Double?
    let latencyMs: Double
    let model: String
    let intent: IntentPrediction?
    let releaseVersion: String?
    let createdAt: Date

    var asRouteResponse: RouteResponse {
        RouteResponse(
            skill_type: "cognitive_cards",
            cards: allCards,
            latency_ms: latencyMs,
            model: model,
            used_fallback: false,
            intent: intent,
            release_version: releaseVersion
        )
    }
}

struct SeedFeedbackRequest: Codable, Sendable {
    let id: String
    let action: String
    let snooze_days: Int
    let category: String?

    init(id: String, action: String, snoozeDays: Int = 7, category: String? = nil) {
        self.id = id
        self.action = action
        self.snooze_days = snoozeDays
        self.category = category
    }
}

struct SeedFeedbackResponse: Codable, Sendable {
    let ok: Bool
    let muted_count: Int
    let snoozed_count: Int
    let pinned_count: Int?
}

enum SeedOpacityPreset: String, CaseIterable, Identifiable {
    case whisper
    case standard
    case clear

    var id: String { rawValue }

    var label: String {
        switch self {
        case .whisper: return "轻透玻璃"
        case .standard: return "标准磨砂"
        case .clear: return "清晰高对比"
        }
    }

    /// Controls dark/light tint density over the frosted material so text stays crisp even on pure white pages.
    var backdropAlpha: Double {
        switch self {
        case .whisper: return 0.62
        case .standard: return 0.74
        case .clear: return 0.86
        }
    }

    var textAlpha: Double {
        switch self {
        case .whisper: return 0.90
        case .standard: return 0.96
        case .clear: return 1.0
        }
    }
}
