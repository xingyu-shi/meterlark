import Combine
import Foundation

enum ChartMetric: String, CaseIterable, Identifiable {
    case tokens
    case cost

    var id: String { rawValue }
}

enum ChartGrouping: String, CaseIterable, Identifiable {
    case agent
    case model

    var id: String { rawValue }
}

struct UsageChartPoint: Identifiable {
    let period: String
    let series: String
    let date: Date
    var tokens: TokenTotals
    var cost: Double

    var id: String { "\(period)::\(series)" }

    func value(for metric: ChartMetric) -> Double {
        metric == .tokens ? Double(tokens.totalTokens) : cost
    }
}

/// The plot, legend, and detail panel share one projection of the snapshot.
/// Pointer events only look up dates in this projection, never rebuild it.
final class UsageChartData {
    static let maxModelSeries = 6
    static let otherSeries = "Other"

    struct Day {
        let period: String
        let date: Date
        let points: [UsageChartPoint]
        let dailyModels: [DailyModelUsage]
        let unattributedUsage: [DailyUnattributedUsage]
        let tokens: Int64
        let cost: Double
        let modelTotalTokens: Int64
        let modelTotalCost: Double
        let hasUnknownPricing: Bool

        fileprivate init(
            period: String,
            date: Date,
            points: [UsageChartPoint],
            dailyModels: [DailyModelUsage],
            unattributedUsage: [DailyUnattributedUsage]
        ) {
            self.period = period
            self.date = date
            self.points = points
            self.dailyModels = dailyModels
            self.unattributedUsage = unattributedUsage
            tokens = points.reduce(TokenTotals.zero) { $0 + $1.tokens }.totalTokens
            cost = points.reduce(0) { $0 + $1.cost }
            let attributed = dailyModels.reduce(TokenTotals.zero) { $0 + $1.tokens }
            modelTotalTokens = unattributedUsage.reduce(attributed) { $0 + $1.tokens }.totalTokens
            modelTotalCost = dailyModels.reduce(0) { $0 + ($1.hasKnownPricing ? $1.estimatedCost : 0) }
                + unattributedUsage.reduce(0) { $0 + $1.estimatedCost }
            hasUnknownPricing = dailyModels.contains { !$0.hasKnownPricing && $0.tokens.totalTokens > 0 }
        }

        func hasUnknownPricing(forAgent agent: String) -> Bool {
            dailyModels.contains { $0.agent == agent && !$0.hasKnownPricing && $0.tokens.totalTokens > 0 }
        }
    }

    let timeZone: TimeZone
    let points: [UsageChartPoint]
    let seriesNames: [String]
    let colorRanks: [String: Int]
    let modelSeriesByName: [String: String]
    let hasOtherModels: Bool
    let dates: [Date]
    let dateDomain: ClosedRange<Date>?
    let peakDate: Date?
    private let daysByDate: [Date: Day]

    subscript(date: Date) -> Day? { daysByDate[date] }

    func nearestDate(to date: Date) -> Date? {
        // At most one entry per reporting day, regardless of series count.
        dates.min { abs($0.timeIntervalSince(date)) < abs($1.timeIntervalSince(date)) }
    }

    private struct Options: Hashable {
        let metric: ChartMetric
        let grouping: ChartGrouping
        let showAllModels: Bool
    }

    /// View-local memoization. The chart menu can toggle between the cached
    /// projections until the source snapshot or its reporting time zone changes.
    final class Cache {
        private var snapshot: UsageSnapshot?
        private var timeZone: TimeZone?
        private var projections: [Options: UsageChartData] = [:]

        func data(
            for snapshot: UsageSnapshot,
            metric: ChartMetric,
            grouping: ChartGrouping,
            showAllModels: Bool = false
        ) -> UsageChartData {
            let timeZone = snapshot.reportingTimeZone
            if self.snapshot != snapshot || self.timeZone != timeZone {
                self.snapshot = snapshot
                self.timeZone = timeZone
                projections.removeAll()
            }
            let options = Options(metric: metric, grouping: grouping, showAllModels: grouping == .model && showAllModels)
            if let data = projections[options] { return data }
            let data = UsageChartData(snapshot: snapshot, timeZone: timeZone, options: options)
            projections[options] = data
            return data
        }
    }

    private init(snapshot: UsageSnapshot, timeZone: TimeZone, options: Options) {
        self.timeZone = timeZone

        var modelTotals: [String: Double] = [:]
        if options.grouping == .model {
            for model in snapshot.models where options.metric == .tokens || model.hasKnownPricing {
                modelTotals[model.name, default: 0] += options.metric == .tokens
                    ? Double(model.tokens.totalTokens) : model.estimatedCost
            }
        }
        let rankedModels = modelTotals.sorted {
            $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
        }.map(\.key)
        let visibleModels = Set(options.showAllModels ? rankedModels : Array(rankedModels.prefix(Self.maxModelSeries)))
        let modelSeriesByName = Dictionary(uniqueKeysWithValues: rankedModels.map {
            ($0, visibleModels.contains($0) ? $0 : Self.otherSeries)
        })
        self.modelSeriesByName = modelSeriesByName
        hasOtherModels = rankedModels.count > Self.maxModelSeries

        let points = Self.makePoints(snapshot: snapshot, timeZone: timeZone, options: options, modelSeriesByName: modelSeriesByName)
        self.points = points
        let seriesNames = Set(points.map(\.series)).sorted()
        self.seriesNames = seriesNames
        let rankedSeries = options.grouping == .agent ? seriesNames : rankedModels
        var colorRanks = Dictionary(uniqueKeysWithValues: rankedSeries.enumerated().map { ($0.element, $0.offset) })
        if options.grouping == .model,
           (!options.showAllModels && hasOtherModels) || !snapshot.unattributedUsage.isEmpty {
            colorRanks[Self.otherSeries] = Self.maxModelSeries
        }
        self.colorRanks = colorRanks

        let dailyModelsByPeriod = Dictionary(grouping: snapshot.dailyModels, by: \.period)
        let unattributedByPeriod = Dictionary(grouping: snapshot.unattributedUsage, by: \.period)
        let pointsByPeriod = Dictionary(grouping: points, by: \.period)
        let days = pointsByPeriod.keys.sorted().compactMap { period -> Day? in
            guard let points = pointsByPeriod[period], let date = points.first?.date else { return nil }
            return Day(
                period: period,
                date: date,
                points: points,
                dailyModels: dailyModelsByPeriod[period] ?? [],
                unattributedUsage: unattributedByPeriod[period] ?? []
            )
        }
        let daysByDate = Dictionary(days.map { ($0.date, $0) }, uniquingKeysWith: { first, _ in first })
        self.daysByDate = daysByDate
        let dates = daysByDate.keys.sorted()
        self.dates = dates
        if let first = dates.first, let last = dates.last {
            let span = max(last.timeIntervalSince(first), 86_400)
            let inset = max(span * 0.04, 43_200)
            dateDomain = first.addingTimeInterval(-inset)...last.addingTimeInterval(inset)
        } else {
            dateDomain = nil
        }
        peakDate = days.max { lhs, rhs in
            options.metric == .tokens ? lhs.tokens < rhs.tokens : lhs.cost < rhs.cost
        }?.date
    }

    private static func makePoints(
        snapshot: UsageSnapshot,
        timeZone: TimeZone,
        options: Options,
        modelSeriesByName: [String: String]
    ) -> [UsageChartPoint] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        var datesByPeriod: [String: Date] = [:]
        func date(for period: String) -> Date {
            if let date = datesByPeriod[period] { return date }
            let date = formatter.date(from: period) ?? .distantPast
            datesByPeriod[period] = date
            return date
        }

        var grouped: [String: UsageChartPoint] = [:]
        func add(period: String, series: String, tokens: TokenTotals, cost: Double) {
            let key = "\(period)::\(series)"
            var point = grouped[key] ?? UsageChartPoint(
                period: period, series: series, date: date(for: period), tokens: .zero, cost: 0
            )
            point.tokens += tokens
            point.cost += cost
            grouped[key] = point
        }

        for item in snapshot.dailyModels where options.metric == .tokens || item.hasKnownPricing {
            let series = options.grouping == .agent ? item.agent : modelSeriesByName[item.name] ?? otherSeries
            add(period: item.period, series: series, tokens: item.tokens, cost: item.hasKnownPricing ? item.estimatedCost : 0)
        }
        for item in snapshot.unattributedUsage {
            guard options.metric == .tokens ? item.tokens.totalTokens > 0 : item.estimatedCost > 0 else { continue }
            let series = options.grouping == .agent ? item.agent : otherSeries
            add(period: item.period, series: series, tokens: item.tokens, cost: item.estimatedCost)
        }
        if grouped.isEmpty {
            return snapshot.days.map {
                UsageChartPoint(period: $0.period, series: "All", date: date(for: $0.period), tokens: $0.tokens, cost: $0.estimatedCost)
            }
        }
        return grouped.values.sorted { $0.period == $1.period ? $0.series < $1.series : $0.period < $1.period }
    }
}

/// Keeps hover and pin state on separate ObservableObject channels so moving
/// the pointer while a day is pinned never re-evaluates the detail panel.
@MainActor
final class UsageChartSelection {
    final class HoverChannel: ObservableObject {
        @Published fileprivate(set) var date: Date?
    }

    final class PinChannel: ObservableObject {
        @Published fileprivate(set) var date: Date?
    }

    let hoverChannel = HoverChannel()
    let pinChannel = PinChannel()

    var hoveredDate: Date? { hoverChannel.date }
    var pinnedDate: Date? { pinChannel.date }
    var isPinned: Bool { pinChannel.date != nil }
    var activeDate: Date? { pinChannel.date ?? hoverChannel.date }

    func hover(_ date: Date?) {
        if hoverChannel.date != date {
            hoverChannel.date = date
        }
    }

    func tap(_ date: Date) {
        if pinChannel.date == date {
            pinChannel.date = nil
            hoverChannel.date = date
        } else {
            pinChannel.date = date
            hoverChannel.date = date
        }
    }

    func unpin() {
        if pinChannel.date != nil { pinChannel.date = nil }
        if hoverChannel.date != nil { hoverChannel.date = nil }
    }

    func clear() {
        unpin()
    }

    func reconcile(validDates: Set<Date>) {
        if let pinned = pinChannel.date, !validDates.contains(pinned) {
            pinChannel.date = nil
        }
        if let hovered = hoverChannel.date, !validDates.contains(hovered) {
            hoverChannel.date = nil
        }
    }
}
