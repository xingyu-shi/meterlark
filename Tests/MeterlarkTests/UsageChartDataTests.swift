import Combine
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

    func testDayPreIndexesDailyModelsAndUnattributedUsageIncludingUnpricedModels() throws {
        let period = "2026-03-08"
        let snapshot = makeSnapshot(models: [
            model(period: period, name: "priced", tokens: 5, cost: 3),
            model(period: period, name: "unpriced", tokens: 9, cost: 1, knownPricing: false)
        ], unattributed: [
            DailyUnattributedUsage(period: period, agent: "codex", tokens: TokenTotals(inputTokens: 2), estimatedCost: 4)
        ])
        let cache = UsageChartData.Cache()
        let cost = cache.data(for: snapshot, metric: .cost, grouping: .model)
        let date = try XCTUnwrap(cost.dates.first)
        let day = try XCTUnwrap(cost[date])

        XCTAssertEqual(day.dailyModels.count, 2)
        XCTAssertEqual(day.unattributedUsage.count, 1)
        XCTAssertEqual(day.modelTotalTokens, 16)
        XCTAssertEqual(day.modelTotalCost, 7)
        XCTAssertTrue(day.hasUnknownPricing)

        let pricedOnly = cache.data(
            for: makeSnapshot(models: [model(period: period, name: "priced", tokens: 5, cost: 3)]),
            metric: .cost,
            grouping: .model
        )
        let pricedDate = try XCTUnwrap(pricedOnly.dates.first)
        XCTAssertFalse(try XCTUnwrap(pricedOnly[pricedDate]).hasUnknownPricing)
    }

    @MainActor
    func testUsageChartSelectionChannelsAndPinSwitching() {
        let selection = UsageChartSelection()
        let day1 = Date(timeIntervalSince1970: 1_773_000_000)
        let day2 = day1.addingTimeInterval(86_400)
        let day3 = day2.addingTimeInterval(86_400)

        var pinEvents = 0
        let cancellable = selection.pinChannel.objectWillChange.sink {
            pinEvents += 1
        }
        defer { cancellable.cancel() }

        selection.hover(day1)
        XCTAssertEqual(selection.hoveredDate, day1)
        XCTAssertNil(selection.pinnedDate)
        XCTAssertEqual(selection.activeDate, day1)
        XCTAssertEqual(pinEvents, 0)

        selection.hover(nil)
        XCTAssertNil(selection.hoveredDate)
        XCTAssertNil(selection.activeDate)
        XCTAssertEqual(pinEvents, 0)

        selection.tap(day1)
        XCTAssertTrue(selection.isPinned)
        XCTAssertEqual(selection.pinnedDate, day1)
        XCTAssertEqual(selection.hoveredDate, day1)
        XCTAssertEqual(selection.activeDate, day1)
        XCTAssertEqual(pinEvents, 1)

        // Hovering another day while pinned updates only the hover channel.
        selection.hover(day2)
        XCTAssertEqual(selection.hoveredDate, day2)
        XCTAssertEqual(selection.pinnedDate, day1)
        XCTAssertEqual(selection.activeDate, day1)
        XCTAssertEqual(pinEvents, 1)

        // Tapping a different day switches the pin directly without unpinning.
        selection.tap(day2)
        XCTAssertTrue(selection.isPinned)
        XCTAssertEqual(selection.pinnedDate, day2)
        XCTAssertEqual(selection.hoveredDate, day2)
        XCTAssertEqual(pinEvents, 2)

        // Tapping the same pinned day unpins and leaves hover on that day.
        selection.tap(day2)
        XCTAssertFalse(selection.isPinned)
        XCTAssertNil(selection.pinnedDate)
        XCTAssertEqual(selection.hoveredDate, day2)
        XCTAssertEqual(selection.activeDate, day2)

        selection.tap(day1)
        selection.unpin()
        XCTAssertNil(selection.pinnedDate)
        XCTAssertNil(selection.hoveredDate)
        XCTAssertNil(selection.activeDate)

        selection.tap(day1)
        selection.hover(day2)
        selection.reconcile(validDates: [day1, day3])
        XCTAssertEqual(selection.pinnedDate, day1)
        XCTAssertNil(selection.hoveredDate)

        selection.reconcile(validDates: [day3])
        XCTAssertNil(selection.pinnedDate)
        XCTAssertNil(selection.hoveredDate)
    }

    func testDayHasUnknownPricingByAgentDistinguishesPricedAndUnpricedAgents() {
        let priced = DailyModelUsage(
            period: "2026-03-10",
            agent: "codex",
            name: "gpt-6.2-sol",
            tokens: TokenTotals(inputTokens: 1_000),
            estimatedCost: 2.5,
            hasKnownPricing: true
        )
        let unknown = DailyModelUsage(
            period: "2026-03-10",
            agent: "pi",
            name: "deepseek-flash",
            tokens: TokenTotals(inputTokens: 5_000),
            estimatedCost: 0,
            hasKnownPricing: false
        )
        let snapshot = makeSnapshot(models: [priced, unknown])
        let data = UsageChartData.Cache().data(for: snapshot, metric: .tokens, grouping: .agent)
        guard let date = data.dates.first, let day = data[date] else {
            return XCTFail("Expected chart day for 2026-03-10")
        }

        XCTAssertTrue(day.hasUnknownPricing)
        XCTAssertTrue(day.hasUnknownPricing(forAgent: "pi"))
        XCTAssertFalse(day.hasUnknownPricing(forAgent: "codex"))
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
