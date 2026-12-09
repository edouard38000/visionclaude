import Foundation

// Brain picker and automatic fallback (spec #25, ticket #30). Which Brain the
// user picked, the order the app falls back in when it can't be reached, and
// which one answers next. Pure: no network, no UI, so it is tested host-less.

/// One Brain the app can talk to.
enum BrainChoice: Hashable, Codable {
    /// The Claude Code session over the channel (WebSocket). The default.
    case claudeCode
    /// A Brain the gateway offers (its `/config` `brains`), by name.
    case gateway(String)
    /// Phone-only: no computer side. A small model on the phone answers (#32).
    case phone

    var label: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .gateway(let name): return BrainChoice.displayName(name)
        case .phone: return "Phone only"
        }
    }

    static func displayName(_ name: String) -> String {
        switch name {
        case "anthropic": return "Claude API"
        case "openai": return "OpenAI"
        case "gemini": return "Gemini"
        case "ollama": return "Ollama"
        case "lmstudio": return "LM Studio"
        case "openai-compatible": return "OpenAI-compatible"
        default: return name
        }
    }
}

/// A Brain the gateway offers, as `/config` lists it.
struct OfferedBrain: Codable, Hashable {
    let name: String
    let vision: Bool
    let tools: Bool
    /// Runs on the computer itself, so it works without internet.
    let local: Bool
}

enum BrainRouter {
    /// Chosen Brain, then each local model the computer offers, then phone-only.
    static func defaultOrder(chosen: BrainChoice, offered: [OfferedBrain]) -> [BrainChoice] {
        var order = [chosen]
        for brain in offered where brain.local {
            order.append(.gateway(brain.name))
        }
        order.append(.phone)
        return dedupe(order)
    }

    /// The user's own order with the chosen Brain first, anything missing from it
    /// (a Brain the gateway started offering since) after, and phone-only last.
    static func order(chosen: BrainChoice, saved: [BrainChoice]?, offered: [OfferedBrain]) -> [BrainChoice] {
        guard let saved, !saved.isEmpty else { return defaultOrder(chosen: chosen, offered: offered) }
        var order = [chosen] + saved.filter { $0 != .phone }
        order += defaultOrder(chosen: chosen, offered: offered)
        return dedupe(order.filter { $0 != .phone }) + [.phone]
    }

    /// The first Brain of `order` after `current` (from the start when nil) that
    /// can answer: not known unreachable, and, for a gateway Brain, still offered.
    /// Phone-only is the last resort and is always returned when nothing else is left.
    static func next(
        in order: [BrainChoice],
        after current: BrainChoice?,
        unreachable: Set<BrainChoice>,
        offered: [OfferedBrain]
    ) -> BrainChoice {
        let offeredNames = Set(offered.map(\.name))
        let start = current.flatMap { order.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        for choice in order[min(start, order.count)...] {
            if unreachable.contains(choice) { continue }
            switch choice {
            case .gateway(let name) where !offeredNames.contains(name): continue
            default: return choice
            }
        }
        return .phone
    }

    private static func dedupe(_ order: [BrainChoice]) -> [BrainChoice] {
        var seen = Set<BrainChoice>()
        return order.filter { seen.insert($0).inserted }
    }
}
