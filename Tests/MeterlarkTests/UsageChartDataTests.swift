import Foundation
import XCTest
@testable import MeterlarkApp

final class UsageChartDataTests: XCTestCase {
    func testExpandingOtherKeepsTotalsAndVisibleSeriesColors() throws {
        let period = "2026-03-08"
        let models = (1...7).map { rank in
            model(period: period, name: "model-\(rank)", tokens: Int64(8 - rank), cost: Double(8 - rank))
        }
        let residual = DailyUnattributedUsage(
            period: period, agent: "codex", tokens: TokenTotals(inputTokens: 2), estimatedCost: 4
        )
        let snapshot = makeSnapshot(models: models, unattributed: [residual])
        let cache = UsageChartData.Cache()
        let collapsed = cache.data(for: snapshot, metric: .tokens, grouping: .model)
        let expanded = cache.data(for: snapshot, metric: .tokens, grouping: .model, showAllModels: true)
        let date = try XCTUnwrap(collapsed.dates.first)

        XCTAssertTrue(collapsed.hasOtherModels)
        XCTAssertEqual(collapsed.modelSeriesByName["model-7"], "Other")
        XCTAssertEqual(expanded.modelSeriesByName["model-7"], "model-7")
        XCTAssertEqual(collapsed.points.first { $0.series == "Other" }?.tokens.totalTokens, 3)
        XCTAssertEqual(expanded.points.first { $0.series == "Other" }?.tokens.totalTokens, 2)
        XCTAssertEqual(collapsed[date]?.tokens, 30)
        XCTAssertEqual(expanded[date]?.tokens, 30)
        XCTAssertEqual(collapsed[date]?.cost, 32)
        XCTAssertEqual(expanded[date]?.cost, 32)
        for rank in 1...6 {
            XCTAssertEqual(collapsed.colorRanks["model-\(rank)"], rank - 1)
            XCTAssertEqual(expanded.colorRanks["model-\(rank)"], rank - 1)
        }
    }

    func testAgentCostOmitsUnpricedModelsButIncludesUnattributedUsage() throws {
        let period = "2026-03-08"
        let snapshot = makeSnapshot(models: [
            model(period: period, name: "priced", tokens: 5, cost: 3),
            model(period: period, name: "unpriced", tokens: 9, cost: 1, knownPricing: false)
        ], unattributed: [
            DailyUnattributedUsage(period: period, agent: "codex", tokens: TokenTotals(inputTokens: 2), estimatedCost: 4)
        ])
        let cache = UsageChartData.Cache()
        let tokens = cache.data(for: snapshot, metric: .tokens, grouping: .agent)
        let cost = cache.data(for: snapshot, metric: .cost, grouping: .agent)
        let date = try XCTUnwrap(cost.dates.first)

        XCTAssertEqual(cost.seriesNames, ["codex"])
        XCTAssertEqual(cost[date]?.cost, 7)
        XCTAssertEqual(tokens[date]?.cost, 7)
        XCTAssertEqual(cost[date]?.tokens, 7)
        XCTAssertEqual(tokens[date]?.tokens, 16)
    }

    func testNearestDayAndFallbackTotalsUseReportingTimeZoneAcrossDaylightSaving() throws {
        let firstDay = DailyUsage(period: "2026-03-08", tokens: TokenTotals(inputTokens: 50), estimatedCost: 1)
        let lastDay = DailyUsage(period: "2026-03-10", tokens: TokenTotals(inputTokens: 40), estimatedCost: 2)
        let snapshot = makeSnapshot(days: [firstDay, lastDay], timeZone: "America/Los_Angeles")
        let cache = UsageChartData.Cache()
        let tokens = cache.data(for: snapshot, metric: .tokens, grouping: .model)
        let cost = cache.data(for: snapshot, metric: .cost, grouping: .model)
        let formatter = ISO8601DateFormatter()
        let first = try XCTUnwrap(formatter.date(from: "2026-03-08T08:00:00Z"))
        let last = try XCTUnwrap(formatter.date(from: "2026-03-10T07:00:00Z"))
        let midpoint = first.addingTimeInterval(last.timeIntervalSince(first) / 2)

        XCTAssertEqual(tokens.seriesNames, ["All"])
        XCTAssertEqual(tokens.dates, [first, last])
        XCTAssertEqual(tokens.peakDate, first)
        XCTAssertEqual(cost.peakDate, last)
        XCTAssertEqual(tokens.nearestDate(to: midpoint), first)
        XCTAssertEqual(tokens.nearestDate(to: midpoint.addingTimeInterval(1)), last)
        XCTAssertEqual(tokens[last]?.period, lastDay.period)
        XCTAssertEqual(tokens[last]?.tokens, 40)
        XCTAssertEqual(tokens[last]?.cost, 2)
    }

    func testProjectionCacheReusesOptionsAndInvalidatesWhenSourceChanges() throws {
        let day = DailyUsage(period: "2026-03-08", tokens: TokenTotals(inputTokens: 50), estimatedCost: 1)
        let snapshot = makeSnapshot(days: [day])
        let cache = UsageChartData.Cache()
        let original = cache.data(for: snapshot, metric: .tokens, grouping: .model)
        let expanded = cache.data(for: snapshot, metric: .tokens, grouping: .model, showAllModels: true)
        let agents = cache.data(for: snapshot, metric: .tokens, grouping: .agent)

        XCTAssertFalse(original === expanded)
        XCTAssertTrue(original === cache.data(for: snapshot, metric: .tokens, grouping: .model))
        XCTAssertTrue(expanded === cache.data(for: snapshot, metric: .tokens, grouping: .model, showAllModels: true))
        XCTAssertTrue(agents === cache.data(for: snapshot, metric: .tokens, grouping: .agent, showAllModels: true))

        // A replacement can have the same generation timestamp.
        var updatedDay = day
        updatedDay.tokens.inputTokens = 51
        let updated = cache.data(for: makeSnapshot(days: [updatedDay]), metric: .tokens, grouping: .model)
        let date = try XCTUnwrap(updated.dates.first)
        XCTAssertFalse(original === updated)
        XCTAssertEqual(updated[date]?.tokens, 51)

        let empty = cache.data(for: .empty, metric: .tokens, grouping: .model)
        XCTAssertNil(empty.nearestDate(to: date))
        XCTAssertNil(empty.dateDomain)
    }

    private func model(
        period: String, name: String, tokens: Int64, cost: Double, knownPricing: Bool = true
    ) -> DailyModelUsage {
        DailyModelUsage(
            period: period, agent: "codex", name: name, tokens: TokenTotals(inputTokens: tokens),
            estimatedCost: cost, hasKnownPricing: knownPricing
        )
    }

    private func makeSnapshot(
        days: [DailyUsage] = [],
        models: [DailyModelUsage] = [],
        unattributed: [DailyUnattributedUsage] = [],
        timeZone: String = "UTC"
    ) -> UsageSnapshot {
        UsageSnapshot(
            schemaVersion: UsageSnapshot.currentSchemaVersion,
            generatedAt: Date(timeIntervalSince1970: 1_773_187_200),
            pricingUpdatedAt: nil,
            queryScope: UsageQueryScope(since: "2026-03-08", until: "2026-03-10", timeZone: timeZone, lookbackDays: 7),
            days: days,
            dailyModels: models,
            unattributedUsage: unattributed,
            agents: [],
            models: models.map {
                ModelUsage(agent: $0.agent, name: $0.name, tokens: $0.tokens, estimatedCost: $0.estimatedCost, hasKnownPricing: $0.hasKnownPricing)
            },
            totalTokens: .zero,
            estimatedCost: 0,
            unknownPricingModels: []
        )
    }
}
