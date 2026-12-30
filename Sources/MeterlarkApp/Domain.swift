import Foundation

struct TokenTotals: Codable, Equatable, Sendable {
    var inputTokens: Int64 = 0
    var outputTokens: Int64 = 0
    var cacheCreationTokens: Int64 = 0
    var cacheReadTokens: Int64 = 0

    var totalTokens: Int64 {
        [inputTokens, outputTokens, cacheCreationTokens, cacheReadTokens].reduce(0) { partial, value in
            let (sum, overflow) = partial.addingReportingOverflow(value)
            return overflow ? Int64.max : sum
        }
    }

    var hasRepresentableTotal: Bool {
        var total: Int64 = 0
        for value in [inputTokens, outputTokens, cacheCreationTokens, cacheReadTokens] {
            let (sum, overflow) = total.addingReportingOverflow(value)
            if overflow { return false }
            total = sum
        }
        return true
    }

    static let zero = TokenTotals()

    private enum CodingKeys: String, CodingKey {
        case inputTokens, outputTokens, cacheCreationTokens, cacheReadTokens
    }

    init() {}

    init(
        inputTokens: Int64 = 0,
        outputTokens: Int64 = 0,
        cacheCreationTokens: Int64 = 0,
        cacheReadTokens: Int64 = 0
    ) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheCreationTokens = cacheCreationTokens
        self.cacheReadTokens = cacheReadTokens
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        inputTokens = try container.decodeIfPresent(Int64.self, forKey: .inputTokens) ?? 0
        outputTokens = try container.decodeIfPresent(Int64.self, forKey: .outputTokens) ?? 0
        cacheCreationTokens = try container.decodeIfPresent(Int64.self, forKey: .cacheCreationTokens) ?? 0
        cacheReadTokens = try container.decodeIfPresent(Int64.self, forKey: .cacheReadTokens) ?? 0
    }

    static func +(lhs: TokenTotals, rhs: TokenTotals) -> TokenTotals {
        TokenTotals(
            inputTokens: saturatingAdd(lhs.inputTokens, rhs.inputTokens),
            outputTokens: saturatingAdd(lhs.outputTokens, rhs.outputTokens),
            cacheCreationTokens: saturatingAdd(lhs.cacheCreationTokens, rhs.cacheCreationTokens),
            cacheReadTokens: saturatingAdd(lhs.cacheReadTokens, rhs.cacheReadTokens)
        )
    }

    private static func saturatingAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : sum
    }

    static func +=(lhs: inout TokenTotals, rhs: TokenTotals) {
        lhs = lhs + rhs
    }
}

struct DailyUsage: Codable, Equatable, Identifiable, Sendable {
    let period: String
    var tokens: TokenTotals
    var estimatedCost: Double

    var id: String { period }
}

struct AgentUsage: Codable, Equatable, Identifiable, Sendable {
    let name: String
    var tokens: TokenTotals
    var estimatedCost: Double

    var id: String { name }
}

struct ModelUsage: Codable, Equatable, Identifiable, Sendable {
    let agent: String
    let name: String
    var tokens: TokenTotals
    var estimatedCost: Double
    var hasKnownPricing: Bool
    var pricingSource: ModelPricingSource
    var pricingProviderIDs: [String]
    var pricingTierThreshold: Int64?
    var pricingBackendThreshold: Int64?

    var id: String { "\(agent)::\(name)" }

    init(
        agent: String,
        name: String,
        tokens: TokenTotals,
        estimatedCost: Double,
        hasKnownPricing: Bool,
        pricingSource: ModelPricingSource? = nil,
        pricingProviderIDs: [String] = [],
        pricingTierThreshold: Int64? = nil,
        pricingBackendThreshold: Int64? = nil
    ) {
        self.agent = agent
        self.name = name
        self.tokens = tokens
        self.estimatedCost = estimatedCost
        self.hasKnownPricing = hasKnownPricing
        self.pricingSource = pricingSource ?? (hasKnownPricing ? .ccusage : .unknown)
        self.pricingProviderIDs = PricingProviderIdentity.normalized(pricingProviderIDs)
        self.pricingTierThreshold = pricingTierThreshold
        self.pricingBackendThreshold = pricingBackendThreshold
    }

    private enum CodingKeys: String, CodingKey {
        case agent, name, tokens, estimatedCost, hasKnownPricing, pricingSource, pricingProviderIDs, pricingTierThreshold, pricingBackendThreshold
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        agent = try container.decode(String.self, forKey: .agent)
        name = try container.decode(String.self, forKey: .name)
        tokens = try container.decode(TokenTotals.self, forKey: .tokens)
        estimatedCost = try container.decode(Double.self, forKey: .estimatedCost)
        hasKnownPricing = try container.decodeIfPresent(Bool.self, forKey: .hasKnownPricing) ?? (estimatedCost > 0)
        pricingSource = try container.decodeIfPresent(ModelPricingSource.self, forKey: .pricingSource)
            ?? (hasKnownPricing ? .ccusage : .unknown)
        pricingProviderIDs = PricingProviderIdentity.normalized(
            try container.decodeIfPresent([String].self, forKey: .pricingProviderIDs) ?? []
        )
        pricingTierThreshold = try container.decodeIfPresent(Int64.self, forKey: .pricingTierThreshold)
        pricingBackendThreshold = try container.decodeIfPresent(Int64.self, forKey: .pricingBackendThreshold)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(agent, forKey: .agent)
        try container.encode(name, forKey: .name)
        try container.encode(tokens, forKey: .tokens)
        try container.encode(estimatedCost, forKey: .estimatedCost)
        try container.encode(hasKnownPricing, forKey: .hasKnownPricing)
        try container.encode(pricingSource, forKey: .pricingSource)
        try container.encode(pricingProviderIDs, forKey: .pricingProviderIDs)
        try container.encodeIfPresent(pricingTierThreshold, forKey: .pricingTierThreshold)
        try container.encodeIfPresent(pricingBackendThreshold, forKey: .pricingBackendThreshold)
    }
}

struct DailyModelUsage: Codable, Equatable, Identifiable, Sendable {
    let period: String
    let agent: String
    let name: String
    var tokens: TokenTotals
    var estimatedCost: Double
    var hasKnownPricing: Bool
    var pricingSource: ModelPricingSource
    var pricingProviderIDs: [String]
    var pricingTierThreshold: Int64?
    var pricingBackendThreshold: Int64?

    var id: String { "\(period)::\(agent)::\(name)" }

    init(
        period: String,
        agent: String,
        name: String,
        tokens: TokenTotals,
        estimatedCost: Double,
        hasKnownPricing: Bool,
        pricingSource: ModelPricingSource? = nil,
        pricingProviderIDs: [String] = [],
        pricingTierThreshold: Int64? = nil,
        pricingBackendThreshold: Int64? = nil
    ) {
        self.period = period
        self.agent = agent
        self.name = name
        self.tokens = tokens
        self.estimatedCost = estimatedCost
        self.hasKnownPricing = hasKnownPricing
        self.pricingSource = pricingSource ?? (hasKnownPricing ? .ccusage : .unknown)
        self.pricingProviderIDs = PricingProviderIdentity.normalized(pricingProviderIDs)
        self.pricingTierThreshold = pricingTierThreshold
        self.pricingBackendThreshold = pricingBackendThreshold
    }

    private enum CodingKeys: String, CodingKey {
        case period, agent, name, tokens, estimatedCost, hasKnownPricing, pricingSource, pricingProviderIDs, pricingTierThreshold, pricingBackendThreshold
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        period = try container.decode(String.self, forKey: .period)
        agent = try container.decode(String.self, forKey: .agent)
        name = try container.decode(String.self, forKey: .name)
        tokens = try container.decode(TokenTotals.self, forKey: .tokens)
        estimatedCost = try container.decode(Double.self, forKey: .estimatedCost)
        hasKnownPricing = try container.decodeIfPresent(Bool.self, forKey: .hasKnownPricing) ?? (estimatedCost > 0)
        pricingSource = try container.decodeIfPresent(ModelPricingSource.self, forKey: .pricingSource)
            ?? (hasKnownPricing ? .ccusage : .unknown)
        pricingProviderIDs = PricingProviderIdentity.normalized(
            try container.decodeIfPresent([String].self, forKey: .pricingProviderIDs) ?? []
        )
        pricingTierThreshold = try container.decodeIfPresent(Int64.self, forKey: .pricingTierThreshold)
        pricingBackendThreshold = try container.decodeIfPresent(Int64.self, forKey: .pricingBackendThreshold)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(period, forKey: .period)
        try container.encode(agent, forKey: .agent)
        try container.encode(name, forKey: .name)
        try container.encode(tokens, forKey: .tokens)
        try container.encode(estimatedCost, forKey: .estimatedCost)
        try container.encode(hasKnownPricing, forKey: .hasKnownPricing)
        try container.encode(pricingSource, forKey: .pricingSource)
        try container.encode(pricingProviderIDs, forKey: .pricingProviderIDs)
        try container.encodeIfPresent(pricingTierThreshold, forKey: .pricingTierThreshold)
        try container.encodeIfPresent(pricingBackendThreshold, forKey: .pricingBackendThreshold)
    }
}

/// Model-less usage (such as tool-result or compaction/summary tokens and
/// their upstream recorded cost) reported in a day/agent total without a
/// `modelBreakdowns` entry. Kept separate from `ModelUsage` / `DailyModelUsage`
/// so it never pollutes model-based pricing lookup or unknown-model warnings.
struct DailyUnattributedUsage: Codable, Equatable, Identifiable, Sendable {
    let period: String
    let agent: String
    var tokens: TokenTotals
    var estimatedCost: Double

    var id: String { "\(period)::\(agent)" }
}

enum PricingSource: String, Codable, Sendable {
    case ccusage
    case custom
    case remote
    case mixed
    case approximate
    case unknown
}

enum ModelPricingSource: String, Codable, Sendable {
    case ccusage
    case custom
    case remote
    case mixed
    case approximate
    case unknown
}

enum PricingProviderIdentity {
    static func normalized(_ providerIDs: [String]) -> [String] {
        Array(Set(providerIDs.compactMap { providerID in
            let trimmed = providerID.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        })).sorted()
    }
}

struct UsageQueryScope: Codable, Equatable, Sendable {
    let since: String
    let until: String
    let timeZone: String
    let lookbackDays: Int
    /// Sorted agent identifiers removed from the report. Part of the scope so
    /// a snapshot built under a different agent filter is never shown or used
    /// as a pricing fallback for the current one.
    let excludedAgents: [String]

    init(
        since: String,
        until: String,
        timeZone: String,
        lookbackDays: Int,
        excludedAgents: [String] = []
    ) {
        self.since = since
        self.until = until
        self.timeZone = timeZone
        self.lookbackDays = lookbackDays
        self.excludedAgents = excludedAgents
    }

    private enum CodingKeys: String, CodingKey {
        case since, until, timeZone, lookbackDays, excludedAgents
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        since = try container.decode(String.self, forKey: .since)
        until = try container.decode(String.self, forKey: .until)
        timeZone = try container.decode(String.self, forKey: .timeZone)
        lookbackDays = try container.decode(Int.self, forKey: .lookbackDays)
        excludedAgents = try container.decodeIfPresent([String].self, forKey: .excludedAgents) ?? []
    }
}

struct UsageSnapshot: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 5

    let schemaVersion: Int
    let generatedAt: Date
    let pricingUpdatedAt: Date?
    let queryScope: UsageQueryScope?
    let customPricingRevision: String?
    let modelCatalogRevision: String?
    let days: [DailyUsage]
    let dailyModels: [DailyModelUsage]
    let unattributedUsage: [DailyUnattributedUsage]
    let agents: [AgentUsage]
    let models: [ModelUsage]
    let totalTokens: TokenTotals
    let estimatedCost: Double
    let unknownPricingModels: [String]
    let pricingSource: PricingSource

    static let empty = UsageSnapshot(
        schemaVersion: currentSchemaVersion,
        generatedAt: .distantPast,
        pricingUpdatedAt: nil,
        queryScope: nil,
        customPricingRevision: nil,
        modelCatalogRevision: nil,
        days: [],
        dailyModels: [],
        unattributedUsage: [],
        agents: [],
        models: [],
        totalTokens: .zero,
        estimatedCost: 0,
        unknownPricingModels: [],
        pricingSource: .unknown
    )

    var hasData: Bool { !days.isEmpty || !models.isEmpty || !unattributedUsage.isEmpty }

    var attributedTokens: TokenTotals {
        dailyModels.reduce(.zero) { $0 + $1.tokens }
    }

    var reportingTimeZone: TimeZone {
        guard let identifier = queryScope?.timeZone else { return .current }
        return TimeZone(identifier: identifier) ?? .current
    }

    var todayUsage: DailyUsage? {
        todayUsage(relativeTo: Date())
    }

    func todayUsage(relativeTo now: Date) -> DailyUsage? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = reportingTimeZone
        let today = formatter.string(from: now)
        return days.first(where: { $0.period == today })
    }

    var primaryTokens: TokenTotals {
        todayUsage?.tokens ?? .zero
    }

    var primaryEstimatedCost: Double {
        todayUsage?.estimatedCost ?? 0
    }

    init(
        schemaVersion: Int,
        generatedAt: Date,
        pricingUpdatedAt: Date?,
        queryScope: UsageQueryScope? = nil,
        customPricingRevision: String? = nil,
        modelCatalogRevision: String? = nil,
        days: [DailyUsage],
        dailyModels: [DailyModelUsage] = [],
        unattributedUsage: [DailyUnattributedUsage] = [],
        agents: [AgentUsage],
        models: [ModelUsage],
        totalTokens: TokenTotals,
        estimatedCost: Double,
        unknownPricingModels: [String],
        pricingSource: PricingSource = .unknown
    ) {
        self.schemaVersion = schemaVersion
        self.generatedAt = generatedAt
        self.pricingUpdatedAt = pricingUpdatedAt
        self.queryScope = queryScope
        self.customPricingRevision = customPricingRevision
        self.modelCatalogRevision = modelCatalogRevision
        self.days = days
        self.dailyModels = dailyModels
        self.unattributedUsage = unattributedUsage
        self.agents = agents
        self.models = models
        self.totalTokens = totalTokens
        self.estimatedCost = estimatedCost
        self.unknownPricingModels = unknownPricingModels
        self.pricingSource = pricingSource
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, generatedAt, pricingUpdatedAt, queryScope, customPricingRevision, modelCatalogRevision, days, dailyModels, unattributedUsage, agents, models, totalTokens, estimatedCost, unknownPricingModels, pricingSource
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedSchemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        guard (1...Self.currentSchemaVersion).contains(decodedSchemaVersion) else {
            throw DecodingError.dataCorruptedError(
                forKey: .schemaVersion,
                in: container,
                debugDescription: "Snapshot schema version \(decodedSchemaVersion) is newer than supported version \(Self.currentSchemaVersion)."
            )
        }
        // Older snapshots are compatible with the additive pricing-source,
        // query-scope, and custom-pricing revision fields. Treat the decoded
        // result as migrated so the next atomic save writes the current schema.
        schemaVersion = Self.currentSchemaVersion
        generatedAt = try container.decode(Date.self, forKey: .generatedAt)
        pricingUpdatedAt = try container.decodeIfPresent(Date.self, forKey: .pricingUpdatedAt)
        queryScope = try container.decodeIfPresent(UsageQueryScope.self, forKey: .queryScope)
        customPricingRevision = try container.decodeIfPresent(String.self, forKey: .customPricingRevision)
        modelCatalogRevision = try container.decodeIfPresent(String.self, forKey: .modelCatalogRevision)
        days = try container.decodeIfPresent([DailyUsage].self, forKey: .days) ?? []
        dailyModels = try container.decodeIfPresent([DailyModelUsage].self, forKey: .dailyModels) ?? []
        unattributedUsage = try container.decodeIfPresent([DailyUnattributedUsage].self, forKey: .unattributedUsage) ?? []
        agents = try container.decodeIfPresent([AgentUsage].self, forKey: .agents) ?? []
        models = try container.decodeIfPresent([ModelUsage].self, forKey: .models) ?? []
        totalTokens = try container.decodeIfPresent(TokenTotals.self, forKey: .totalTokens) ?? .zero
        estimatedCost = try container.decodeIfPresent(Double.self, forKey: .estimatedCost) ?? 0
        unknownPricingModels = try container.decodeIfPresent([String].self, forKey: .unknownPricingModels) ?? []
        pricingSource = try container.decodeIfPresent(PricingSource.self, forKey: .pricingSource)
            ?? (unknownPricingModels.isEmpty ? .ccusage : .unknown)
    }

    enum ValidationError: LocalizedError, Equatable {
        case invalidSchemaVersion
        case duplicateIdentifiers
        case invalidNumericValue

        var errorDescription: String? {
            switch self {
            case .invalidSchemaVersion: return "Snapshot schema version is invalid."
            case .duplicateIdentifiers: return "Snapshot contains duplicate usage identifiers."
            case .invalidNumericValue: return "Snapshot contains an invalid token or cost value."
            }
        }
    }

    func validate() throws {
        guard (1...Self.currentSchemaVersion).contains(schemaVersion) else {
            throw ValidationError.invalidSchemaVersion
        }

        let dayIDs = days.map(\.id)
        let dailyModelIDs = dailyModels.map(\.id)
        let unattributedIDs = unattributedUsage.map(\.id)
        let agentIDs = agents.map(\.id)
        let modelIDs = models.map(\.id)
        guard Set(dayIDs).count == dayIDs.count,
              Set(dailyModelIDs).count == dailyModelIDs.count,
              Set(unattributedIDs).count == unattributedIDs.count,
              Set(agentIDs).count == agentIDs.count,
              Set(modelIDs).count == modelIDs.count else {
            throw ValidationError.duplicateIdentifiers
        }

        var tokenTotals: [TokenTotals] = [totalTokens]
        tokenTotals.append(contentsOf: days.map(\.tokens))
        tokenTotals.append(contentsOf: dailyModels.map(\.tokens))
        tokenTotals.append(contentsOf: unattributedUsage.map(\.tokens))
        tokenTotals.append(contentsOf: agents.map(\.tokens))
        tokenTotals.append(contentsOf: models.map(\.tokens))
        guard tokenTotals.allSatisfy({
            $0.inputTokens >= 0
                && $0.outputTokens >= 0
                && $0.cacheCreationTokens >= 0
                && $0.cacheReadTokens >= 0
                && $0.hasRepresentableTotal
        }) else { throw ValidationError.invalidNumericValue }

        var costs: [Double] = [estimatedCost]
        costs.append(contentsOf: days.map(\.estimatedCost))
        costs.append(contentsOf: agents.map(\.estimatedCost))
        costs.append(contentsOf: models.map(\.estimatedCost))
        costs.append(contentsOf: dailyModels.map(\.estimatedCost))
        costs.append(contentsOf: unattributedUsage.map(\.estimatedCost))
        guard costs.allSatisfy({ $0.isFinite && $0 >= 0 }) else { throw ValidationError.invalidNumericValue }
    }

    var modelIdentitiesWithUsage: Set<String> {
        Set(models.compactMap { model in
            model.tokens.totalTokens > 0 ? Self.modelIdentity(agent: model.agent, name: model.name) : nil
        })
    }

    var unknownModelIdentities: Set<String> {
        Set(models.compactMap { model in
            guard model.tokens.totalTokens > 0, !model.hasKnownPricing else { return nil }
            return Self.modelIdentity(agent: model.agent, name: model.name)
        })
    }

    /// Recompute the warning from the current model rows instead of trusting
    /// the denormalized persisted list. The list is kept for backwards
    /// compatibility, but a row is the authoritative source after a refresh.
    var liveUnknownPricingModels: [String] {
        let usedModels = models.filter { $0.tokens.totalTokens > 0 }
        guard !usedModels.isEmpty else { return unknownPricingModels }
        return Array(Set(usedModels.compactMap { model in
            guard model.tokens.totalTokens > 0, !model.hasKnownPricing else { return nil }
            return model.name
        })).sorted()
    }

    func addedModelIdentities(comparedTo previous: UsageSnapshot) -> Set<String> {
        guard let queryScope, queryScope == previous.queryScope else { return [] }
        return modelIdentitiesWithUsage.subtracting(previous.modelIdentitiesWithUsage)
    }

    func newlyUnknownModelIdentities(comparedTo previous: UsageSnapshot) -> Set<String> {
        guard let queryScope, queryScope == previous.queryScope else { return [] }
        return unknownModelIdentities.subtracting(previous.unknownModelIdentities)
    }

    static func modelIdentity(agent: String, name: String) -> String {
        "\(normalizeIdentity(agent))::\(normalizeIdentity(name))"
    }

    private static func normalizeIdentity(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

extension UsageSnapshot {
    /// Updates usage while retaining the last trusted cost calculation.
    /// Offline ccusage output can have a different embedded pricing coverage,
    /// so it must not overwrite an online-priced snapshot.
    static func mergingUsage(
        _ candidate: UsageSnapshot,
        preservingPricingFrom previous: UsageSnapshot,
        pricingAssessment: PricingAssessmentContext = .empty
    ) -> UsageSnapshot {
        // A usage refresh may be offline, so the previous pricing is normally
        // the trusted basis. Once the custom table or remote catalog changes,
        // however, every old cost/source/tier belongs to a different basis and
        // must be discarded. Otherwise removing table A can resurrect A's
        // known pricing during the next usage refresh.
        // A different agent filter changes which usage the old costs cover,
        // so they cannot stand in for the candidate's missing prices.
        let pricingBasisMatches = candidate.customPricingRevision == previous.customPricingRevision
            && candidate.modelCatalogRevision == previous.modelCatalogRevision
            && (candidate.queryScope?.excludedAgents ?? []) == (previous.queryScope?.excludedAgents ?? [])
        let catalogGapModelKeys = pricingAssessment.catalogGapModelKeys
        let previousDays = Dictionary(uniqueKeysWithValues: previous.days.map { ($0.period, $0) })
        let previousAgents = Dictionary(uniqueKeysWithValues: previous.agents.map { ($0.name, $0) })
        let previousModels = Dictionary(uniqueKeysWithValues: previous.models.map { ($0.id, $0) })
        let previousDailyModels = Dictionary(uniqueKeysWithValues: previous.dailyModels.map { ($0.id, $0) })

        let dailyModels = candidate.dailyModels.map { model in
            let canPreserveOldPricing = pricingBasisMatches
                || catalogGapModelKeys.contains(PricingModelIdentity.matchingKey(model.name))
            let old = canPreserveOldPricing ? previousDailyModels[model.id] : nil
            let hasKnownPricing = model.hasKnownPricing || old?.hasKnownPricing == true
            let pricingSource: ModelPricingSource
            let pricingProviderIDs: [String]
            let pricingTierThreshold: Int64?
            let pricingBackendThreshold: Int64?
            if model.hasKnownPricing {
                pricingSource = model.pricingSource
                pricingProviderIDs = model.pricingSource == .remote || model.pricingSource == .mixed
                    ? model.pricingProviderIDs
                    : []
                pricingTierThreshold = model.pricingTierThreshold
                pricingBackendThreshold = model.pricingBackendThreshold
            } else if old?.hasKnownPricing == true {
                pricingSource = old?.pricingSource ?? .ccusage
                pricingProviderIDs = old?.pricingSource == .remote || old?.pricingSource == .mixed
                    ? (old?.pricingProviderIDs ?? [])
                    : []
                pricingTierThreshold = old?.pricingTierThreshold
                pricingBackendThreshold = old?.pricingBackendThreshold
            } else {
                pricingSource = .unknown
                pricingProviderIDs = []
                pricingTierThreshold = nil
                pricingBackendThreshold = nil
            }
            return DailyModelUsage(
                period: model.period,
                agent: model.agent,
                name: model.name,
                tokens: model.tokens,
                estimatedCost: model.hasKnownPricing ? model.estimatedCost : (old?.estimatedCost ?? 0),
                hasKnownPricing: hasKnownPricing,
                pricingSource: pricingSource,
                pricingProviderIDs: pricingProviderIDs,
                pricingTierThreshold: pricingTierThreshold,
                pricingBackendThreshold: pricingBackendThreshold
            )
        }

        let dailyModelsByPeriod = Dictionary(grouping: dailyModels, by: \.period)
        let dailyModelsByAgent = Dictionary(grouping: dailyModels, by: \.agent)
        let unattributedByPeriod = Dictionary(grouping: candidate.unattributedUsage, by: \.period)
        let unattributedByAgent = Dictionary(grouping: candidate.unattributedUsage, by: \.agent)
        let unattributedCostByPeriod = unattributedByPeriod.mapValues { items in
            items.reduce(0) { $0 + $1.estimatedCost }
        }
        let unattributedCostByAgent = unattributedByAgent.mapValues { items in
            items.reduce(0) { $0 + $1.estimatedCost }
        }
        let trustedCostByPeriod = dailyModelsByPeriod.mapValues { items in
            items.reduce(0) { $0 + ($1.hasKnownPricing ? $1.estimatedCost : 0) }
        }
        let trustedCostByAgent = dailyModelsByAgent.mapValues { items in
            items.reduce(0) { $0 + ($1.hasKnownPricing ? $1.estimatedCost : 0) }
        }
        let trustedCostByModel = Dictionary(grouping: dailyModels, by: { "\($0.agent)::\($0.name)" }).mapValues { items in
            items.reduce(0) { $0 + ($1.hasKnownPricing ? $1.estimatedCost : 0) }
        }
        let periodHasUnknownPricing = dailyModelsByPeriod.mapValues { items in
            items.contains { !$0.hasKnownPricing && $0.tokens.totalTokens > 0 }
        }
        let agentHasUnknownPricing = dailyModelsByAgent.mapValues { items in
            items.contains { !$0.hasKnownPricing && $0.tokens.totalTokens > 0 }
        }
        let previousPricedIDsByPeriod = Dictionary(
            grouping: pricingBasisMatches ? previous.dailyModels.filter(\.hasKnownPricing) : [],
            by: \.period
        ).mapValues { Set($0.map(\.id)) }
        let candidateIDsByPeriod = dailyModelsByPeriod.mapValues { Set($0.map(\.id)) }
        let periodMissingPreviouslyPricedModel = Dictionary(uniqueKeysWithValues: previousPricedIDsByPeriod.map { period, previousIDs in
            (period, !previousIDs.isSubset(of: candidateIDsByPeriod[period] ?? []))
        })
        let candidatePeriods = Set(candidate.days.map(\.period))
            .union(candidate.dailyModels.map(\.period))
            .union(candidate.unattributedUsage.map(\.period))
        let previousPricedIDsByAgent = Dictionary(
            grouping: pricingBasisMatches
                ? previous.dailyModels.filter { candidatePeriods.contains($0.period) && $0.hasKnownPricing }
                : [],
            by: \.agent
        ).mapValues { Set($0.map(\.id)) }
        let candidateIDsByAgent = dailyModelsByAgent.mapValues { Set($0.map(\.id)) }
        let agentMissingPreviouslyPricedModel = Dictionary(uniqueKeysWithValues: previousPricedIDsByAgent.map { agent, previousIDs in
            (agent, !previousIDs.isSubset(of: candidateIDsByAgent[agent] ?? []))
        })

        let days = candidate.days.map { day in
            let fallback = pricingBasisMatches ? (previousDays[day.period]?.estimatedCost ?? 0) : 0
            let hasBreakdown = dailyModelsByPeriod[day.period]?.isEmpty == false
                || unattributedByPeriod[day.period]?.isEmpty == false
            let hasCompleteBreakdown = hasBreakdown
                && periodHasUnknownPricing[day.period] != true
                && periodMissingPreviouslyPricedModel[day.period] != true
            let mergedCost = (trustedCostByPeriod[day.period] ?? 0) + (unattributedCostByPeriod[day.period] ?? 0)
            let cost = hasCompleteBreakdown
                ? mergedCost
                : (hasBreakdown ? max(mergedCost, fallback) : fallback)
            return DailyUsage(period: day.period, tokens: day.tokens, estimatedCost: cost)
        }

        let agentScopeMatches = candidate.queryScope == previous.queryScope
        let agents = candidate.agents.map { agent in
            let fallback = (pricingBasisMatches && agentScopeMatches)
                ? (previousAgents[agent.name]?.estimatedCost ?? 0)
                : 0
            let hasBreakdown = dailyModelsByAgent[agent.name]?.isEmpty == false
                || unattributedByAgent[agent.name]?.isEmpty == false
            let hasCompleteBreakdown = hasBreakdown
                && agentHasUnknownPricing[agent.name] != true
                && agentMissingPreviouslyPricedModel[agent.name] != true
            let mergedCost = (trustedCostByAgent[agent.name] ?? 0) + (unattributedCostByAgent[agent.name] ?? 0)
            let cost = hasCompleteBreakdown
                ? mergedCost
                : (hasBreakdown ? max(mergedCost, fallback) : fallback)
            return AgentUsage(name: agent.name, tokens: agent.tokens, estimatedCost: cost)
        }

        let models = candidate.models.map { model in
            let key = "\(model.agent)::\(model.name)"
            let modelItems = dailyModels.filter { $0.agent == model.agent && $0.name == model.name }
            let isKnown = !modelItems.isEmpty && modelItems.allSatisfy(\.hasKnownPricing)
            let canPreserveOldPricing = pricingBasisMatches
                || catalogGapModelKeys.contains(PricingModelIdentity.matchingKey(model.name))
            let previousModel = canPreserveOldPricing ? previousModels[key] : nil
            let fallback = previousModel?.estimatedCost ?? 0
            let cost = isKnown ? (trustedCostByModel[key] ?? fallback) : fallback
            let pricingSource: ModelPricingSource
            let pricingProviderIDs: [String]
            let pricingTierThreshold: Int64?
            let pricingBackendThreshold: Int64?
            if isKnown {
                pricingSource = modelItems.first?.pricingSource ?? model.pricingSource
                pricingProviderIDs = pricingSource == .remote || pricingSource == .mixed
                    ? PricingProviderIdentity.normalized(modelItems.flatMap(\.pricingProviderIDs))
                    : []
                pricingTierThreshold = modelItems.compactMap(\.pricingTierThreshold).first
                pricingBackendThreshold = modelItems.compactMap(\.pricingBackendThreshold).first
            } else if previousModel?.hasKnownPricing == true {
                pricingSource = previousModel?.pricingSource ?? .ccusage
                pricingProviderIDs = pricingSource == .remote || pricingSource == .mixed
                    ? (previousModel?.pricingProviderIDs ?? [])
                    : []
                pricingTierThreshold = previousModel?.pricingTierThreshold
                pricingBackendThreshold = previousModel?.pricingBackendThreshold
            } else {
                pricingSource = .unknown
                pricingProviderIDs = []
                pricingTierThreshold = nil
                pricingBackendThreshold = nil
            }
            return ModelUsage(
                agent: model.agent,
                name: model.name,
                tokens: model.tokens,
                estimatedCost: cost,
                hasKnownPricing: isKnown,
                pricingSource: pricingSource,
                pricingProviderIDs: pricingProviderIDs,
                pricingTierThreshold: pricingTierThreshold,
                pricingBackendThreshold: pricingBackendThreshold
            )
        }

        let unknownModels = Set(models.filter { !$0.hasKnownPricing && $0.tokens.totalTokens > 0 }.map(\.name)).sorted()
        let estimatedCost = days.reduce(0) { $0 + $1.estimatedCost }
        let hasFinalModelUsage = models.contains { $0.tokens.totalTokens > 0 }
        let candidateHasUsage = candidate.totalTokens.totalTokens > 0
            || candidate.days.contains { $0.tokens.totalTokens > 0 }
            || candidate.dailyModels.contains { $0.tokens.totalTokens > 0 }
            || candidate.unattributedUsage.contains { $0.tokens.totalTokens > 0 }
            || candidate.models.contains { $0.tokens.totalTokens > 0 }
        let emptyPricingFallback = candidateHasUsage && !hasFinalModelUsage
            ? (pricingBasisMatches ? previous.pricingSource : .unknown)
            : .unknown
        let pricingSource = PricingSourceAggregation.aggregate(
            for: models,
            emptyFallback: emptyPricingFallback
        )

        return UsageSnapshot(
            schemaVersion: max(candidate.schemaVersion, previous.schemaVersion),
            generatedAt: candidate.generatedAt,
            pricingUpdatedAt: previous.pricingUpdatedAt,
            queryScope: candidate.queryScope,
            customPricingRevision: candidate.customPricingRevision,
            modelCatalogRevision: candidate.modelCatalogRevision,
            days: days,
            dailyModels: dailyModels,
            unattributedUsage: candidate.unattributedUsage,
            agents: agents,
            models: models,
            totalTokens: candidate.totalTokens,
            estimatedCost: estimatedCost,
            unknownPricingModels: unknownModels,
            pricingSource: pricingSource
        )
    }
}

enum PricingRefreshPolicy {
    /// Accept a structurally complete report after the active custom pricing
    /// revision changed. The previous snapshot is not a pricing fallback or
    /// comparison baseline; it is used only as a safety reference to prevent
    /// an unpriced zero candidate from erasing a trusted priced result.
    static func acceptsAfterPricingRevisionChange(
        candidate: UsageSnapshot,
        previous: UsageSnapshot? = nil,
        pricingAssessment: PricingAssessmentContext = .empty,
        allowEmptyCandidate: Bool = false
    ) -> Bool {
        guard candidate.hasData || allowEmptyCandidate else { return false }
        guard hasReconciledBreakdown(candidate) else { return false }
        return acceptsSemanticCandidate(
            candidate: candidate,
            previous: previous,
            pricingAssessment: pricingAssessment
        )
    }

    static func accepts(
        candidate: UsageSnapshot,
        previous: UsageSnapshot,
        pricingAssessment: PricingAssessmentContext = .empty,
        allowEmptyCandidate: Bool = false
    ) -> Bool {
        guard candidate.hasData || allowEmptyCandidate else { return false }
        guard hasReconciledBreakdown(candidate) else { return false }
        guard previous.hasData else { return true }

        // A report with token data but no model breakdown cannot be safely
        // compared with the trusted per-model pricing snapshot for the same
        // query scope. Keep the old result even for a manual refresh; a
        // missing breakdown is a malformed or incomplete report, not a
        // legitimate price change. Across a changed query scope (e.g. a new
        // day, lookback, timezone, or agent filter), a reconciled
        // unattributed-only report is valid.
        if candidate.totalTokens.totalTokens > 0,
           candidate.queryScope == previous.queryScope,
           !previous.dailyModels.isEmpty,
           candidate.dailyModels.isEmpty {
            return false
        }

        guard acceptsSemanticCandidate(
            candidate: candidate,
            previous: previous,
            pricingAssessment: pricingAssessment
        ) else { return false }

        // Usage is cumulative for a fixed query scope. A lower token total —
        // either overall or in model-attributed usage — is a strong signal that
        // the report was incomplete or dropped model breakdowns into residual
        // unattributed usage; do not use the old cost-ratio heuristic, because
        // real rates can change by any amount.
        if candidate.hasData,
           candidate.queryScope == previous.queryScope {
            if candidate.totalTokens.totalTokens < previous.totalTokens.totalTokens {
                return false
            }
            if candidate.attributedTokens.totalTokens < previous.attributedTokens.totalTokens {
                return false
            }
        }

        return true
    }

    private static func acceptsSemanticCandidate(
        candidate: UsageSnapshot,
        previous: UsageSnapshot?,
        pricingAssessment: PricingAssessmentContext
    ) -> Bool {
        guard candidate.totalTokens.totalTokens > 0 else { return true }

        guard previous?.estimatedCost ?? 0 > 0,
              candidate.estimatedCost == 0 else { return true }

        // An explicit all-free table and an intentionally partial table are
        // legitimate zero-cost outcomes. A raw zero without custom coverage,
        // or a zero-bearing tier that could not be evaluated safely, is not a
        // valid replacement for a previously trusted priced snapshot.
        let usedModels = candidate.models.filter { $0.tokens.totalTokens > 0 }
        if usedModels.isEmpty, !candidate.unattributedUsage.isEmpty {
            guard let previous else { return true }
            return candidate.queryScope != previous.queryScope
        }
        guard !pricingAssessment.outcomesByModel.isEmpty else {
            // Preserve the conservative legacy behavior for callers that do
            // not have the ephemeral resolver evidence.
            return false
        }
        let hasUnsafeZero = usedModels.contains { model in
            let outcomes = pricingAssessment.outcomes(for: model.name)
            return outcomes.contains(.unpricedZero) || outcomes.contains(.unsupportedCustomZero)
        }
        return !hasUnsafeZero
    }

    fileprivate static func hasReconciledBreakdown(_ snapshot: UsageSnapshot) -> Bool {
        guard snapshot.totalTokens.totalTokens == 0
            || !snapshot.dailyModels.isEmpty
            || !snapshot.unattributedUsage.isEmpty else { return false }

        let dailyModelsByPeriod = Dictionary(grouping: snapshot.dailyModels, by: \.period)
        let unattributedByPeriod = Dictionary(grouping: snapshot.unattributedUsage, by: \.period)
        let dayPeriods = Set(snapshot.days.map(\.period))
        guard Set(dailyModelsByPeriod.keys).isSubset(of: dayPeriods),
              Set(unattributedByPeriod.keys).isSubset(of: dayPeriods) else { return false }

        for day in snapshot.days {
            let modelTokens = (dailyModelsByPeriod[day.period] ?? []).reduce(TokenTotals.zero) { $0 + $1.tokens }
            let unattributedTokens = (unattributedByPeriod[day.period] ?? []).reduce(TokenTotals.zero) { $0 + $1.tokens }
            guard modelTokens + unattributedTokens == day.tokens else { return false }
        }

        if !snapshot.agents.isEmpty {
            let agentNames = Set(snapshot.agents.map(\.name))
            let unattributedAgents = Set(snapshot.unattributedUsage.map(\.agent))
            guard unattributedAgents.isSubset(of: agentNames) else { return false }
        }

        for agent in snapshot.agents {
            let modelTokens = snapshot.dailyModels
                .filter { $0.agent == agent.name }
                .reduce(TokenTotals.zero) { $0 + $1.tokens }
            let unattributedTokens = snapshot.unattributedUsage
                .filter { $0.agent == agent.name }
                .reduce(TokenTotals.zero) { $0 + $1.tokens }
            guard modelTokens + unattributedTokens == agent.tokens else { return false }
        }

        for model in snapshot.models {
            let modelTokens = snapshot.dailyModels
                .filter { $0.agent == model.agent && $0.name == model.name }
                .reduce(TokenTotals.zero) { $0 + $1.tokens }
            guard modelTokens == model.tokens else { return false }
        }

        return true
    }

}

struct CCUsageResponse: Decodable {
    let daily: [CCUsageDailyRow]
    let monthly: [CCUsageMonthlyRow]
    let totals: CCUsageTotals?
    let hasDailySection: Bool

    private enum CodingKeys: String, CodingKey {
        case daily, monthly, totals
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedDaily = try container.decodeIfPresent([CCUsageDailyRow].self, forKey: .daily)
        daily = decodedDaily ?? []
        hasDailySection = decodedDaily != nil
        monthly = try container.decodeIfPresent([CCUsageMonthlyRow].self, forKey: .monthly) ?? []
        totals = try container.decodeIfPresent(CCUsageTotals.self, forKey: .totals)
    }

    init(
        daily: [CCUsageDailyRow],
        monthly: [CCUsageMonthlyRow],
        totals: CCUsageTotals?,
        hasDailySection: Bool
    ) {
        self.daily = daily
        self.monthly = monthly
        self.totals = totals
        self.hasDailySection = hasDailySection
    }

    /// Removes the given agents before any snapshot or budget is built.
    /// Aggregate rows are rebuilt from their remaining per-agent rows, and a
    /// row left with no agents is dropped, so every builder sees the filtered
    /// usage whether it reads the aggregate or the per-agent breakdown.
    func excludingAgents(_ excluded: Set<String>) -> CCUsageResponse {
        guard !excluded.isEmpty else { return self }
        return CCUsageResponse(
            daily: daily.compactMap { row in
                Self.filtered(agent: row.agent, agents: row.agents, excluded: excluded).map { kept in
                    CCUsageDailyRow(
                        agent: row.agent,
                        agents: kept.agents,
                        period: row.period,
                        inputTokens: kept.totals.map(\.inputTokens) ?? row.inputTokens,
                        outputTokens: kept.totals.map(\.outputTokens) ?? row.outputTokens,
                        cacheCreationTokens: kept.totals.map(\.cacheCreationTokens) ?? row.cacheCreationTokens,
                        cacheReadTokens: kept.totals.map(\.cacheReadTokens) ?? row.cacheReadTokens,
                        totalTokens: kept.totals.map(\.totalTokens) ?? row.totalTokens,
                        totalCost: kept.totals.map(\.totalCost) ?? row.totalCost,
                        modelsUsed: kept.totals.map(\.modelsUsed) ?? row.modelsUsed,
                        modelBreakdowns: kept.totals.map(\.modelBreakdowns) ?? row.modelBreakdowns
                    )
                }
            },
            monthly: monthly.compactMap { row in
                Self.filtered(agent: row.agent, agents: row.agents, excluded: excluded).map { kept in
                    CCUsageMonthlyRow(
                        agent: row.agent,
                        agents: kept.agents,
                        period: row.period,
                        inputTokens: kept.totals.map(\.inputTokens) ?? row.inputTokens,
                        outputTokens: kept.totals.map(\.outputTokens) ?? row.outputTokens,
                        cacheCreationTokens: kept.totals.map(\.cacheCreationTokens) ?? row.cacheCreationTokens,
                        cacheReadTokens: kept.totals.map(\.cacheReadTokens) ?? row.cacheReadTokens,
                        totalTokens: kept.totals.map(\.totalTokens) ?? row.totalTokens,
                        totalCost: kept.totals.map(\.totalCost) ?? row.totalCost,
                        modelsUsed: kept.totals.map(\.modelsUsed) ?? row.modelsUsed,
                        modelBreakdowns: kept.totals.map(\.modelBreakdowns) ?? row.modelBreakdowns
                    )
                }
            },
            // The report-wide totals cannot be split by agent; nothing reads them.
            totals: nil,
            hasDailySection: hasDailySection
        )
    }

    private struct FilteredRow {
        let agents: [CCUsageAgentRow]?
        /// Recomputed row totals; nil keeps the row's own values.
        let totals: CCUsageAgentRow?
    }

    private static func filtered(
        agent: String?,
        agents: [CCUsageAgentRow]?,
        excluded: Set<String>
    ) -> FilteredRow? {
        if let agents, !agents.isEmpty {
            let kept = agents.filter { !excluded.contains($0.agent ?? "") }
            guard !kept.isEmpty else { return nil }
            guard kept.count != agents.count else {
                return FilteredRow(agents: agents, totals: nil)
            }
            return FilteredRow(agents: kept, totals: sum(kept))
        }
        if let agent, excluded.contains(agent) {
            return nil
        }
        return FilteredRow(agents: agents, totals: nil)
    }

    private static func sum(_ rows: [CCUsageAgentRow]) -> CCUsageAgentRow {
        func total(_ value: (CCUsageAgentRow) -> Int64?) -> Int64? {
            let values = rows.compactMap(value)
            return values.isEmpty ? nil : values.reduce(0, saturatingAdd)
        }
        let costs = rows.compactMap(\.totalCost)
        let hasModelsUsed = rows.contains { $0.modelsUsed != nil }
        let modelsUsed: [String]? = hasModelsUsed
            ? Array(Set(rows.flatMap { $0.modelsUsed ?? [] })).sorted()
            : nil
        let hasModelBreakdowns = rows.contains { $0.modelBreakdowns != nil }
        let modelBreakdowns: [CCUsageModelRow]? = hasModelBreakdowns
            ? rows.flatMap { $0.modelBreakdowns ?? [] }
            : nil
        return CCUsageAgentRow(
            agent: "all",
            inputTokens: total(\.inputTokens),
            outputTokens: total(\.outputTokens),
            cacheCreationTokens: total(\.cacheCreationTokens),
            cacheReadTokens: total(\.cacheReadTokens),
            totalTokens: total(\.totalTokens),
            totalCost: costs.isEmpty ? nil : costs.reduce(0, +),
            modelsUsed: modelsUsed,
            modelBreakdowns: modelBreakdowns
        )
    }

    private static func saturatingAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : sum
    }
}

struct CCUsageDailyRow: Decodable {
    let agent: String?
    let agents: [CCUsageAgentRow]?
    let period: String?
    let inputTokens: Int64?
    let outputTokens: Int64?
    let cacheCreationTokens: Int64?
    let cacheReadTokens: Int64?
    let totalTokens: Int64?
    let totalCost: Double?
    let modelsUsed: [String]?
    let modelBreakdowns: [CCUsageModelRow]?
}

struct CCUsageMonthlyRow: Decodable {
    let agent: String?
    let agents: [CCUsageAgentRow]?
    let period: String?
    let inputTokens: Int64?
    let outputTokens: Int64?
    let cacheCreationTokens: Int64?
    let cacheReadTokens: Int64?
    let totalTokens: Int64?
    let totalCost: Double?
    let modelsUsed: [String]?
    let modelBreakdowns: [CCUsageModelRow]?
}

struct CCUsageAgentRow: Decodable {
    let agent: String?
    let inputTokens: Int64?
    let outputTokens: Int64?
    let cacheCreationTokens: Int64?
    let cacheReadTokens: Int64?
    let totalTokens: Int64?
    let totalCost: Double?
    let modelsUsed: [String]?
    let modelBreakdowns: [CCUsageModelRow]?
}

struct CCUsageModelRow: Decodable {
    let modelName: String?
    let inputTokens: Int64?
    let outputTokens: Int64?
    let cacheCreationTokens: Int64?
    let cacheReadTokens: Int64?
    let totalTokens: Int64?
    let cost: Double?
}

struct CCUsageTotals: Decodable {
    let inputTokens: Int64?
    let outputTokens: Int64?
    let cacheCreationTokens: Int64?
    let cacheReadTokens: Int64?
    let totalTokens: Int64?
    let totalCost: Double?
}

enum UsageSnapshotBuilder {
    static let unattributedCostEpsilon = 1e-9

    struct UnattributedResidual {
        let tokens: TokenTotals
        let cost: Double

        var isEmpty: Bool {
            tokens.totalTokens == 0 && cost == 0
        }
    }

    /// Extracts model-less usage (tokens and upstream recorded cost) for one
    /// agent row when `modelBreakdowns` is explicitly present, every declared
    /// `modelsUsed` name appears in `modelBreakdowns`, and row totals cover
    /// the model breakdowns component-wise. Returns `nil` when the row lacks a
    /// breakdown section or contradicts its breakdown so reconciliation rejects
    /// malformed reports instead of disguising dropped models as unattributed.
    static func unattributedResidual(
        for agentRow: CCUsageAgentRow,
        fallbackModelsUsed: [String]? = nil
    ) -> UnattributedResidual? {
        guard let modelBreakdowns = agentRow.modelBreakdowns else { return nil }

        let breakdownNames = Set(modelBreakdowns.compactMap { row -> String? in
            guard let name = row.modelName, !name.isEmpty else { return nil }
            return name
        })
        if let modelsUsed = agentRow.modelsUsed ?? fallbackModelsUsed {
            let declaredNames = Set(modelsUsed.filter { !$0.isEmpty })
            guard declaredNames.isSubset(of: breakdownNames) else { return nil }
        }

        let rowTokens = TokenTotals(
            inputTokens: agentRow.inputTokens ?? 0,
            outputTokens: agentRow.outputTokens ?? 0,
            cacheCreationTokens: agentRow.cacheCreationTokens ?? 0,
            cacheReadTokens: agentRow.cacheReadTokens ?? 0
        )
        let attributedTokens = modelBreakdowns.reduce(TokenTotals.zero) { partial, modelRow in
            guard let name = modelRow.modelName, !name.isEmpty else { return partial }
            return partial + TokenTotals(
                inputTokens: modelRow.inputTokens ?? 0,
                outputTokens: modelRow.outputTokens ?? 0,
                cacheCreationTokens: modelRow.cacheCreationTokens ?? 0,
                cacheReadTokens: modelRow.cacheReadTokens ?? 0
            )
        }

        guard rowTokens.inputTokens >= attributedTokens.inputTokens,
              rowTokens.outputTokens >= attributedTokens.outputTokens,
              rowTokens.cacheCreationTokens >= attributedTokens.cacheCreationTokens,
              rowTokens.cacheReadTokens >= attributedTokens.cacheReadTokens else {
            return nil
        }

        let residualTokens = TokenTotals(
            inputTokens: rowTokens.inputTokens - attributedTokens.inputTokens,
            outputTokens: rowTokens.outputTokens - attributedTokens.outputTokens,
            cacheCreationTokens: rowTokens.cacheCreationTokens - attributedTokens.cacheCreationTokens,
            cacheReadTokens: rowTokens.cacheReadTokens - attributedTokens.cacheReadTokens
        )

        let backendAttributedCost = modelBreakdowns.reduce(0.0) { partial, modelRow in
            guard let name = modelRow.modelName, !name.isEmpty else { return partial }
            guard let cost = modelRow.cost, cost.isFinite, cost > 0 else { return partial }
            return partial + cost
        }
        if let explicitTotalCost = agentRow.totalCost, explicitTotalCost.isFinite,
           backendAttributedCost > explicitTotalCost + unattributedCostEpsilon {
            return nil
        }
        let rawRowCost = (agentRow.totalCost?.isFinite == true) ? max(0, agentRow.totalCost ?? 0) : 0
        let rawResidualCost = rawRowCost - backendAttributedCost
        let residualCost = rawResidualCost > unattributedCostEpsilon ? rawResidualCost : 0

        return UnattributedResidual(tokens: residualTokens, cost: residualCost)
    }

    static func make(
        from response: CCUsageResponse,
        pricingUpdatedAt: Date?,
        queryScope: UsageQueryScope? = nil
    ) -> UsageSnapshot {
        var days: [DailyUsage] = []
        var dailyModels: [String: DailyModelUsage] = [:]
        var unattributedUsage: [String: DailyUnattributedUsage] = [:]
        var agents: [String: AgentUsage] = [:]
        var models: [String: ModelUsage] = [:]
        var unknownModels = Set<String>()

        for row in response.daily {
            guard let period = row.period ?? (row.agent == "all" ? "Today" : nil) else { continue }
            let rowTokens = TokenTotals(
                inputTokens: row.inputTokens ?? 0,
                outputTokens: row.outputTokens ?? 0,
                cacheCreationTokens: row.cacheCreationTokens ?? 0,
                cacheReadTokens: row.cacheReadTokens ?? 0
            )
            let agentRows = row.agents ?? [CCUsageAgentRow(
                agent: row.agent,
                inputTokens: row.inputTokens,
                outputTokens: row.outputTokens,
                cacheCreationTokens: row.cacheCreationTokens,
                cacheReadTokens: row.cacheReadTokens,
                totalTokens: row.totalTokens,
                totalCost: row.totalCost,
                modelsUsed: row.modelsUsed,
                modelBreakdowns: row.modelBreakdowns
            )]

            var dayAttributedCost = 0.0
            var dayUnattributedCost = 0.0
            var sawExplicitBreakdown = false

            for agentRow in agentRows {
                let agentName = agentRow.agent ?? row.agent ?? "unknown"
                var agentUsage = agents[agentName] ?? AgentUsage(name: agentName, tokens: .zero, estimatedCost: 0)
                agentUsage.tokens += TokenTotals(
                    inputTokens: agentRow.inputTokens ?? 0,
                    outputTokens: agentRow.outputTokens ?? 0,
                    cacheCreationTokens: agentRow.cacheCreationTokens ?? 0,
                    cacheReadTokens: agentRow.cacheReadTokens ?? 0
                )
                if agentRow.modelBreakdowns != nil {
                    sawExplicitBreakdown = true
                }
                let agentModels = agentRow.modelBreakdowns ?? []
                let agentModelCost = agentModels.compactMap(knownCost).reduce(0, +)
                agentUsage.estimatedCost += agentModelCost
                dayAttributedCost += agentModelCost

                if let residual = unattributedResidual(
                    for: agentRow,
                    fallbackModelsUsed: row.agents == nil ? row.modelsUsed : nil
                ), !residual.isEmpty {
                    agentUsage.estimatedCost += residual.cost
                    dayUnattributedCost += residual.cost
                    let unattributedKey = "\(period)::\(agentName)"
                    var entry = unattributedUsage[unattributedKey] ?? DailyUnattributedUsage(
                        period: period,
                        agent: agentName,
                        tokens: .zero,
                        estimatedCost: 0
                    )
                    entry.tokens += residual.tokens
                    entry.estimatedCost += residual.cost
                    unattributedUsage[unattributedKey] = entry
                }
                agents[agentName] = agentUsage

                for modelRow in agentModels {
                    guard let modelName = modelRow.modelName, !modelName.isEmpty else { continue }
                    let key = "\(agentName)::\(modelName)"
                    var modelUsage = models[key] ?? ModelUsage(
                        agent: agentName,
                        name: modelName,
                        tokens: .zero,
                        estimatedCost: 0,
                        hasKnownPricing: true
                    )
                    let modelTokens = TokenTotals(
                        inputTokens: modelRow.inputTokens ?? 0,
                        outputTokens: modelRow.outputTokens ?? 0,
                        cacheCreationTokens: modelRow.cacheCreationTokens ?? 0,
                        cacheReadTokens: modelRow.cacheReadTokens ?? 0
                    )
                    modelUsage.tokens += modelTokens
                    let rowHasKnownPricing = modelTokens.totalTokens == 0 || knownCost(modelRow) != nil
                    modelUsage.hasKnownPricing = modelUsage.hasKnownPricing && rowHasKnownPricing
                    if let cost = knownCost(modelRow) {
                        modelUsage.estimatedCost += cost
                    }
                    modelUsage.pricingSource = modelUsage.hasKnownPricing ? .ccusage : .unknown
                    modelUsage.pricingTierThreshold = nil
                    models[key] = modelUsage

                    let dailyKey = "\(period)::\(agentName)::\(modelName)"
                    var dailyModel = dailyModels[dailyKey] ?? DailyModelUsage(
                        period: period,
                        agent: agentName,
                        name: modelName,
                        tokens: .zero,
                        estimatedCost: 0,
                        hasKnownPricing: true
                    )
                    dailyModel.tokens += modelTokens
                    dailyModel.hasKnownPricing = dailyModel.hasKnownPricing && rowHasKnownPricing
                    if let cost = knownCost(modelRow) {
                        dailyModel.estimatedCost += cost
                    }
                    dailyModel.pricingSource = dailyModel.hasKnownPricing ? .ccusage : .unknown
                    dailyModel.pricingTierThreshold = nil
                    dailyModels[dailyKey] = dailyModel
                }
            }

            let dayCost = sawExplicitBreakdown
                ? (dayAttributedCost + dayUnattributedCost)
                : max(0, row.totalCost ?? 0)
            days.append(DailyUsage(period: period, tokens: rowTokens, estimatedCost: dayCost))
        }

        let totalTokens = days.reduce(TokenTotals.zero) { $0 + $1.tokens }
        // `days` is the canonical displayed range. It also carries the
        // top-level ccusage cost when a response has no model breakdown, so
        // deriving the total from models would make the budget row disagree
        // with the chart for otherwise valid responses.
        let estimatedCost = days.reduce(0) { $0 + $1.estimatedCost }

        unknownModels = Set(models.values.filter { !$0.hasKnownPricing && $0.tokens.totalTokens > 0 }.map(\.name))

        let pricingSource: PricingSource = unknownModels.isEmpty ? .ccusage : .unknown

        return UsageSnapshot(
            schemaVersion: UsageSnapshot.currentSchemaVersion,
            generatedAt: Date(),
            pricingUpdatedAt: pricingUpdatedAt,
            queryScope: queryScope,
            days: days.sorted { $0.period < $1.period },
            dailyModels: dailyModels.values.sorted { $0.id < $1.id },
            unattributedUsage: unattributedUsage.values.sorted { $0.id < $1.id },
            agents: agents.values.sorted { $0.estimatedCost > $1.estimatedCost },
            models: models.values.sorted { $0.estimatedCost > $1.estimatedCost },
            totalTokens: totalTokens,
            estimatedCost: estimatedCost,
            unknownPricingModels: unknownModels.sorted(),
            pricingSource: pricingSource
        )
    }

    static func makeMonthlyBudget(
        from response: CCUsageResponse,
        month: String,
        pricingUpdatedAt: Date?,
        customPricingRevision: String?,
        realtimeAnchorDay: String? = nil
    ) -> MonthlyBudgetSnapshot {
        let matchingRows = response.monthly.filter { $0.period == month }
        let rows: [CCUsageMonthlyRow]
        if let aggregate = matchingRows.first(where: { $0.agent == "all" }) {
            rows = [aggregate]
        } else {
            rows = matchingRows
        }

        var models: [String: MonthlyBudgetModel] = [:]
        var explicitTotalTokens: Int64?
        var fallbackTotalTokens: Int64 = 0
        var fallbackCost = 0.0
        var unattributedCost = 0.0
        var sawModelBreakdown = false

        for row in rows {
            if let totalTokens = row.totalTokens, totalTokens >= 0 {
                explicitTotalTokens = max(explicitTotalTokens ?? 0, totalTokens)
            }

            let fallbackAgent = CCUsageAgentRow(
                agent: row.agent,
                inputTokens: row.inputTokens,
                outputTokens: row.outputTokens,
                cacheCreationTokens: row.cacheCreationTokens,
                cacheReadTokens: row.cacheReadTokens,
                totalTokens: row.totalTokens,
                totalCost: row.totalCost,
                modelsUsed: row.modelsUsed,
                modelBreakdowns: row.modelBreakdowns
            )
            let agentRows = row.agents?.isEmpty == false ? row.agents! : [fallbackAgent]
            fallbackTotalTokens += agentRows.reduce(0) { partial, agent in
                saturatingAdd(partial, tokenTotal(for: agent))
            }

            let hasExplicitBreakdown = agentRows.contains { $0.modelBreakdowns != nil }
            if !hasExplicitBreakdown {
                fallbackCost += max(0, row.totalCost ?? 0)
                continue
            }

            sawModelBreakdown = true
            for agent in agentRows {
                if let residual = unattributedResidual(
                    for: agent,
                    fallbackModelsUsed: row.agents?.isEmpty == false ? nil : row.modelsUsed
                ) {
                    unattributedCost += residual.cost
                }
            }

            let modelRows = agentRows.flatMap { agent in
                (agent.modelBreakdowns ?? []).map { (agent: agent.agent ?? row.agent ?? "unknown", model: $0) }
            }

            for (agentName, modelRow) in modelRows {
                guard let modelName = modelRow.modelName, !modelName.isEmpty else { continue }
                let key = "\(agentName)::\(modelName)"
                var model = models[key] ?? MonthlyBudgetModel(
                    agent: agentName,
                    name: modelName,
                    tokens: .zero,
                    estimatedCost: 0,
                    hasKnownPricing: true
                )
                let modelTokens = TokenTotals(
                    inputTokens: modelRow.inputTokens ?? 0,
                    outputTokens: modelRow.outputTokens ?? 0,
                    cacheCreationTokens: modelRow.cacheCreationTokens ?? 0,
                    cacheReadTokens: modelRow.cacheReadTokens ?? 0
                )
                model.tokens += modelTokens
                let known = modelTokens.totalTokens == 0 || knownCost(modelRow) != nil
                model.hasKnownPricing = model.hasKnownPricing && known
                if let cost = knownCost(modelRow) {
                    model.estimatedCost += cost
                }
                models[key] = model
            }
        }

        let sortedModels = models.values.sorted { $0.id < $1.id }
        let estimatedCost = sawModelBreakdown
            ? (sortedModels.reduce(0) { $0 + $1.estimatedCost } + unattributedCost)
            : fallbackCost
        let totalTokens = explicitTotalTokens ?? max(
            fallbackTotalTokens,
            sortedModels.reduce(0) { saturatingAdd($0, $1.tokens.totalTokens) }
        )
        let unknownModels = sortedModels
            .filter { !$0.hasKnownPricing && $0.tokens.totalTokens > 0 }
            .map(\.name)

        let realtimeAnchorTodayCost: Double?
        if response.hasDailySection,
           let realtimeAnchorDay,
           MonthlyBudgetSnapshot.isValidDay(realtimeAnchorDay),
           realtimeAnchorDay.hasPrefix(month + "-"),
           response.daily.contains(where: { $0.period == realtimeAnchorDay }) {
            // An empty daily array is not evidence that today's usage is zero:
            // the section may be partial or omitted by an older ccusage build.
            // Require an explicit row before enabling the projection path.
            let dailyCost = dailyCost(for: realtimeAnchorDay, in: response.daily)
            realtimeAnchorTodayCost = dailyCost <= estimatedCost ? dailyCost : nil
        } else {
            realtimeAnchorTodayCost = nil
        }
        let validRealtimeAnchorDay = realtimeAnchorTodayCost == nil ? nil : realtimeAnchorDay

        return MonthlyBudgetSnapshot(
            month: month,
            generatedAt: Date(),
            pricingUpdatedAt: pricingUpdatedAt,
            customPricingRevision: customPricingRevision,
            models: sortedModels,
            totalTokens: totalTokens,
            estimatedCost: estimatedCost,
            unknownPricingModels: Array(Set(unknownModels)).sorted(),
            realtimeAnchorDay: validRealtimeAnchorDay,
            realtimeAnchorTodayCost: realtimeAnchorTodayCost
        )
    }

    private static func dailyCost(for period: String, in rows: [CCUsageDailyRow]) -> Double {
        let matchingRows = rows.filter { $0.period == period }
        guard !matchingRows.isEmpty else { return 0 }

        let rowsToAggregate: [CCUsageDailyRow]
        if let aggregate = matchingRows.first(where: { $0.agent == "all" }) {
            rowsToAggregate = [aggregate]
        } else {
            rowsToAggregate = matchingRows
        }

        return rowsToAggregate.reduce(0) { partial, row in
            let fallbackAgent = CCUsageAgentRow(
                agent: row.agent,
                inputTokens: row.inputTokens,
                outputTokens: row.outputTokens,
                cacheCreationTokens: row.cacheCreationTokens,
                cacheReadTokens: row.cacheReadTokens,
                totalTokens: row.totalTokens,
                totalCost: row.totalCost,
                modelsUsed: row.modelsUsed,
                modelBreakdowns: row.modelBreakdowns
            )
            let agentRows = row.agents?.isEmpty == false ? row.agents! : [fallbackAgent]
            guard agentRows.contains(where: { $0.modelBreakdowns != nil }) else {
                return partial + max(0, row.totalCost ?? 0)
            }
            let rowModels = agentRows.flatMap { $0.modelBreakdowns ?? [] }
            let knownRowCost = rowModels.compactMap(knownCost).reduce(0, +)
            let unattributedCost = agentRows.reduce(0.0) { acc, agentRow in
                let residual = unattributedResidual(
                    for: agentRow,
                    fallbackModelsUsed: row.agents?.isEmpty == false ? nil : row.modelsUsed
                )
                return acc + (residual?.cost ?? 0)
            }
            return partial + knownRowCost + unattributedCost
        }
    }

    private static func knownCost(_ row: CCUsageModelRow) -> Double? {
        guard let name = row.modelName, !name.isEmpty else { return nil }
        guard let cost = row.cost, cost.isFinite, cost > 0 else { return nil }
        return cost
    }

    private static func tokenTotal(for row: CCUsageAgentRow) -> Int64 {
        if let totalTokens = row.totalTokens, totalTokens >= 0 {
            return totalTokens
        }
        return TokenTotals(
            inputTokens: row.inputTokens ?? 0,
            outputTokens: row.outputTokens ?? 0,
            cacheCreationTokens: row.cacheCreationTokens ?? 0,
            cacheReadTokens: row.cacheReadTokens ?? 0
        ).totalTokens
    }

    private static func saturatingAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : sum
    }
}
