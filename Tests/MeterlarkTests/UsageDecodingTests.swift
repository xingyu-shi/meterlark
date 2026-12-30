import XCTest
@testable import MeterlarkApp

final class UsageDecodingTests: XCTestCase {
    func testMonthlyBudgetBuilderAggregatesNestedAgentsAndUnknownPricing() throws {
        let response = try JSONDecoder().decode(CCUsageResponse.self, from: Data("""
        {
          "monthly": [{
            "agent": "all",
            "agents": [
              {
                "agent": "codex",
                "inputTokens": 100,
                "outputTokens": 20,
                "modelBreakdowns": [{"modelName": "model-a", "inputTokens": 100, "outputTokens": 20, "cost": 1.25}]
              },
              {
                "agent": "claude",
                "inputTokens": 40,
                "outputTokens": 10,
                "modelBreakdowns": [
                  {"modelName": "model-b", "inputTokens": 40, "outputTokens": 10, "cost": 2.75},
                  {"modelName": "unknown-model", "inputTokens": 5, "cost": 0}
                ]
              }
            ],
            "period": "2026-08",
            "totalTokens": 175,
            "totalCost": 4.0
          }]
        }
        """.utf8))

        let snapshot = UsageSnapshotBuilder.makeMonthlyBudget(
            from: response,
            month: "2026-08",
            pricingUpdatedAt: nil,
            customPricingRevision: nil
        )

        XCTAssertEqual(snapshot.totalTokens, 175)
        XCTAssertEqual(snapshot.estimatedCost, 4, accuracy: 0.0001)
        XCTAssertEqual(snapshot.models.count, 3)
        XCTAssertEqual(snapshot.unknownPricingModels, ["unknown-model"])
    }

    func testMonthlyBudgetBuilderUsesTopLevelCostWithoutBreakdown() throws {
        let response = try JSONDecoder().decode(CCUsageResponse.self, from: Data("""
        {"monthly":[{"agent":"all","period":"2026-08","totalTokens":100,"totalCost":3.5}]}
        """.utf8))

        let snapshot = UsageSnapshotBuilder.makeMonthlyBudget(
            from: response,
            month: "2026-08",
            pricingUpdatedAt: nil,
            customPricingRevision: nil
        )

        XCTAssertEqual(snapshot.totalTokens, 100)
        XCTAssertEqual(snapshot.estimatedCost, 3.5, accuracy: 0.0001)
        XCTAssertTrue(snapshot.models.isEmpty)
    }

    func testUsageBuilderKeepsTopLevelDailyCostWithoutBreakdown() throws {
        let response = try JSONDecoder().decode(CCUsageResponse.self, from: Data("""
        {"daily":[{"agent":"all","period":"2026-08-18","totalTokens":100,"totalCost":3.5}]}
        """.utf8))

        let snapshot = UsageSnapshotBuilder.make(
            from: response,
            pricingUpdatedAt: nil,
            queryScope: UsageQueryScope(
                since: "2026-08-01",
                until: "2026-08-18",
                timeZone: TimeZone.current.identifier,
                lookbackDays: MonitorSettings.calendarMonthLookback
            )
        )

        XCTAssertEqual(snapshot.days.first?.estimatedCost ?? -1, 3.5, accuracy: 0.0001)
        XCTAssertEqual(snapshot.estimatedCost, 3.5, accuracy: 0.0001)
    }

    func testMonthlyBudgetBuilderUsesDailySectionForRealtimeAnchor() throws {
        let response = try JSONDecoder().decode(CCUsageResponse.self, from: Data("""
        {
          "daily": [
            {"agent":"all","period":"2026-08-18","totalTokens":40,"totalCost":5.25}
          ],
          "monthly": [
            {"agent":"all","period":"2026-08","totalTokens":100,"totalCost":12.5}
          ]
        }
        """.utf8))

        let snapshot = UsageSnapshotBuilder.makeMonthlyBudget(
            from: response,
            month: "2026-08",
            pricingUpdatedAt: nil,
            customPricingRevision: nil,
            realtimeAnchorDay: "2026-08-18"
        )

        XCTAssertEqual(snapshot.realtimeAnchorDay, "2026-08-18")
        XCTAssertEqual(snapshot.realtimeAnchorTodayCost ?? -1, 5.25, accuracy: 0.0001)
        XCTAssertTrue(snapshot.hasRealtimeProjection)
    }

    func testMonthlyBudgetBuilderDoesNotInventAnchorWithoutDailySection() throws {
        let response = try JSONDecoder().decode(CCUsageResponse.self, from: Data("""
        {"monthly":[{"agent":"all","period":"2026-08","totalTokens":100,"totalCost":12.5}]}
        """.utf8))

        let snapshot = UsageSnapshotBuilder.makeMonthlyBudget(
            from: response,
            month: "2026-08",
            pricingUpdatedAt: nil,
            customPricingRevision: nil,
            realtimeAnchorDay: "2026-08-18"
        )

        XCTAssertFalse(snapshot.hasRealtimeProjection)
        XCTAssertNil(snapshot.realtimeAnchorDay)
        XCTAssertNil(snapshot.realtimeAnchorTodayCost)
    }

    func testMonthlyBudgetBuilderDoesNotTreatMissingTodayRowAsZeroAnchor() throws {
        let response = try JSONDecoder().decode(CCUsageResponse.self, from: Data("""
        {
          "daily": [
            {"agent":"all","period":"2026-08-17","totalTokens":40,"totalCost":5.25}
          ],
          "monthly": [
            {"agent":"all","period":"2026-08","totalTokens":100,"totalCost":12.5}
          ]
        }
        """.utf8))

        let snapshot = UsageSnapshotBuilder.makeMonthlyBudget(
            from: response,
            month: "2026-08",
            pricingUpdatedAt: nil,
            customPricingRevision: nil,
            realtimeAnchorDay: "2026-08-18"
        )

        XCTAssertFalse(snapshot.hasRealtimeProjection)
        XCTAssertNil(snapshot.realtimeAnchorDay)
        XCTAssertNil(snapshot.realtimeAnchorTodayCost)
    }

    func testCurrentCalendarMonthStartsOnTheFirstDayOfTheMonth() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 2, day: 28, hour: 18, minute: 45))!

        let start = CCUsageRunner.startDate(
            for: MonitorSettings.calendarMonthLookback,
            now: now,
            calendar: calendar
        )

        XCTAssertEqual(calendar.dateComponents([.year, .month, .day], from: start).year, 2026)
        XCTAssertEqual(calendar.dateComponents([.year, .month, .day], from: start).month, 2)
        XCTAssertEqual(calendar.dateComponents([.year, .month, .day], from: start).day, 1)
    }

    func testTodayLookbackStartsAtTodayAndEndsAtToday() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Toronto")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 8, day: 17, hour: 0, minute: 5))!

        let scope = CCUsageRunner.queryScope(for: 1, now: now, calendar: calendar)

        XCTAssertEqual(scope.since, "2026-08-17")
        XCTAssertEqual(scope.until, "2026-08-17")
        XCTAssertEqual(scope.timeZone, "America/Toronto")
    }

    func testTodayScopeHandlesTheSpringForwardDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Toronto")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12))!

        let scope = CCUsageRunner.queryScope(for: 1, now: now, calendar: calendar)

        XCTAssertEqual(scope.since, "2026-03-08")
        XCTAssertEqual(scope.until, "2026-03-08")
        XCTAssertEqual(calendar.dateComponents([.hour], from: CCUsageRunner.startDate(for: 1, now: now, calendar: calendar)).hour, 0)
    }

    func testPricingPolicyAllowsKnownCostAlongsideUnknownModel() {
        let previous = makeSnapshot(cost: 100, periods: ["2026-08-01", "2026-08-06"])
        let candidate = makeSnapshot(
            cost: 0.26,
            periods: ["2026-08-01", "2026-08-06"],
            unknownPricingModels: ["new-model"]
        )

        XCTAssertTrue(PricingRefreshPolicy.accepts(candidate: candidate, previous: previous))
    }

    func testPricingPolicyAllowsDifferentLookbackRange() {
        let previous = makeSnapshot(cost: 100, periods: ["2026-08-01", "2026-08-06"])
        let candidate = makeSnapshot(cost: 50.26, periods: ["2026-08-06", "2026-08-07"])

        XCTAssertTrue(PricingRefreshPolicy.accepts(candidate: candidate, previous: previous))
    }

    func testPricingPolicyRejectsIncompleteLowerCostReport() {
        let previous = UsageSnapshot(
            schemaVersion: 2,
            generatedAt: Date(),
            pricingUpdatedAt: Date(),
            days: [
                DailyUsage(period: "2026-08-01", tokens: TokenTotals(inputTokens: 10), estimatedCost: 100),
                DailyUsage(period: "2026-08-06", tokens: TokenTotals(inputTokens: 10), estimatedCost: 100)
            ],
            agents: [], models: [], totalTokens: TokenTotals(inputTokens: 20), estimatedCost: 200, unknownPricingModels: []
        )
        let candidate = UsageSnapshot(
            schemaVersion: 2,
            generatedAt: Date(),
            pricingUpdatedAt: Date(),
            days: [
                DailyUsage(period: "2026-08-06", tokens: TokenTotals(inputTokens: 20), estimatedCost: 0.26),
                DailyUsage(period: "2026-08-07", tokens: TokenTotals(inputTokens: 10), estimatedCost: 0.10)
            ],
            agents: [], models: [], totalTokens: TokenTotals(inputTokens: 30), estimatedCost: 0.36, unknownPricingModels: ["new-model"]
        )

        XCTAssertFalse(PricingRefreshPolicy.accepts(candidate: candidate, previous: previous))
    }

    func testPricingPolicyAllowsCompleteModelRename() {
        let previous = makePricedSnapshot(
            periods: ["2026-08-06"],
            modelCost: 100,
            modelName: "gpt-5.6-luna"
        )
        let replacement = ModelUsage(
            agent: "codex",
            name: "gpt-5.6-terra",
            tokens: TokenTotals(inputTokens: 10),
            estimatedCost: 100,
            hasKnownPricing: true
        )
        let candidate = UsageSnapshot(
            schemaVersion: 2,
            generatedAt: Date(),
            pricingUpdatedAt: Date(),
            days: [DailyUsage(period: "2026-08-06", tokens: TokenTotals(inputTokens: 10), estimatedCost: 100)],
            dailyModels: [DailyModelUsage(
                period: "2026-08-06",
                agent: replacement.agent,
                name: replacement.name,
                tokens: replacement.tokens,
                estimatedCost: replacement.estimatedCost,
                hasKnownPricing: true
            )],
            agents: [],
            models: [replacement],
            totalTokens: TokenTotals(inputTokens: 10),
            estimatedCost: 100,
            unknownPricingModels: []
        )

        XCTAssertTrue(PricingRefreshPolicy.accepts(candidate: candidate, previous: previous), "a complete model rename is a valid pricing result")
    }

    func testPricingPolicyRejectsTokenRegressionForAutomaticRefresh() {
        let previous = makePricedSnapshot(
            periods: ["2026-08-06"],
            modelCost: 100,
            modelName: "gpt-5.6-luna"
        )
        let candidateModel = DailyModelUsage(
            period: "2026-08-06",
            agent: "codex",
            name: "gpt-5.6-luna",
            tokens: TokenTotals(inputTokens: 5),
            estimatedCost: 1,
            hasKnownPricing: true
        )
        let candidate = UsageSnapshot(
            schemaVersion: UsageSnapshot.currentSchemaVersion,
            generatedAt: Date(),
            pricingUpdatedAt: Date(),
            queryScope: previous.queryScope,
            days: [DailyUsage(period: "2026-08-06", tokens: candidateModel.tokens, estimatedCost: 1)],
            dailyModels: [candidateModel],
            agents: [],
            models: [ModelUsage(agent: candidateModel.agent, name: candidateModel.name, tokens: candidateModel.tokens, estimatedCost: 1, hasKnownPricing: true)],
            totalTokens: candidateModel.tokens,
            estimatedCost: 1,
            unknownPricingModels: []
        )

        XCTAssertFalse(PricingRefreshPolicy.accepts(candidate: candidate, previous: previous))
    }

    func testPricingPolicyAllowsACompleteLargePriceDrop() {
        let previous = makeSnapshot(cost: 100, periods: ["2026-08-01", "2026-08-06"])
        let candidate = makeSnapshot(cost: 1, periods: ["2026-08-01", "2026-08-06"])

        XCTAssertTrue(PricingRefreshPolicy.accepts(candidate: candidate, previous: previous))
    }

    func testChangedPricingRevisionAcceptsCurrentBaselineWithoutOldCustomCost() {
        let tokens = TokenTotals(inputTokens: 10)
        let oldModel = ModelUsage(
            agent: "codex",
            name: "removed-model",
            tokens: tokens,
            estimatedCost: 100,
            hasKnownPricing: true
        )
        let previous = UsageSnapshot(
            schemaVersion: UsageSnapshot.currentSchemaVersion,
            generatedAt: Date(),
            pricingUpdatedAt: Date(),
            customPricingRevision: "old-pricing",
            days: [DailyUsage(period: "2026-08-17", tokens: tokens, estimatedCost: 100)],
            dailyModels: [DailyModelUsage(
                period: "2026-08-17",
                agent: oldModel.agent,
                name: oldModel.name,
                tokens: tokens,
                estimatedCost: 100,
                hasKnownPricing: true
            )],
            agents: [AgentUsage(name: oldModel.agent, tokens: tokens, estimatedCost: 100)],
            models: [oldModel],
            totalTokens: tokens,
            estimatedCost: 100,
            unknownPricingModels: [],
            pricingSource: .custom
        )
        let currentBaseline = UsageSnapshot(
            schemaVersion: UsageSnapshot.currentSchemaVersion,
            generatedAt: Date(),
            pricingUpdatedAt: nil,
            customPricingRevision: nil,
            days: [DailyUsage(period: "2026-08-17", tokens: tokens, estimatedCost: 0)],
            dailyModels: [DailyModelUsage(
                period: "2026-08-17",
                agent: oldModel.agent,
                name: oldModel.name,
                tokens: tokens,
                estimatedCost: 0,
                hasKnownPricing: false
            )],
            agents: [AgentUsage(name: oldModel.agent, tokens: tokens, estimatedCost: 0)],
            models: [ModelUsage(
                agent: oldModel.agent,
                name: oldModel.name,
                tokens: tokens,
                estimatedCost: 0,
                hasKnownPricing: false
            )],
            totalTokens: tokens,
            estimatedCost: 0,
            unknownPricingModels: [oldModel.name],
            pricingSource: .unknown
        )

        XCTAssertFalse(PricingRefreshPolicy.accepts(candidate: currentBaseline, previous: previous))
        XCTAssertTrue(PricingRefreshPolicy.acceptsAfterPricingRevisionChange(candidate: currentBaseline))
        XCTAssertEqual(currentBaseline.estimatedCost, 0, accuracy: 0.0001)
        XCTAssertTrue(currentBaseline.unknownPricingModels.contains(oldModel.name))
    }

    func testSameScopeDetectsNewUnknownModelButDifferentScopeDoesNot() {
        let scope = UsageQueryScope(since: "2026-08-01", until: "2026-08-17", timeZone: "America/Toronto", lookbackDays: 30)
        let oldModel = ModelUsage(agent: "codex", name: "old-model", tokens: TokenTotals(inputTokens: 10), estimatedCost: 1, hasKnownPricing: true)
        let newModel = ModelUsage(agent: "codex", name: "new-model", tokens: TokenTotals(inputTokens: 10), estimatedCost: 0, hasKnownPricing: false)
        let previous = UsageSnapshot(
            schemaVersion: UsageSnapshot.currentSchemaVersion,
            generatedAt: Date(),
            pricingUpdatedAt: Date(),
            queryScope: scope,
            days: [],
            agents: [],
            models: [oldModel],
            totalTokens: oldModel.tokens,
            estimatedCost: 1,
            unknownPricingModels: []
        )
        let candidate = UsageSnapshot(
            schemaVersion: UsageSnapshot.currentSchemaVersion,
            generatedAt: Date(),
            pricingUpdatedAt: Date(),
            queryScope: scope,
            days: [],
            agents: [],
            models: [oldModel, newModel],
            totalTokens: previous.totalTokens + newModel.tokens,
            estimatedCost: 1,
            unknownPricingModels: [newModel.name]
        )

        XCTAssertEqual(candidate.addedModelIdentities(comparedTo: previous), ["codex::new-model"])
        XCTAssertEqual(candidate.newlyUnknownModelIdentities(comparedTo: previous), ["codex::new-model"])

        let differentScope = UsageSnapshot(
            schemaVersion: candidate.schemaVersion,
            generatedAt: candidate.generatedAt,
            pricingUpdatedAt: candidate.pricingUpdatedAt,
            queryScope: UsageQueryScope(since: "2026-08-17", until: "2026-08-17", timeZone: "America/Toronto", lookbackDays: 1),
            days: candidate.days,
            agents: candidate.agents,
            models: candidate.models,
            totalTokens: candidate.totalTokens,
            estimatedCost: candidate.estimatedCost,
            unknownPricingModels: candidate.unknownPricingModels
        )
        XCTAssertTrue(differentScope.addedModelIdentities(comparedTo: previous).isEmpty)
    }

    func testPricingPolicyAllowsShorterLookbackToOmitOlderModels() {
        let previous = makePricedSnapshot(
            periods: ["2026-08-01", "2026-08-06"],
            modelCost: 100,
            modelName: "older-model"
        )
        let candidateModel = DailyModelUsage(
            period: "2026-08-06",
            agent: "codex",
            name: "current-model",
            tokens: TokenTotals(inputTokens: 10),
            estimatedCost: 100,
            hasKnownPricing: true
        )
        let candidate = UsageSnapshot(
            schemaVersion: 2,
            generatedAt: Date(),
            pricingUpdatedAt: Date(),
            days: [DailyUsage(period: "2026-08-06", tokens: candidateModel.tokens, estimatedCost: 100)],
            dailyModels: [candidateModel],
            agents: [],
            models: [ModelUsage(
                agent: candidateModel.agent,
                name: candidateModel.name,
                tokens: candidateModel.tokens,
                estimatedCost: candidateModel.estimatedCost,
                hasKnownPricing: true
            )],
            totalTokens: candidateModel.tokens,
            estimatedCost: 100,
            unknownPricingModels: []
        )

        XCTAssertTrue(PricingRefreshPolicy.accepts(candidate: candidate, previous: previous))
    }

    func testOfflineUsageMergeUsesCurrentKnownCost() {
        let previous = makePricedSnapshot(
            periods: ["2026-08-06"],
            modelCost: 100,
            modelName: "gpt-5.6-luna"
        )
        let candidate = makePricedSnapshot(
            periods: ["2026-08-06"],
            modelCost: 0.26,
            modelName: "gpt-5.6-luna"
        )

        let merged = UsageSnapshot.mergingUsage(candidate, preservingPricingFrom: previous)

        XCTAssertEqual(merged.estimatedCost, 0.26, accuracy: 0.0001)
        XCTAssertEqual(merged.models.first?.estimatedCost ?? 0, 0.26, accuracy: 0.0001)
        XCTAssertEqual(merged.pricingUpdatedAt, previous.pricingUpdatedAt)
    }

    func testOfflineUsageMergeFallsBackPerDayWhenBreakdownIsMissing() {
        let previous = makePricedSnapshot(
            periods: ["2026-08-01", "2026-08-06"],
            modelCost: 100,
            modelName: "gpt-5.6-luna"
        )
        let candidate = UsageSnapshot(
            schemaVersion: 2,
            generatedAt: Date(),
            pricingUpdatedAt: nil,
            days: [
                DailyUsage(period: "2026-08-01", tokens: TokenTotals(inputTokens: 20), estimatedCost: 0),
                DailyUsage(period: "2026-08-06", tokens: TokenTotals(inputTokens: 30), estimatedCost: 0)
            ],
            dailyModels: [],
            agents: [],
            models: [],
            totalTokens: TokenTotals(inputTokens: 50),
            estimatedCost: 0,
            unknownPricingModels: []
        )

        let merged = UsageSnapshot.mergingUsage(candidate, preservingPricingFrom: previous)

        XCTAssertEqual(merged.days.map(\.estimatedCost), [100, 100])
    }

    func testOfflineUsageMergePreservesPriorDayWhenBreakdownIsPartial() {
        let previous = makePricedSnapshot(
            periods: ["2026-08-06"],
            modelCost: 100,
            modelName: "gpt-5.6-luna"
        )
        let candidateModel = DailyModelUsage(
            period: "2026-08-06",
            agent: "codex",
            name: "new-unknown-model",
            tokens: TokenTotals(inputTokens: 20),
            estimatedCost: 0,
            hasKnownPricing: false
        )
        let candidate = UsageSnapshot(
            schemaVersion: 2,
            generatedAt: Date(),
            pricingUpdatedAt: nil,
            days: [DailyUsage(period: "2026-08-06", tokens: TokenTotals(inputTokens: 30), estimatedCost: 0)],
            dailyModels: [candidateModel],
            agents: [AgentUsage(name: "codex", tokens: candidateModel.tokens, estimatedCost: 0)],
            models: [ModelUsage(
                agent: candidateModel.agent,
                name: candidateModel.name,
                tokens: candidateModel.tokens,
                estimatedCost: 0,
                hasKnownPricing: false
            )],
            totalTokens: candidateModel.tokens,
            estimatedCost: 0,
            unknownPricingModels: [candidateModel.name]
        )

        let merged = UsageSnapshot.mergingUsage(candidate, preservingPricingFrom: previous)

        XCTAssertEqual(merged.days.first?.estimatedCost ?? -1, 100, accuracy: 0.0001)
        XCTAssertEqual(merged.estimatedCost, 100, accuracy: 0.0001)
    }

    func testOfflineUsageMergeDoesNotUseOlderRangeForCurrentAgentCost() {
        let oldTokens = TokenTotals(inputTokens: 10)
        let currentTokens = TokenTotals(inputTokens: 10)
        let oldModel = DailyModelUsage(period: "2026-08-01", agent: "codex", name: "old-model", tokens: oldTokens, estimatedCost: 100, hasKnownPricing: true)
        let currentModel = DailyModelUsage(period: "2026-08-06", agent: "codex", name: "current-model", tokens: currentTokens, estimatedCost: 50, hasKnownPricing: true)
        let previous = UsageSnapshot(
            schemaVersion: UsageSnapshot.currentSchemaVersion,
            generatedAt: Date(),
            pricingUpdatedAt: Date(),
            queryScope: UsageQueryScope(since: "2026-08-01", until: "2026-08-06", timeZone: "America/Toronto", lookbackDays: 6),
            days: [
                DailyUsage(period: oldModel.period, tokens: oldTokens, estimatedCost: 100),
                DailyUsage(period: currentModel.period, tokens: currentTokens, estimatedCost: 50)
            ],
            dailyModels: [oldModel, currentModel],
            agents: [AgentUsage(name: "codex", tokens: oldTokens + currentTokens, estimatedCost: 150)],
            models: [
                ModelUsage(agent: "codex", name: oldModel.name, tokens: oldTokens, estimatedCost: 100, hasKnownPricing: true),
                ModelUsage(agent: "codex", name: currentModel.name, tokens: currentTokens, estimatedCost: 50, hasKnownPricing: true)
            ],
            totalTokens: oldTokens + currentTokens,
            estimatedCost: 150,
            unknownPricingModels: []
        )
        let candidateModel = DailyModelUsage(period: currentModel.period, agent: "codex", name: currentModel.name, tokens: currentTokens, estimatedCost: 0, hasKnownPricing: false)
        let candidate = UsageSnapshot(
            schemaVersion: UsageSnapshot.currentSchemaVersion,
            generatedAt: Date(),
            pricingUpdatedAt: nil,
            queryScope: UsageQueryScope(since: "2026-08-06", until: "2026-08-06", timeZone: "America/Toronto", lookbackDays: 1),
            days: [DailyUsage(period: currentModel.period, tokens: currentTokens, estimatedCost: 0)],
            dailyModels: [candidateModel],
            agents: [AgentUsage(name: "codex", tokens: currentTokens, estimatedCost: 0)],
            models: [ModelUsage(agent: "codex", name: currentModel.name, tokens: currentTokens, estimatedCost: 0, hasKnownPricing: false)],
            totalTokens: currentTokens,
            estimatedCost: 0,
            unknownPricingModels: [currentModel.name]
        )

        let merged = UsageSnapshot.mergingUsage(candidate, preservingPricingFrom: previous)

        XCTAssertEqual(merged.agents.first?.estimatedCost ?? -1, 50, accuracy: 0.0001)
        XCTAssertEqual(merged.days.first?.estimatedCost ?? -1, 50, accuracy: 0.0001)
    }

    func testOfflineUsageMergeKeepsKnownDayAndAgentCostAlongsideUnknownModel() {
        let today = DateFormatter.isoDate.string(from: Date())
        let scope = UsageQueryScope(since: today, until: today, timeZone: TimeZone.current.identifier, lookbackDays: 1)
        let unknownTokens = TokenTotals(inputTokens: 100)
        let pricedTokens = TokenTotals(inputTokens: 50)
        let residualTokens = TokenTotals(inputTokens: 10)
        let totalTokens = unknownTokens + pricedTokens + residualTokens

        let unknownModel = DailyModelUsage(
            period: today, agent: "pi", name: "unpriced-model",
            tokens: unknownTokens, estimatedCost: 0, hasKnownPricing: false
        )
        let pricedModel = DailyModelUsage(
            period: today, agent: "pi", name: "priced-model",
            tokens: pricedTokens, estimatedCost: 58.82, hasKnownPricing: true
        )
        let residual = DailyUnattributedUsage(
            period: today, agent: "pi", tokens: residualTokens, estimatedCost: 7.38
        )
        let candidate = UsageSnapshot(
            schemaVersion: UsageSnapshot.currentSchemaVersion,
            generatedAt: Date(),
            pricingUpdatedAt: nil,
            queryScope: scope,
            days: [DailyUsage(period: today, tokens: totalTokens, estimatedCost: 66.20)],
            dailyModels: [unknownModel, pricedModel],
            unattributedUsage: [residual],
            agents: [AgentUsage(name: "pi", tokens: totalTokens, estimatedCost: 66.20)],
            models: [
                ModelUsage(agent: "pi", name: "unpriced-model", tokens: unknownTokens, estimatedCost: 0, hasKnownPricing: false),
                ModelUsage(agent: "pi", name: "priced-model", tokens: pricedTokens, estimatedCost: 58.82, hasKnownPricing: true)
            ],
            totalTokens: totalTokens,
            estimatedCost: 66.20,
            unknownPricingModels: ["unpriced-model"]
        )

        let mergedFromEmpty = UsageSnapshot.mergingUsage(candidate, preservingPricingFrom: .empty)
        XCTAssertEqual(mergedFromEmpty.days.first?.estimatedCost ?? -1, 66.20, accuracy: 0.0001)
        XCTAssertEqual(mergedFromEmpty.primaryEstimatedCost, 66.20, accuracy: 0.0001)
        XCTAssertEqual(mergedFromEmpty.agents.first?.estimatedCost ?? -1, 66.20, accuracy: 0.0001)
        XCTAssertEqual(mergedFromEmpty.estimatedCost, 66.20, accuracy: 0.0001)

        // When previous had a lower trusted cost for the same day/agent, merging
        // keeps the higher current known total instead of dropping back.
        let lowerPrevious = UsageSnapshot(
            schemaVersion: UsageSnapshot.currentSchemaVersion,
            generatedAt: Date().addingTimeInterval(-60),
            pricingUpdatedAt: Date().addingTimeInterval(-60),
            queryScope: scope,
            days: [DailyUsage(period: today, tokens: pricedTokens, estimatedCost: 20)],
            dailyModels: [
                DailyModelUsage(period: today, agent: "pi", name: "priced-model",
                                tokens: pricedTokens, estimatedCost: 20, hasKnownPricing: true)
            ],
            agents: [AgentUsage(name: "pi", tokens: pricedTokens, estimatedCost: 20)],
            models: [
                ModelUsage(agent: "pi", name: "priced-model", tokens: pricedTokens, estimatedCost: 20, hasKnownPricing: true)
            ],
            totalTokens: pricedTokens,
            estimatedCost: 20,
            unknownPricingModels: []
        )
        let mergedFromLower = UsageSnapshot.mergingUsage(candidate, preservingPricingFrom: lowerPrevious)
        XCTAssertEqual(mergedFromLower.days.first?.estimatedCost ?? -1, 66.20, accuracy: 0.0001)
        XCTAssertEqual(mergedFromLower.primaryEstimatedCost, 66.20, accuracy: 0.0001)
        XCTAssertEqual(mergedFromLower.agents.first?.estimatedCost ?? -1, 66.20, accuracy: 0.0001)
        XCTAssertEqual(mergedFromLower.estimatedCost, 66.20, accuracy: 0.0001)
    }

    func testByAgentResponseAggregatesAgentsAndModels() throws {
        let today = DateFormatter.isoDate.string(from: Date())
        let data = """
        {
          "daily": [{
            "agent": "all",
            "agents": [{
              "agent": "codex",
              "inputTokens": 100,
              "outputTokens": 20,
              "cacheReadTokens": 80,
              "modelBreakdowns": [{
                "modelName": "gpt-5.6-luna",
                "inputTokens": 100,
                "outputTokens": 20,
                "cacheReadTokens": 80,
                "cost": 1.25
              }]
            }],
            "period": "\(today)",
            "inputTokens": 100,
            "outputTokens": 20,
            "cacheReadTokens": 80,
            "totalTokens": 200,
            "totalCost": 1.25
          }],
          "totals": {"totalTokens": 200, "totalCost": 1.25}
        }
        """.data(using: .utf8)!

        let response = try JSONDecoder().decode(CCUsageResponse.self, from: data)
        let snapshot = UsageSnapshotBuilder.make(from: response, pricingUpdatedAt: nil)

        XCTAssertEqual(snapshot.agents.map(\.name), ["codex"])
        XCTAssertEqual(snapshot.models.map(\.name), ["gpt-5.6-luna"])
        XCTAssertEqual(snapshot.totalTokens.totalTokens, 200)
        XCTAssertEqual(snapshot.estimatedCost, 1.25, accuracy: 0.0001)
        XCTAssertEqual(snapshot.primaryTokens.totalTokens, 200)
        XCTAssertEqual(snapshot.primaryEstimatedCost, 1.25, accuracy: 0.0001)
        XCTAssertEqual(snapshot.dailyModels.count, 1)
        XCTAssertEqual(snapshot.dailyModels.first?.period, today)
        XCTAssertEqual(snapshot.dailyModels.first?.name, "gpt-5.6-luna")
        XCTAssertTrue(snapshot.unknownPricingModels.isEmpty)
    }

    func testZeroCostWithTokensIsMarkedUnknown() throws {
        let data = """
        {
          "daily": [{
            "agent": "all",
            "agents": [{
              "agent": "custom",
              "modelBreakdowns": [{
                "modelName": "internal-model",
                "inputTokens": 10,
                "outputTokens": 5,
                "cost": 0
              }]
            }],
            "period": "2026-08-06"
          }]
        }
        """.data(using: .utf8)!

        let response = try JSONDecoder().decode(CCUsageResponse.self, from: data)
        let snapshot = UsageSnapshotBuilder.make(from: response, pricingUpdatedAt: nil)

        XCTAssertEqual(snapshot.unknownPricingModels, ["internal-model"])
        XCTAssertEqual(snapshot.models.first?.estimatedCost, 0)
        XCTAssertEqual(snapshot.models.first?.hasKnownPricing, false)
    }

    func testPartiallyPricedModelRemainsUnknown() throws {
        let data = """
        {
          "daily": [{
            "agent": "all",
            "agents": [{
              "agent": "codex",
              "modelBreakdowns": [
                {"modelName": "partial-model", "inputTokens": 10, "cost": 1},
                {"modelName": "partial-model", "inputTokens": 20}
              ]
            }],
            "period": "2026-08-17"
          }]
        }
        """.data(using: .utf8)!

        let response = try JSONDecoder().decode(CCUsageResponse.self, from: data)
        let snapshot = UsageSnapshotBuilder.make(from: response, pricingUpdatedAt: nil)

        XCTAssertEqual(snapshot.models.first?.name, "partial-model")
        XCTAssertFalse(snapshot.models.first?.hasKnownPricing ?? true)
        XCTAssertEqual(snapshot.unknownPricingModels, ["partial-model"])
    }

    func testIncompleteCustomPricingDoesNotHideUnknownCandidate() {
        let table = CustomPricingTable(entries: [
            "partial-model": CustomModelPricing(
                inputCostPerToken: 0.000001,
                outputCostPerToken: nil,
                cacheCreationInputTokenCost: nil,
                cacheReadInputTokenCost: nil
            )
        ])
        let tokens = TokenTotals(inputTokens: 10, outputTokens: 20)
        let model = ModelUsage(agent: "codex", name: "partial-model", tokens: tokens, estimatedCost: 0, hasKnownPricing: false)
        let candidate = UsageSnapshot(
            schemaVersion: UsageSnapshot.currentSchemaVersion,
            generatedAt: Date(),
            pricingUpdatedAt: Date(),
            days: [DailyUsage(period: "2026-08-17", tokens: tokens, estimatedCost: 0)],
            dailyModels: [DailyModelUsage(period: "2026-08-17", agent: model.agent, name: model.name, tokens: tokens, estimatedCost: 0, hasKnownPricing: false)],
            agents: [],
            models: [model],
            totalTokens: tokens,
            estimatedCost: 0,
            unknownPricingModels: [model.name]
        )
        let previous = makePricedSnapshot(periods: ["2026-08-17"], modelCost: 100, modelName: model.name)

        XCTAssertTrue(table.modelNamesWithCompleteRates(in: candidate).isEmpty)
        XCTAssertFalse(PricingRefreshPolicy.accepts(
            candidate: candidate,
            previous: previous
        ))
    }

    func testUnattributedPiUsageReconcilesAndDoesNotPolluteUnknownModels() throws {
        let response = try JSONDecoder().decode(CCUsageResponse.self, from: Data("""
        {
          "daily": [{
            "agent": "all",
            "period": "2026-12-08",
            "inputTokens": 106,
            "outputTokens": 231,
            "cacheCreationTokens": 406,
            "cacheReadTokens": 1000,
            "totalTokens": 1743,
            "totalCost": 1.5,
            "modelsUsed": ["[pi] gpt-6-luna"],
            "agents": [{
              "agent": "pi",
              "inputTokens": 106,
              "outputTokens": 231,
              "cacheCreationTokens": 406,
              "cacheReadTokens": 1000,
              "totalTokens": 1743,
              "totalCost": 1.5,
              "modelsUsed": ["[pi] gpt-6-luna"],
              "modelBreakdowns": [{
                "modelName": "[pi] gpt-6-luna",
                "inputTokens": 100,
                "outputTokens": 200,
                "cacheCreationTokens": 300,
                "cacheReadTokens": 1000,
                "cost": 1.5
              }]
            }]
          }]
        }
        """.utf8))

        let scope = UsageQueryScope(since: "2026-12-01", until: "2026-12-23", timeZone: "America/Toronto", lookbackDays: 30)
        let rawSnapshot = UsageSnapshotBuilder.make(from: response, pricingUpdatedAt: Date(), queryScope: scope)
        let resolvedResult = UsageSnapshotBuilder.makeResult(
            from: response,
            pricingUpdatedAt: Date(),
            queryScope: scope,
            pricingContext: .empty
        )

        for snapshot in [rawSnapshot, resolvedResult.snapshot] {
            XCTAssertEqual(snapshot.unattributedUsage.count, 1)
            XCTAssertEqual(snapshot.unattributedUsage.first?.period, "2026-12-08")
            XCTAssertEqual(snapshot.unattributedUsage.first?.agent, "pi")
            XCTAssertEqual(
                snapshot.unattributedUsage.first?.tokens,
                TokenTotals(inputTokens: 6, outputTokens: 31, cacheCreationTokens: 106, cacheReadTokens: 0)
            )
            XCTAssertEqual(snapshot.unattributedUsage.first?.estimatedCost ?? -1, 0, accuracy: 0.0001)
            XCTAssertEqual(snapshot.models.map { $0.name }, ["[pi] gpt-6-luna"])
            XCTAssertTrue(snapshot.unknownPricingModels.isEmpty)
            XCTAssertEqual(snapshot.estimatedCost, 1.5, accuracy: 0.0001)
            XCTAssertNoThrow(try snapshot.validate())
            XCTAssertTrue(PricingRefreshPolicy.accepts(candidate: snapshot, previous: .empty))
            XCTAssertTrue(PricingRefreshPolicy.acceptsAfterPricingRevisionChange(candidate: snapshot))
        }
    }

    func testUnattributedRecordedCostIsPreservedAcrossCustomPricingAndMonthlyBudget() throws {
        let response = try JSONDecoder().decode(CCUsageResponse.self, from: Data("""
        {
          "daily": [{
            "agent": "all",
            "period": "2026-12-18",
            "inputTokens": 1500,
            "outputTokens": 500,
            "cacheCreationTokens": 0,
            "cacheReadTokens": 0,
            "totalTokens": 2000,
            "totalCost": 2.45,
            "modelsUsed": ["[pi] claude-opus"],
            "agents": [{
              "agent": "pi",
              "inputTokens": 1500,
              "outputTokens": 500,
              "cacheCreationTokens": 0,
              "cacheReadTokens": 0,
              "totalTokens": 2000,
              "totalCost": 2.45,
              "modelsUsed": ["[pi] claude-opus"],
              "modelBreakdowns": [{
                "modelName": "[pi] claude-opus",
                "inputTokens": 1000,
                "outputTokens": 400,
                "cacheCreationTokens": 0,
                "cacheReadTokens": 0,
                "cost": 2.0
              }]
            }]
          }],
          "monthly": [{
            "agent": "all",
            "period": "2026-12",
            "inputTokens": 1500,
            "outputTokens": 500,
            "cacheCreationTokens": 0,
            "cacheReadTokens": 0,
            "totalTokens": 2000,
            "totalCost": 2.45,
            "modelsUsed": ["[pi] claude-opus"],
            "agents": [{
              "agent": "pi",
              "inputTokens": 1500,
              "outputTokens": 500,
              "cacheCreationTokens": 0,
              "cacheReadTokens": 0,
              "totalTokens": 2000,
              "totalCost": 2.45,
              "modelsUsed": ["[pi] claude-opus"],
              "modelBreakdowns": [{
                "modelName": "[pi] claude-opus",
                "inputTokens": 1000,
                "outputTokens": 400,
                "cacheCreationTokens": 0,
                "cacheReadTokens": 0,
                "cost": 2.0
              }]
            }]
          }]
        }
        """.utf8))

        // Custom pricing sets [pi] claude-opus to $10.00 (1000*0.005 + 400*0.0125).
        // The unattributed residual cost ($2.45 - $2.00 = $0.45) must be computed
        // from raw backend costs and preserved untouched alongside the $10.00 override.
        let customTable = CustomPricingTable(entries: [
            "[pi] claude-opus": CustomModelPricing(
                inputCostPerToken: 0.005,
                outputCostPerToken: 0.0125,
                cacheCreationInputTokenCost: nil,
                cacheReadInputTokenCost: nil
            )
        ])
        let context = PricingResolutionContext(table: customTable)

        let result = UsageSnapshotBuilder.makeResult(
            from: response,
            pricingUpdatedAt: Date(),
            pricingContext: context
        )
        let snapshot = result.snapshot
        XCTAssertEqual(snapshot.unattributedUsage.count, 1)
        XCTAssertEqual(snapshot.unattributedUsage.first?.estimatedCost ?? -1, 0.45, accuracy: 0.0001)
        XCTAssertEqual(snapshot.days.first?.estimatedCost ?? -1, 2.45, accuracy: 0.0001)
        XCTAssertEqual(snapshot.agents.first?.estimatedCost ?? -1, 2.45, accuracy: 0.0001)
        XCTAssertEqual(snapshot.estimatedCost, 2.45, accuracy: 0.0001)
        XCTAssertEqual(snapshot.models.first?.estimatedCost ?? -1, 2.0, accuracy: 0.0001)

        // Annotation, CustomPricingOverlay, and mergingUsage must preserve unattributed cost.
        let annotated = PricingSnapshotAnnotation.apply(
            to: snapshot,
            customPricingRevision: customTable.revision,
            appliedModelNames: ["[pi] claude-opus"]
        )
        XCTAssertEqual(annotated.unattributedUsage, snapshot.unattributedUsage)

        let rawSnapshot = UsageSnapshotBuilder.make(from: response, pricingUpdatedAt: Date())
        let overlaid = CustomPricingOverlay.apply(to: rawSnapshot, table: customTable)
        XCTAssertEqual(overlaid.unattributedUsage, rawSnapshot.unattributedUsage)
        XCTAssertEqual(overlaid.days.first?.estimatedCost ?? -1, 10.45, accuracy: 0.0001)
        XCTAssertEqual(overlaid.agents.first?.estimatedCost ?? -1, 10.45, accuracy: 0.0001)
        XCTAssertEqual(overlaid.estimatedCost, 10.45, accuracy: 0.0001)

        let merged = UsageSnapshot.mergingUsage(annotated, preservingPricingFrom: annotated)
        XCTAssertEqual(merged.unattributedUsage, annotated.unattributedUsage)
        XCTAssertEqual(merged.days.first?.estimatedCost ?? -1, 2.45, accuracy: 0.0001)
        XCTAssertEqual(merged.agents.first?.estimatedCost ?? -1, 2.45, accuracy: 0.0001)
        XCTAssertEqual(merged.estimatedCost, 2.45, accuracy: 0.0001)

        // Monthly budget and realtime anchor must include unattributed recorded cost too.
        let monthlyResolved = UsageSnapshotBuilder.makeMonthlyBudget(
            from: response,
            month: "2026-12",
            pricingUpdatedAt: Date(),
            customPricingRevision: customTable.revision,
            realtimeAnchorDay: "2026-12-18",
            pricingContext: context
        )
        XCTAssertEqual(monthlyResolved.estimatedCost, 2.45, accuracy: 0.0001)
        XCTAssertEqual(monthlyResolved.realtimeAnchorTodayCost ?? -1, 2.45, accuracy: 0.0001)

        // When the backend returned 0 for the named model (while still recording
        // $0.45 for model-less usage), PricingResolver calculates $10.00 for the
        // named model and preserves the $0.45 residual separately (= $10.45).
        let backendZeroResponse = try JSONDecoder().decode(CCUsageResponse.self, from: Data("""
        {
          "daily": [{
            "agent": "all",
            "period": "2026-12-18",
            "inputTokens": 1500,
            "outputTokens": 500,
            "cacheCreationTokens": 0,
            "cacheReadTokens": 0,
            "totalTokens": 2000,
            "totalCost": 0.45,
            "modelsUsed": ["[pi] claude-opus"],
            "agents": [{
              "agent": "pi",
              "inputTokens": 1500,
              "outputTokens": 500,
              "cacheCreationTokens": 0,
              "cacheReadTokens": 0,
              "totalTokens": 2000,
              "totalCost": 0.45,
              "modelsUsed": ["[pi] claude-opus"],
              "modelBreakdowns": [{
                "modelName": "[pi] claude-opus",
                "inputTokens": 1000,
                "outputTokens": 400,
                "cacheCreationTokens": 0,
                "cacheReadTokens": 0,
                "cost": 0
              }]
            }]
          }],
          "monthly": [{
            "agent": "all",
            "period": "2026-12",
            "inputTokens": 1500,
            "outputTokens": 500,
            "cacheCreationTokens": 0,
            "cacheReadTokens": 0,
            "totalTokens": 2000,
            "totalCost": 0.45,
            "modelsUsed": ["[pi] claude-opus"],
            "agents": [{
              "agent": "pi",
              "inputTokens": 1500,
              "outputTokens": 500,
              "cacheCreationTokens": 0,
              "cacheReadTokens": 0,
              "totalTokens": 2000,
              "totalCost": 0.45,
              "modelsUsed": ["[pi] claude-opus"],
              "modelBreakdowns": [{
                "modelName": "[pi] claude-opus",
                "inputTokens": 1000,
                "outputTokens": 400,
                "cacheCreationTokens": 0,
                "cacheReadTokens": 0,
                "cost": 0
              }]
            }]
          }]
        }
        """.utf8))
        let zeroBackendResolved = UsageSnapshotBuilder.makeResult(
            from: backendZeroResponse,
            pricingUpdatedAt: Date(),
            pricingContext: context
        ).snapshot
        XCTAssertEqual(zeroBackendResolved.unattributedUsage.first?.estimatedCost ?? -1, 0.45, accuracy: 0.0001)
        XCTAssertEqual(zeroBackendResolved.models.first?.estimatedCost ?? -1, 10.0, accuracy: 0.0001)
        XCTAssertEqual(zeroBackendResolved.days.first?.estimatedCost ?? -1, 10.45, accuracy: 0.0001)
        XCTAssertEqual(zeroBackendResolved.agents.first?.estimatedCost ?? -1, 10.45, accuracy: 0.0001)
        XCTAssertEqual(zeroBackendResolved.estimatedCost, 10.45, accuracy: 0.0001)

        let zeroBackendMonthly = UsageSnapshotBuilder.makeMonthlyBudget(
            from: backendZeroResponse,
            month: "2026-12",
            pricingUpdatedAt: Date(),
            customPricingRevision: customTable.revision,
            realtimeAnchorDay: "2026-12-18",
            pricingContext: context
        )
        XCTAssertEqual(zeroBackendMonthly.estimatedCost, 10.45, accuracy: 0.0001)
        XCTAssertEqual(zeroBackendMonthly.realtimeAnchorTodayCost ?? -1, 10.45, accuracy: 0.0001)

        let monthlyRaw = UsageSnapshotBuilder.makeMonthlyBudget(
            from: response,
            month: "2026-12",
            pricingUpdatedAt: Date(),
            customPricingRevision: nil,
            realtimeAnchorDay: "2026-12-18"
        )
        XCTAssertEqual(monthlyRaw.estimatedCost, 2.45, accuracy: 0.0001)
        XCTAssertEqual(monthlyRaw.realtimeAnchorTodayCost ?? -1, 2.45, accuracy: 0.0001)
    }

    func testDayWithOnlyUnattributedUsageReconcilesAndMergesCleanly() throws {
        let response = try JSONDecoder().decode(CCUsageResponse.self, from: Data("""
        {
          "daily": [{
            "agent": "all",
            "period": "2026-12-08",
            "inputTokens": 6,
            "outputTokens": 8231,
            "cacheCreationTokens": 142406,
            "cacheReadTokens": 0,
            "totalTokens": 150643,
            "totalCost": 0.35,
            "modelsUsed": [],
            "agents": [{
              "agent": "pi",
              "inputTokens": 6,
              "outputTokens": 8231,
              "cacheCreationTokens": 142406,
              "cacheReadTokens": 0,
              "totalTokens": 150643,
              "totalCost": 0.35,
              "modelsUsed": [],
              "modelBreakdowns": []
            }]
          }]
        }
        """.utf8))

        let snapshot = UsageSnapshotBuilder.make(from: response, pricingUpdatedAt: Date())
        XCTAssertTrue(snapshot.dailyModels.isEmpty)
        XCTAssertEqual(snapshot.unattributedUsage.count, 1)
        XCTAssertEqual(snapshot.estimatedCost, 0.35, accuracy: 0.0001)
        XCTAssertTrue(PricingRefreshPolicy.accepts(candidate: snapshot, previous: .empty))

        let merged = UsageSnapshot.mergingUsage(snapshot, preservingPricingFrom: .empty)
        XCTAssertEqual(merged.days.first?.estimatedCost ?? -1, 0.35, accuracy: 0.0001)
        XCTAssertEqual(merged.agents.first?.estimatedCost ?? -1, 0.35, accuracy: 0.0001)
        XCTAssertEqual(merged.estimatedCost, 0.35, accuracy: 0.0001)
    }

    func testPricingPolicyStillRejectsDroppedModelsDeclaredInModelsUsed() throws {
        let response = try JSONDecoder().decode(CCUsageResponse.self, from: Data("""
        {
          "daily": [{
            "agent": "all",
            "period": "2026-12-18",
            "inputTokens": 1000,
            "outputTokens": 0,
            "cacheCreationTokens": 0,
            "cacheReadTokens": 0,
            "totalTokens": 1000,
            "totalCost": 5.0,
            "modelsUsed": ["model-a", "model-b"],
            "agents": [{
              "agent": "codex",
              "inputTokens": 1000,
              "outputTokens": 0,
              "cacheCreationTokens": 0,
              "cacheReadTokens": 0,
              "totalTokens": 1000,
              "totalCost": 5.0,
              "modelsUsed": ["model-a", "model-b"],
              "modelBreakdowns": [{
                "modelName": "model-a",
                "inputTokens": 200,
                "outputTokens": 0,
                "cacheCreationTokens": 0,
                "cacheReadTokens": 0,
                "cost": 1.0
              }]
            }]
          }]
        }
        """.utf8))

        let snapshot = UsageSnapshotBuilder.make(from: response, pricingUpdatedAt: Date())
        XCTAssertTrue(snapshot.unattributedUsage.isEmpty)
        XCTAssertFalse(PricingRefreshPolicy.accepts(candidate: snapshot, previous: .empty))
        XCTAssertFalse(PricingRefreshPolicy.acceptsAfterPricingRevisionChange(candidate: snapshot))
    }

    func testPricingPolicyRejectsBreakdownExceedingRowTotals() throws {
        let response = try JSONDecoder().decode(CCUsageResponse.self, from: Data("""
        {
          "daily": [{
            "agent": "all",
            "period": "2026-12-18",
            "inputTokens": 100,
            "outputTokens": 50,
            "cacheCreationTokens": 0,
            "cacheReadTokens": 0,
            "totalTokens": 150,
            "totalCost": 1.0,
            "agents": [{
              "agent": "pi",
              "inputTokens": 100,
              "outputTokens": 50,
              "cacheCreationTokens": 0,
              "cacheReadTokens": 0,
              "totalTokens": 150,
              "totalCost": 1.0,
              "modelBreakdowns": [{
                "modelName": "[pi] gpt-6-luna",
                "inputTokens": 120,
                "outputTokens": 30,
                "cacheCreationTokens": 0,
                "cacheReadTokens": 0,
                "cost": 1.0
              }]
            }]
          }]
        }
        """.utf8))

        let snapshot = UsageSnapshotBuilder.make(from: response, pricingUpdatedAt: Date())
        XCTAssertTrue(snapshot.unattributedUsage.isEmpty)
        XCTAssertFalse(PricingRefreshPolicy.accepts(candidate: snapshot, previous: .empty))
    }

    func testPricingPolicyRejectsAttributedTokenRegressionShiftedIntoUnattributed() {
        let scope = UsageQueryScope(since: "2026-12-01", until: "2026-12-23", timeZone: "America/Toronto", lookbackDays: 30)
        let fullTokens = TokenTotals(inputTokens: 1000)
        let previous = UsageSnapshot(
            schemaVersion: UsageSnapshot.currentSchemaVersion,
            generatedAt: Date(),
            pricingUpdatedAt: Date(),
            queryScope: scope,
            days: [DailyUsage(period: "2026-12-18", tokens: fullTokens, estimatedCost: 10)],
            dailyModels: [DailyModelUsage(
                period: "2026-12-18",
                agent: "codex",
                name: "gpt-6-luna",
                tokens: fullTokens,
                estimatedCost: 10,
                hasKnownPricing: true
            )],
            unattributedUsage: [],
            agents: [AgentUsage(name: "codex", tokens: fullTokens, estimatedCost: 10)],
            models: [ModelUsage(agent: "codex", name: "gpt-6-luna", tokens: fullTokens, estimatedCost: 10, hasKnownPricing: true)],
            totalTokens: fullTokens,
            estimatedCost: 10,
            unknownPricingModels: []
        )

        // Malformed candidate keeps totalTokens == 1000, but drops 800 tokens out
        // of dailyModels and shifts them into unattributedUsage.
        let shrunkenModelTokens = TokenTotals(inputTokens: 200)
        let shiftedUnattributedTokens = TokenTotals(inputTokens: 800)
        let candidate = UsageSnapshot(
            schemaVersion: UsageSnapshot.currentSchemaVersion,
            generatedAt: Date(),
            pricingUpdatedAt: Date(),
            queryScope: scope,
            days: [DailyUsage(period: "2026-12-18", tokens: fullTokens, estimatedCost: 2)],
            dailyModels: [DailyModelUsage(
                period: "2026-12-18",
                agent: "codex",
                name: "gpt-6-luna",
                tokens: shrunkenModelTokens,
                estimatedCost: 2,
                hasKnownPricing: true
            )],
            unattributedUsage: [DailyUnattributedUsage(
                period: "2026-12-18",
                agent: "codex",
                tokens: shiftedUnattributedTokens,
                estimatedCost: 0
            )],
            agents: [AgentUsage(name: "codex", tokens: fullTokens, estimatedCost: 2)],
            models: [ModelUsage(agent: "codex", name: "gpt-6-luna", tokens: shrunkenModelTokens, estimatedCost: 2, hasKnownPricing: true)],
            totalTokens: fullTokens,
            estimatedCost: 2,
            unknownPricingModels: []
        )

        XCTAssertFalse(PricingRefreshPolicy.accepts(candidate: candidate, previous: previous))
    }

    func testExcludingAgentRemovesItsUnattributedResidual() throws {
        let response = try JSONDecoder().decode(CCUsageResponse.self, from: Data("""
        {
          "daily": [{
            "agent": "all",
            "period": "2026-12-18",
            "inputTokens": 300,
            "outputTokens": 0,
            "cacheCreationTokens": 0,
            "cacheReadTokens": 0,
            "totalTokens": 300,
            "totalCost": 3.5,
            "modelsUsed": ["gpt-6-luna", "[pi] gpt-6-luna"],
            "agents": [
              {
                "agent": "codex",
                "inputTokens": 100,
                "outputTokens": 0,
                "cacheCreationTokens": 0,
                "cacheReadTokens": 0,
                "totalTokens": 100,
                "totalCost": 1.0,
                "modelsUsed": ["gpt-6-luna"],
                "modelBreakdowns": [{"modelName": "gpt-6-luna", "inputTokens": 100, "cost": 1.0}]
              },
              {
                "agent": "pi",
                "inputTokens": 200,
                "outputTokens": 0,
                "cacheCreationTokens": 0,
                "cacheReadTokens": 0,
                "totalTokens": 200,
                "totalCost": 2.5,
                "modelsUsed": ["[pi] gpt-6-luna"],
                "modelBreakdowns": [{"modelName": "[pi] gpt-6-luna", "inputTokens": 150, "cost": 2.0}]
              }
            ]
          }]
        }
        """.utf8))

        let filtered = response.excludingAgents(["pi"])
        let snapshot = UsageSnapshotBuilder.make(from: filtered, pricingUpdatedAt: Date())

        XCTAssertTrue(snapshot.unattributedUsage.isEmpty)
        XCTAssertEqual(snapshot.agents.map(\.name), ["codex"])
        XCTAssertEqual(snapshot.totalTokens.inputTokens, 100)
        XCTAssertEqual(snapshot.estimatedCost, 1.0, accuracy: 0.0001)
        XCTAssertTrue(PricingRefreshPolicy.accepts(candidate: snapshot, previous: .empty))
    }

    func testUnattributedOnlyCandidateAcrossChangedScopeIsAcceptedWhileSameScopeIsRejected() {
        let oldScope = UsageQueryScope(since: "2026-12-01", until: "2026-12-22", timeZone: "America/Toronto", lookbackDays: 30)
        let newScope = UsageQueryScope(since: "2026-12-23", until: "2026-12-23", timeZone: "America/Toronto", lookbackDays: 1)
        let oldTokens = TokenTotals(inputTokens: 100)
        let previous = UsageSnapshot(
            schemaVersion: UsageSnapshot.currentSchemaVersion,
            generatedAt: Date(),
            pricingUpdatedAt: Date(),
            queryScope: oldScope,
            days: [DailyUsage(period: "2026-12-22", tokens: oldTokens, estimatedCost: 5.0)],
            dailyModels: [DailyModelUsage(
                period: "2026-12-22",
                agent: "codex",
                name: "gpt-6-luna",
                tokens: oldTokens,
                estimatedCost: 5.0,
                hasKnownPricing: true
            )],
            unattributedUsage: [],
            agents: [AgentUsage(name: "codex", tokens: oldTokens, estimatedCost: 5.0)],
            models: [ModelUsage(agent: "codex", name: "gpt-6-luna", tokens: oldTokens, estimatedCost: 5.0, hasKnownPricing: true)],
            totalTokens: oldTokens,
            estimatedCost: 5.0,
            unknownPricingModels: []
        )

        func makeUnattributedOnly(scope: UsageQueryScope, period: String, cost: Double) -> UsageSnapshot {
            let tokens = TokenTotals(inputTokens: 200)
            return UsageSnapshot(
                schemaVersion: UsageSnapshot.currentSchemaVersion,
                generatedAt: Date(),
                pricingUpdatedAt: Date(),
                queryScope: scope,
                days: [DailyUsage(period: period, tokens: tokens, estimatedCost: cost)],
                dailyModels: [],
                unattributedUsage: [DailyUnattributedUsage(period: period, agent: "pi", tokens: tokens, estimatedCost: cost)],
                agents: [AgentUsage(name: "pi", tokens: tokens, estimatedCost: cost)],
                models: [],
                totalTokens: tokens,
                estimatedCost: cost,
                unknownPricingModels: []
            )
        }

        // Changed scope (e.g. switching to 1-day lookback or filtering to pi-only):
        // both $0 and >$0 unattributed-only reconciled candidates must be accepted.
        let changedScopeZero = makeUnattributedOnly(scope: newScope, period: "2026-12-23", cost: 0)
        let changedScopePaid = makeUnattributedOnly(scope: newScope, period: "2026-12-23", cost: 0.45)
        XCTAssertTrue(PricingRefreshPolicy.accepts(candidate: changedScopeZero, previous: previous))
        XCTAssertTrue(PricingRefreshPolicy.accepts(candidate: changedScopePaid, previous: previous))
        XCTAssertTrue(PricingRefreshPolicy.acceptsAfterPricingRevisionChange(candidate: changedScopeZero, previous: previous))
        XCTAssertTrue(PricingRefreshPolicy.acceptsAfterPricingRevisionChange(candidate: changedScopeZero, previous: nil))

        // Same scope where previous had named dailyModels: dropping all named models
        // into unattributed must still be rejected.
        let sameScopeZero = makeUnattributedOnly(scope: oldScope, period: "2026-12-22", cost: 0)
        let sameScopePaid = makeUnattributedOnly(scope: oldScope, period: "2026-12-22", cost: 5.0)
        XCTAssertFalse(PricingRefreshPolicy.accepts(candidate: sameScopeZero, previous: previous))
        XCTAssertFalse(PricingRefreshPolicy.accepts(candidate: sameScopePaid, previous: previous))
    }

    func testUnattributedResidualHandlesFloatDriftNegativeCostAndEmptyModelNames() throws {
        // 1. Float drift <= 1e-9 with zero token residual must not create a phantom entry.
        let driftResponse = try JSONDecoder().decode(CCUsageResponse.self, from: Data("""
        {
          "daily": [{
            "agent": "all",
            "period": "2026-12-18",
            "inputTokens": 100,
            "totalTokens": 100,
            "totalCost": 1.0000000001,
            "agents": [{
              "agent": "pi",
              "inputTokens": 100,
              "totalTokens": 100,
              "totalCost": 1.0000000001,
              "modelBreakdowns": [{"modelName": "[pi] gpt-6-luna", "inputTokens": 100, "cost": 1.0}]
            }]
          }]
        }
        """.utf8))
        let driftSnapshot = UsageSnapshotBuilder.make(from: driftResponse, pricingUpdatedAt: Date())
        XCTAssertTrue(driftSnapshot.unattributedUsage.isEmpty)
        XCTAssertTrue(PricingRefreshPolicy.accepts(candidate: driftSnapshot, previous: .empty))

        // 2. Negative cost residual beyond epsilon returns nil so broken rows are rejected.
        let negativeCostResponse = try JSONDecoder().decode(CCUsageResponse.self, from: Data("""
        {
          "daily": [{
            "agent": "all",
            "period": "2026-12-18",
            "inputTokens": 150,
            "totalTokens": 150,
            "totalCost": 1.0,
            "agents": [{
              "agent": "pi",
              "inputTokens": 150,
              "totalTokens": 150,
              "totalCost": 1.0,
              "modelBreakdowns": [{"modelName": "[pi] gpt-6-luna", "inputTokens": 100, "cost": 2.0}]
            }]
          }]
        }
        """.utf8))
        let negativeCostSnapshot = UsageSnapshotBuilder.make(from: negativeCostResponse, pricingUpdatedAt: Date())
        XCTAssertTrue(negativeCostSnapshot.unattributedUsage.isEmpty)
        XCTAssertFalse(PricingRefreshPolicy.accepts(candidate: negativeCostSnapshot, previous: .empty))

        // 3. Empty modelName row with positive cost is folded into unattributed once, never double-counted.
        let emptyModelNameResponse = try JSONDecoder().decode(CCUsageResponse.self, from: Data("""
        {
          "daily": [{
            "agent": "all",
            "period": "2026-12-18",
            "inputTokens": 150,
            "totalTokens": 150,
            "totalCost": 2.5,
            "agents": [{
              "agent": "pi",
              "inputTokens": 150,
              "totalTokens": 150,
              "totalCost": 2.5,
              "modelBreakdowns": [
                {"modelName": "[pi] gpt-6-luna", "inputTokens": 100, "cost": 2.0},
                {"modelName": "", "inputTokens": 50, "cost": 0.5}
              ]
            }]
          }],
          "monthly": [{
            "agent": "all",
            "period": "2026-12",
            "inputTokens": 150,
            "totalTokens": 150,
            "totalCost": 2.5,
            "agents": [{
              "agent": "pi",
              "inputTokens": 150,
              "totalTokens": 150,
              "totalCost": 2.5,
              "modelBreakdowns": [
                {"modelName": "[pi] gpt-6-luna", "inputTokens": 100, "cost": 2.0},
                {"modelName": "", "inputTokens": 50, "cost": 0.5}
              ]
            }]
          }]
        }
        """.utf8))
        let emptyNameRaw = UsageSnapshotBuilder.make(from: emptyModelNameResponse, pricingUpdatedAt: Date())
        XCTAssertEqual(emptyNameRaw.estimatedCost, 2.5, accuracy: 0.0001)
        XCTAssertEqual(emptyNameRaw.agents.first?.estimatedCost ?? -1, 2.5, accuracy: 0.0001)
        XCTAssertEqual(emptyNameRaw.unattributedUsage.first?.estimatedCost ?? -1, 0.5, accuracy: 0.0001)

        let emptyNameMonthlyRaw = UsageSnapshotBuilder.makeMonthlyBudget(
            from: emptyModelNameResponse,
            month: "2026-12",
            pricingUpdatedAt: Date(),
            customPricingRevision: nil,
            realtimeAnchorDay: "2026-12-18"
        )
        XCTAssertEqual(emptyNameMonthlyRaw.estimatedCost, 2.5, accuracy: 0.0001)
        XCTAssertEqual(emptyNameMonthlyRaw.realtimeAnchorTodayCost ?? -1, 2.5, accuracy: 0.0001)

        let emptyNameMonthlyResolved = UsageSnapshotBuilder.makeMonthlyBudget(
            from: emptyModelNameResponse,
            month: "2026-12",
            pricingUpdatedAt: Date(),
            customPricingRevision: nil,
            realtimeAnchorDay: "2026-12-18",
            pricingContext: .empty
        )
        XCTAssertEqual(emptyNameMonthlyResolved.estimatedCost, 2.5, accuracy: 0.0001)
        XCTAssertEqual(emptyNameMonthlyResolved.realtimeAnchorTodayCost ?? -1, 2.5, accuracy: 0.0001)
    }

    func testMonthlyBudgetRealtimeProjectionReflectsGrowingUnattributedAnchorDayCost() throws {
        var calendar = Calendar(identifier: .gregorian)
        let tz = TimeZone(identifier: "America/Toronto")!
        calendar.timeZone = tz
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 15))!

        let calibratedResponse = try JSONDecoder().decode(CCUsageResponse.self, from: Data("""
        {
          "daily": [{
            "agent": "all",
            "period": "2026-12-18",
            "inputTokens": 150,
            "totalTokens": 150,
            "totalCost": 2.45,
            "agents": [{
              "agent": "pi",
              "inputTokens": 150,
              "totalTokens": 150,
              "totalCost": 2.45,
              "modelBreakdowns": [{"modelName": "[pi] gpt-6-luna", "inputTokens": 100, "cost": 2.0}]
            }]
          }],
          "monthly": [{
            "agent": "all",
            "period": "2026-12",
            "inputTokens": 1150,
            "totalTokens": 1150,
            "totalCost": 12.45,
            "agents": [{
              "agent": "pi",
              "inputTokens": 1150,
              "totalTokens": 1150,
              "totalCost": 12.45,
              "modelBreakdowns": [{"modelName": "[pi] gpt-6-luna", "inputTokens": 1100, "cost": 12.0}]
            }]
          }]
        }
        """.utf8))

        let calibratedTime = now.addingTimeInterval(-300)
        let monthly = MonthlyBudgetSnapshot(
            month: "2026-12",
            timeZone: tz.identifier,
            generatedAt: calibratedTime,
            pricingUpdatedAt: calibratedTime,
            customPricingRevision: nil,
            models: UsageSnapshotBuilder.makeMonthlyBudget(
                from: calibratedResponse,
                month: "2026-12",
                pricingUpdatedAt: calibratedTime,
                customPricingRevision: nil,
                realtimeAnchorDay: "2026-12-18",
                timeZone: tz.identifier,
                pricingContext: .empty
            ).models,
            totalTokens: 1150,
            estimatedCost: 12.45,
            unknownPricingModels: [],
            realtimeAnchorDay: "2026-12-18",
            realtimeAnchorTodayCost: 2.45
        )

        // Later live usage adds $0.55 more unattributed cost on 2026-12-18 (total day cost = $3.00).
        let liveSnapshot = UsageSnapshot(
            schemaVersion: UsageSnapshot.currentSchemaVersion,
            generatedAt: now,
            pricingUpdatedAt: calibratedTime,
            queryScope: UsageQueryScope(since: "2026-12-18", until: "2026-12-18", timeZone: tz.identifier, lookbackDays: 1),
            days: [DailyUsage(period: "2026-12-18", tokens: TokenTotals(inputTokens: 200), estimatedCost: 3.0)],
            dailyModels: [DailyModelUsage(
                period: "2026-12-18",
                agent: "pi",
                name: "[pi] gpt-6-luna",
                tokens: TokenTotals(inputTokens: 100),
                estimatedCost: 2.0,
                hasKnownPricing: true
            )],
            unattributedUsage: [DailyUnattributedUsage(
                period: "2026-12-18",
                agent: "pi",
                tokens: TokenTotals(inputTokens: 100),
                estimatedCost: 1.0
            )],
            agents: [AgentUsage(name: "pi", tokens: TokenTotals(inputTokens: 200), estimatedCost: 3.0)],
            models: [ModelUsage(agent: "pi", name: "[pi] gpt-6-luna", tokens: TokenTotals(inputTokens: 100), estimatedCost: 2.0, hasKnownPricing: true)],
            totalTokens: TokenTotals(inputTokens: 200),
            estimatedCost: 3.0,
            unknownPricingModels: []
        )

        let projected = monthly.projectedCost(using: liveSnapshot, now: now, calendar: calendar)
        XCTAssertEqual(projected ?? -1, 13.0, accuracy: 0.0001)
    }

    private func makeSnapshot(cost: Double, periods: [String], unknownPricingModels: [String] = []) -> UsageSnapshot {
        let dailyCost = cost / Double(periods.count)
        let dailyTokens = TokenTotals(inputTokens: 10)
        let totalTokens = periods.reduce(TokenTotals.zero) { total, _ in total + dailyTokens }
        let dailyModels = periods.map { period in
            DailyModelUsage(
                period: period,
                agent: "codex",
                name: "test-model",
                tokens: dailyTokens,
                estimatedCost: dailyCost,
                hasKnownPricing: true
            )
        }
        return UsageSnapshot(
            schemaVersion: 2,
            generatedAt: Date(),
            pricingUpdatedAt: Date(),
            days: periods.map { DailyUsage(period: $0, tokens: dailyTokens, estimatedCost: dailyCost) },
            dailyModels: dailyModels,
            agents: [AgentUsage(name: "codex", tokens: totalTokens, estimatedCost: cost)],
            models: [ModelUsage(agent: "codex", name: "test-model", tokens: totalTokens, estimatedCost: cost, hasKnownPricing: true)],
            totalTokens: totalTokens,
            estimatedCost: cost,
            unknownPricingModels: unknownPricingModels
        )
    }

    private func makePricedSnapshot(periods: [String], modelCost: Double, modelName: String) -> UsageSnapshot {
        let model = ModelUsage(
            agent: "codex",
            name: modelName,
            tokens: TokenTotals(inputTokens: 10),
            estimatedCost: modelCost,
            hasKnownPricing: true
        )
        let dailyModel = DailyModelUsage(
            period: periods[0],
            agent: "codex",
            name: modelName,
            tokens: TokenTotals(inputTokens: 10),
            estimatedCost: modelCost,
            hasKnownPricing: true
        )
        return UsageSnapshot(
            schemaVersion: 2,
            generatedAt: Date(),
            pricingUpdatedAt: Date(timeIntervalSince1970: 100),
            days: periods.map { DailyUsage(period: $0, tokens: TokenTotals(inputTokens: 10), estimatedCost: modelCost) },
            dailyModels: [dailyModel],
            agents: [],
            models: [model],
            totalTokens: TokenTotals(inputTokens: 10),
            estimatedCost: modelCost,
            unknownPricingModels: []
        )
    }
}

private extension DateFormatter {
    static let isoDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}
