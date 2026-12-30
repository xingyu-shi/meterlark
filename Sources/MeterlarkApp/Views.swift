import AppKit
import Charts
import SwiftUI

private extension View {
    func numericValueTransition<Value: Equatable>(value: Value, duration: Double = 0.32) -> some View {
        contentTransition(.numericText())
            .animation(.easeOut(duration: duration), value: value)
    }
}

private enum ChartMotion {
    static let panelResize = PopoverMotion.swiftUIResize
    static let chartUpdate = Animation.easeInOut(duration: 0.30)
    static let hoverGlide = Animation.interactiveSpring(response: 0.15, dampingFraction: 0.88)
    static let pinGlide = Animation.spring(response: 0.24, dampingFraction: 0.86)
    static let hoverFade = Animation.easeOut(duration: 0.13)
    static let previewSwap = Animation.easeOut(duration: 0.16)
}

@MainActor
private final class PopoverHeightDriverStore: ObservableObject {
    let driver = PopoverHeightDriver()
}

private struct PopoverAnimatedFrame<Content: View>: View {
    @ObservedObject var driver: PopoverHeightDriver
    let width: CGFloat
    let targetHeight: Double
    let isWindowManaged: Bool
    let content: Content

    init(
        driver: PopoverHeightDriver,
        width: CGFloat,
        targetHeight: Double,
        isWindowManaged: Bool,
        @ViewBuilder content: () -> Content
    ) {
        self.driver = driver
        self.width = width
        self.targetHeight = targetHeight
        self.isWindowManaged = isWindowManaged
        self.content = content()
    }

    var body: some View {
        let activeHeight = isWindowManaged ? (driver.displayedHeight ?? targetHeight) : targetHeight
        content
            .frame(width: width, height: CGFloat(activeHeight), alignment: .top)
    }
}

private struct DetailPanelNaturalHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct DashboardPreviewView: View {
    @ObservedObject var store: MonitorStore
    @ObservedObject var draft: DashboardLayoutDraft
    let onHeightChange: (Double) -> Void

    var body: some View {
        MonitorPopover(
            store: store,
            layoutOverride: draft.layout,
            popoverHeightOverride: draft.popoverHeight,
            showsSettingsMenu: false,
            editingDraft: draft,
            onHeightChange: onHeightChange
        )
    }
}

struct MonitorPopover: View {
    @ObservedObject var store: MonitorStore
    let appUpdater: AppUpdater?
    let onOpenSettings: (() -> Void)?
    let layoutOverride: DashboardLayout?
    let popoverHeightOverride: Double?
    let showsSettingsMenu: Bool
    let editingDraft: DashboardLayoutDraft?
    let onHeightChange: ((Double) -> Void)?
    @State private var chartMetric: ChartMetric = .tokens
    @State private var chartGrouping: ChartGrouping = .model
    @State private var showAllModels = false
    @State private var usageChartCache = UsageChartData.Cache()
    @State private var isNotificationFeedPresented = false
    @State private var measuredContentHeight: Double?
    @State private var maximumVisibleHeight: Double?
    @State private var isHostWindowVisible = true
    @StateObject private var componentDrag = DashboardPreviewDragState()
    @StateObject private var heightDriverStore = PopoverHeightDriverStore()

    init(
        store: MonitorStore,
        appUpdater: AppUpdater? = nil,
        onOpenSettings: (() -> Void)? = nil,
        layoutOverride: DashboardLayout? = nil,
        popoverHeightOverride: Double? = nil,
        showsSettingsMenu: Bool = true,
        editingDraft: DashboardLayoutDraft? = nil,
        onHeightChange: ((Double) -> Void)? = nil
    ) {
        self.store = store
        self.appUpdater = appUpdater
        self.onOpenSettings = onOpenSettings
        self.layoutOverride = layoutOverride
        self.popoverHeightOverride = popoverHeightOverride
        self.showsSettingsMenu = showsSettingsMenu
        self.editingDraft = editingDraft
        self.onHeightChange = onHeightChange
    }

    private var copy: L10n { L10n(language: store.settings.language) }

    private var preferredColorScheme: ColorScheme? {
        switch store.settings.appearance {
        case .automatic: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var body: some View {
        PopoverAnimatedFrame(
            driver: heightDriverStore.driver,
            width: CGFloat(store.settings.interfaceTextSize.popoverWidth),
            targetHeight: resolvedPopoverHeight,
            isWindowManaged: onHeightChange == nil
        ) {
            ScrollView(.vertical, showsIndicators: shouldShowScrollIndicator) {
                VStack(alignment: .leading, spacing: CGFloat(store.settings.interfaceTextSize.sectionSpacing)) {
                    header
                    if let appUpdater {
                        AppUpdateNotice(updater: appUpdater, copy: copy)
                            .transition(.opacity)
                    }
                    ForEach(store.visibleDashboardComponents(for: layoutOverride)) { component in
                        if let editingDraft {
                            EditableDashboardComponent(component: component, draft: editingDraft, drag: componentDrag, copy: copy) {
                                dashboardComponentView(component)
                            }
                        } else {
                            dashboardComponentView(component)
                        }
                    }
                    footer
                }
                .coordinateSpace(name: DashboardPreviewDragState.coordinateSpace)
                .onPreferenceChange(DashboardComponentFramesKey.self) { frames in
                    if componentDrag.frames != frames { componentDrag.frames = frames }
                }
                .padding(CGFloat(store.settings.interfaceTextSize.contentPadding))
                .background {
                    GeometryReader { geometry in
                        Color.clear.preference(
                            key: PopoverContentHeightKey.self,
                            value: ceil(geometry.size.height)
                        )
                    }
                }
            }
        }
        .background(AppSurfaceBackground(style: store.settings.surfaceStyle))
        .background(WindowAppearanceBridge(
            appearance: store.settings.appearance,
            surfaceStyle: store.settings.surfaceStyle
        ))
        .preferredColorScheme(preferredColorScheme)
        .appInterfaceTextSize(store.settings.interfaceTextSize)
        .environment(\.appSurfaceStyle, store.settings.surfaceStyle)
        .background(PopoverWindowSizer(
            // The dashboard layout preview window is resized by its owner.
            windowHeight: onHeightChange == nil ? resolvedPopoverHeight : nil,
            heightDriver: onHeightChange == nil ? heightDriverStore.driver : nil,
            onVisibilityChange: { visible in
                if isHostWindowVisible != visible {
                    isHostWindowVisible = visible
                }
            }
        ) { height in
            if maximumVisibleHeight != height {
                maximumVisibleHeight = height
            }
        })
        .onPreferenceChange(PopoverContentHeightKey.self) { height in
            if height > 0, height.isFinite, measuredContentHeight != Double(height) {
                measuredContentHeight = Double(height)
            }
        }
        .onChange(of: resolvedPopoverHeight) { height in onHeightChange?(height) }
    }

    private var resolvedPopoverHeight: Double {
        store.effectivePopoverHeight(
            for: layoutOverride,
            storedHeight: popoverHeightOverride,
            contentHeight: measuredContentHeight,
            maximumVisibleHeight: maximumVisibleHeight
        )
    }

    private var shouldShowScrollIndicator: Bool {
        (measuredContentHeight ?? store.effectivePopoverHeight(
            for: layoutOverride,
            storedHeight: MonitorSettings.compactPopoverHeight
        )) > resolvedPopoverHeight + 1
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                BrandMark(size: 23)
                Text(store.primaryCostTitle)
                    .appFont(.display)
                    .foregroundStyle(
                        store.budgetStatus.isAlerting
                            ? Color.alert
                            : (store.budgetStatus.hasUncertainPricing ? Color.warning : Color.bone)
                    )
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .numericValueTransition(value: store.primaryCostTitle)
                    .animation(.easeOut(duration: 0.2), value: store.budgetStatus.needsAttention)
                    .accessibilityLabel("\(copy.apiEquivalentEstimate), \(store.isPrimaryCostUnknown ? copy.unknown : store.primaryCostTitle)")
                Spacer()
                statusMark
                if store.settings.notificationFeedEnabled {
                    NotificationBellButton(
                        store: store,
                        isPresented: $isNotificationFeedPresented
                    )
                }
                if showsSettingsMenu {
                    settingsMenu
                }
            }
            HStack(alignment: .center, spacing: 6) {
                Text(copy.apiEquivalentEstimate)
                    .appFont(.caption)
                    .foregroundStyle(Color.muted)
                    .lineLimit(1)
                PricingStatusBadge(
                    snapshot: store.snapshot,
                    unknownPricingModels: store.budgetStatus.unknownPricingModels,
                    pricingIsStale: store.pricingStatusIsStale(relativeTo: Date()),
                    pricingComposition: store.pricingCatalogComposition,
                    pricingProviderDisplayNames: store.modelCatalogProviderDisplayNames,
                    onUpdatePricing: store.updatePricingNow,
                    language: store.settings.language
                )
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Image(systemName: "clock")
                        .appFont(.metadataEmphasis)
                    lastUpdatedLabel
                }
                .appFont(.caption)
                .foregroundStyle(Color.muted)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            }
            if case let .failed(message) = store.phase {
                Text(message)
                    .appFont(.caption)
                    .foregroundStyle(Color.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.22), value: store.phase)
        .zIndex(100)
    }

    private var statusMark: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(store.phase.isHealthy ? Color.signal : Color.warning)
                .frame(width: 7, height: 7)
            Text(store.statusText)
                .appFont(.metadataEmphasis)
                .foregroundStyle(store.phase.isHealthy ? Color.signal : Color.warning)
        }
        .animation(.easeOut(duration: 0.22), value: store.phase)
        .help(copy.statusHelp)
    }

    @ViewBuilder
    private func dashboardComponentView(_ component: DashboardLayoutComponent) -> some View {
        switch component.kind {
        case .builtIn(.summary):
            let model = DashboardAdapters.summaryGrid(snapshot: store.snapshot, copy: copy)
            let columns = store.dashboardComponentColumns(for: component, layout: layoutOverride) ?? model.columns
            MetricGrid(model: MetricGridModel(columns: columns, tiles: model.tiles) ?? model)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        case .builtIn(.budget):
            budgetSection
        case .builtIn(.daily):
            dailySection
        case .builtIn(.modelCatalog):
            ModelCatalogDashboardView(store: store)
        case let .pluginBlock(pluginID, blockID, _, _, _):
            if let snapshot = store.pluginStates.first(where: { $0.id == pluginID }) {
                PluginDashboardComponentView(
                    snapshot: snapshot,
                    blockID: blockID,
                    title: component.title,
                    columns: store.dashboardComponentColumns(for: component, layout: layoutOverride),
                    language: store.settings.language
                )
            }
        }
    }

    @ViewBuilder
    private var lastUpdatedLabel: some View {
        if store.snapshot.generatedAt == .distantPast {
            Text(store.lastUpdatedText)
                .monospacedDigit()
        } else if isHostWindowVisible {
            TimelineView(RelativeTimeTimelineSchedule(referenceDate: store.snapshot.generatedAt)) { context in
                Text("\(copy.updated) \(store.lastUpdatedText(relativeTo: context.date))")
                    .monospacedDigit()
            }
        } else {
            Text("\(copy.updated) \(store.lastUpdatedText)")
                .monospacedDigit()
        }
    }

    @ViewBuilder
    private var pricingStatusLabel: some View {
        if store.snapshot.pricingUpdatedAt == nil {
            Text(store.pricingStatusText)
                .foregroundStyle(Color.muted)
                .monospacedDigit()
        } else if let pricingUpdatedAt = store.snapshot.pricingUpdatedAt, isHostWindowVisible {
            TimelineView(RelativeTimeTimelineSchedule(referenceDate: pricingUpdatedAt)) { context in
                Text(store.pricingStatusText(relativeTo: context.date))
                    .foregroundStyle(store.pricingStatusIsStale(relativeTo: context.date) ? Color.warning : Color.muted)
                    .monospacedDigit()
            }
        } else {
            Text(store.pricingStatusText)
                .foregroundStyle(store.pricingStatusIsStale(relativeTo: Date()) ? Color.warning : Color.muted)
                .monospacedDigit()
        }
    }

    private var settingsMenu: some View {
        SettingsMenuButton(
            store: store,
            appUpdater: appUpdater,
            onOpenSettings: onOpenSettings,
            copy: copy
        )
    }

    private var lookbackMenu: some View {
        LookbackMenuButton(
            selectedDays: store.settings.lookbackDays,
            label: lookbackLabel(store.settings.lookbackDays),
            copy: copy,
            labelForDays: lookbackLabel,
            onSelect: store.setLookbackDays
        )
    }

    private var dailySection: some View {
        let data = usageChartCache.data(
            for: store.snapshot,
            metric: chartMetric,
            grouping: chartGrouping,
            showAllModels: showAllModels
        )
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(copy.usageByDay)
                        .appFont(.section)
                        .foregroundStyle(Color.bone)
                        .textCase(.uppercase)
                        .tracking(1.2)
                    Text("\(copy.dailyTotals) · \(chartGrouping.byLocalizedTitle(copy))")
                        .appFont(.metadata)
                        .foregroundStyle(Color.muted)
                }
                Spacer()
                HStack(spacing: 8) {
                    lookbackMenu
                    ChartViewMenu(
                        metric: $chartMetric,
                        grouping: $chartGrouping,
                        showAllModels: $showAllModels,
                        hasOtherModels: data.hasOtherModels,
                        language: store.settings.language
                    )
                }
            }
            UsageByDayChart(
                snapshot: store.snapshot,
                data: data,
                metric: chartMetric,
                grouping: chartGrouping,
                showAllModels: $showAllModels,
                periodLabel: lookbackLabel(store.settings.lookbackDays),
                language: store.settings.language,
                pricingProviderDisplayNames: store.modelCatalogProviderDisplayNames,
                pricingDetails: { modelName in
                    store.pricingDetails(for: modelName)
                }
            )
        }
    }

    private var budgetSection: some View {
        ProgressList(
            model: DashboardAdapters.budgetList(
                status: store.budgetStatus,
                alertLabel: copy.budgetAlertLabel(
                    MonitorSettings.budgetAlertThresholdPercentage(store.settings.budgetAlertThreshold)
                ),
                copy: copy
            )
        )
    }

    private var footer: some View {
        VStack(spacing: 10) {
            Divider().overlay(Color.line)
            HStack(spacing: 8) {
                Button {
                    store.refreshNow()
                } label: {
                    Label(copy.refreshUsage, systemImage: "arrow.clockwise")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(store.phase == .refreshing || store.phase == .updatingPricing)

            }
            HStack {
                HStack(spacing: 4) {
                    Image(systemName: "tag")
                    pricingStatusLabel
                }
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: "arrow.clockwise")
                    Text("\(copy.autoRefreshShort) · \(intervalLabel(store.settings.refreshInterval))")
                }
            }
            .appFont(.metadata)
            .foregroundStyle(Color.muted)
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .appFont(.sectionSubtitle)
            .foregroundStyle(Color.bone)
            .textCase(.uppercase)
            .tracking(1.1)
    }

    private func intervalLabel(_ interval: TimeInterval) -> String {
        interval >= 60 ? "\(Int(interval / 60)) \(copy.minutes)" : "\(Int(interval)) \(copy.seconds)"
    }

    private func lookbackLabel(_ days: Int) -> String {
        switch days {
        case 1: return copy.today
        case MonitorSettings.calendarMonthLookback: return copy.currentMonth
        default: return "\(days) \(copy.days)"
        }
    }

}

private struct EmptyRow: View {
    let text: String

    var body: some View {
        Text(text)
            .appFont(.caption)
            .foregroundStyle(Color.muted)
            .padding(.vertical, 4)
    }
}

private struct SettingsMenuButton: View {
    @ObservedObject var store: MonitorStore
    let appUpdater: AppUpdater?
    let onOpenSettings: (() -> Void)?
    let copy: L10n
    @State private var isHovering = false

    var body: some View {
        Menu {
            Button(action: store.showDashboardLayoutSettings) {
                Label(copy.customizeDashboardLayout, systemImage: "rectangle.3.group")
            }
            if let onOpenSettings {
                Button(action: onOpenSettings) {
                    Label(copy.settingsCommand, systemImage: "gearshape")
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            Divider()
            if let appUpdater {
                CheckForAppUpdatesButton(updater: appUpdater, copy: copy)
            }
            Button(action: store.showAbout) {
                Label(copy.aboutApp, systemImage: "info.circle")
            }
            Divider()
            Button(role: .destructive) {
                NSApplication.shared.terminate(nil)
            } label: {
                Label(copy.quitApp, systemImage: "power")
            }
            .keyboardShortcut("q", modifiers: .command)
        } label: {
            Image(systemName: "gearshape")
                .appFont(.bodyEmphasis)
                .foregroundStyle(isHovering ? Color.bone : Color.muted)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isHovering ? AppWindowTheme.accent.opacity(0.11) : .clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
        .help(copy.settingsLabel)
        .accessibilityLabel(copy.settingsLabel)
    }
}

private struct LookbackMenuButton: View {
    let selectedDays: Int
    let label: String
    let copy: L10n
    let labelForDays: (Int) -> String
    let onSelect: (Int) -> Void
    @State private var isHovering = false

    var body: some View {
        Menu {
            Picker(copy.lookback, selection: Binding(
                get: { selectedDays },
                set: onSelect
            )) {
                ForEach(MonitorSettings.allowedLookbackDays, id: \.self) { days in
                    Text(labelForDays(days)).tag(days)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                Text(label)
                Image(systemName: "chevron.down")
                    .appFont(.chartControlChevron)
            }
            .appFont(.metadataEmphasis)
            .foregroundStyle(isHovering ? Color.bone : Color.muted)
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovering ? AppWindowTheme.accent.opacity(0.11) : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
        .help(copy.lookback)
        .accessibilityLabel(copy.lookback)
        .accessibilityValue(label)
    }
}

private struct ChartViewMenu: View {
    @Binding var metric: ChartMetric
    @Binding var grouping: ChartGrouping
    @Binding var showAllModels: Bool
    let hasOtherModels: Bool
    let language: AppLanguage
    @State private var isHovering = false

    private var copy: L10n { L10n(language: language) }

    var body: some View {
        Menu {
            Section(copy.metric) {
                Picker(selection: $metric) {
                    Text(copy.tokens).tag(ChartMetric.tokens)
                    Text(copy.cost).tag(ChartMetric.cost)
                } label: {
                    Label(metric.localizedTitle(copy), systemImage: "chart.bar.xaxis")
                }
                .pickerStyle(.menu)
            }
            Section(copy.breakdown) {
                Picker(selection: $grouping) {
                    Text(copy.byAgent).tag(ChartGrouping.agent)
                    Text(copy.byModel).tag(ChartGrouping.model)
                } label: {
                    Label(grouping.byLocalizedTitle(copy), systemImage: "square.grid.2x2")
                }
                .pickerStyle(.menu)
                if grouping == .model {
                    Button {
                        withAnimation(ChartMotion.panelResize) {
                            showAllModels.toggle()
                        }
                    } label: {
                        Label(
                            showAllModels ? copy.collapseOtherModels : copy.expandOtherModels,
                            systemImage: showAllModels ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
                        )
                    }
                    .disabled(!hasOtherModels)
                }
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "chart.bar.xaxis")
                    .appFont(.chartControlIcon)
                Text("\(metric.localizedTitle(copy)) / \(grouping.localizedTitle(copy))")
                    .appFont(.captionEmphasis)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .appFont(.chartControlChevron)
            }
            .foregroundStyle(Color.bone)
            .padding(.horizontal, 10)
            .appControlHeight()
            .background(
                ZStack {
                    AppSurfacePanelBackground()
                    if isHovering {
                        AppWindowTheme.primary.opacity(0.05)
                    }
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(isHovering ? AppWindowTheme.primary.opacity(0.24) : Color.line, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
        .help(copy.chartView)
        .accessibilityLabel(copy.chartView)
    }
}

private extension ChartMetric {
    func localizedTitle(_ copy: L10n) -> String {
        self == .tokens ? copy.tokens : copy.cost
    }

    func localizedAxisTitle(_ copy: L10n) -> String {
        self == .tokens ? copy.tokensShort : "$"
    }

    func value(for model: DailyModelUsage) -> Double {
        self == .tokens ? Double(model.tokens.totalTokens) : model.estimatedCost
    }
}

private extension ChartGrouping {
    var title: String { self == .agent ? "Agent" : "Model" }

    func localizedTitle(_ copy: L10n) -> String {
        self == .agent ? copy.agent : copy.model
    }

    func byLocalizedTitle(_ copy: L10n) -> String {
        self == .agent ? copy.byAgent : copy.byModel
    }
}

@MainActor
private final class SelectionStore: ObservableObject {
    let selection = UsageChartSelection()
}

private struct ChartAnimationKey: Equatable {
    let generatedAt: Date
    let metric: ChartMetric
    let grouping: ChartGrouping
    let showAllModels: Bool
    let dateCount: Int
    let pointCount: Int
}

private struct UsageByDayChart: View {
    let snapshot: UsageSnapshot
    let data: UsageChartData
    let metric: ChartMetric
    let grouping: ChartGrouping
    @Binding var showAllModels: Bool
    let periodLabel: String
    let language: AppLanguage
    let pricingProviderDisplayNames: [String: String]
    let pricingDetails: (String) -> PricingCatalogMatch?
    @Environment(\.interfaceTextSize) private var interfaceTextSize
    // Only the overlay and the detail panel observe pointer and pin changes.
    @StateObject private var selectionStore = SelectionStore()

    private var selection: UsageChartSelection { selectionStore.selection }
    private var copy: L10n { L10n(language: language) }
    private var accentColor: Color { metric == .tokens ? Color.signal : Color.warning }
    private var chartAnimationKey: ChartAnimationKey {
        ChartAnimationKey(
            generatedAt: snapshot.generatedAt,
            metric: metric,
            grouping: grouping,
            showAllModels: showAllModels,
            dateCount: data.dates.count,
            pointCount: data.points.count
        )
    }

    private var reportingCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = data.timeZone
        return calendar
    }

    private var chartAxisDateFormat: Date.FormatStyle {
        Date.FormatStyle(
            date: .omitted,
            time: .omitted,
            locale: .current,
            calendar: reportingCalendar,
            timeZone: data.timeZone
        ).month(.abbreviated).day()
    }

    var body: some View {
        let palette: [Color] = [.signal, .warning, .blue, .pink, .purple, .cyan, .gray]
        let colors = data.colorRanks.mapValues { palette[$0 % palette.count] }
        VStack(alignment: .leading, spacing: 8) {
            summary
            if let domain = data.dateDomain {
                Chart(data.points) { point in
                    BarMark(
                        x: .value("Date", point.date),
                        y: .value(metric.localizedAxisTitle(copy), point.value(for: metric))
                    )
                    .foregroundStyle(by: .value(grouping.title, point.series))
                    .cornerRadius(2)
                }
                .chartXScale(domain: domain)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                        AxisGridLine().foregroundStyle(Color.line)
                        AxisTick().foregroundStyle(Color.line)
                        AxisValueLabel(format: chartAxisDateFormat)
                            .font(AppTypography(textSize: interfaceTextSize).font(for: .metadata))
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { _ in
                        AxisGridLine().foregroundStyle(Color.line)
                        AxisValueLabel(format: FloatingPointFormatStyle<Double>.number.notation(.compactName))
                            .font(AppTypography(textSize: interfaceTextSize).font(for: .metadata))
                    }
                }
                .chartLegend(.hidden)
                .environment(\.calendar, reportingCalendar)
                .environment(\.timeZone, data.timeZone)
                .chartForegroundStyleScale(
                    domain: data.seriesNames,
                    range: data.seriesNames.map { colors[$0] ?? Color.signal }
                )
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        if #available(macOS 14.0, *), let plotFrame = proxy.plotFrame {
                            let plot = geometry[plotFrame]
                            UsageChartInteractionOverlay(
                                hoverChannel: selection.hoverChannel,
                                pinChannel: selection.pinChannel,
                                selection: selection,
                                data: data,
                                proxy: proxy,
                                plotWidth: plot.width,
                                plotHeight: plot.height,
                                accentColor: accentColor
                            )
                            .frame(width: plot.width, height: plot.height)
                            .position(x: plot.midX, y: plot.midY)
                        }
                    }
                }
                .frame(height: CGFloat(interfaceTextSize.chartHeight))
                .padding(10)
                .background(AppSurfacePanelBackground())
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .animation(ChartMotion.chartUpdate, value: chartAnimationKey)
            } else {
                EmptyChart(text: copy.waitingRefresh)
            }
            legend(colors: colors)
            UsageChartDetailPanel(
                pinChannel: selection.pinChannel,
                selection: selection,
                snapshot: snapshot,
                data: data,
                metric: metric,
                grouping: grouping,
                periodLabel: periodLabel,
                colors: colors,
                language: language,
                pricingProviderDisplayNames: pricingProviderDisplayNames,
                pricingDetails: pricingDetails
            )
        }
        .onChange(of: data.dates) { dates in
            // Preserve a pinned day across refreshes and chart mode toggles
            // unless it fell out of the range.
            withAnimation(ChartMotion.panelResize) {
                selection.reconcile(validDates: Set(dates))
            }
        }
    }

    private var summary: some View {
        HStack(spacing: 8) {
            ChartSummaryTile(
                title: metric == .tokens ? copy.totalTokens : copy.totalCost,
                value: totalValue,
                accent: metric == .tokens ? .signal : .warning,
                emphasis: true
            )
            ChartSummaryTile(title: copy.peakDay, value: peakValue, accent: Color.bone)
            ChartSummaryTile(
                title: grouping == .model ? copy.models : copy.agents,
                value: seriesCountValue,
                accent: Color.muted
            )
            if metric == .tokens {
                ChartSummaryTile(
                    title: copy.totalCost,
                    value: secondaryValue { isTotalCostUnknown ? "—" : Currency.format(snapshot.estimatedCost) },
                    accent: Color.warning,
                    emphasis: true
                )
            } else {
                ChartSummaryTile(
                    title: copy.totalTokens,
                    value: secondaryValue { NumberFormat.compact(snapshot.totalTokens.totalTokens) },
                    accent: Color.signal,
                    emphasis: true
                )
            }
        }
    }

    private var isTotalCostUnknown: Bool {
        snapshot.hasData
            && snapshot.estimatedCost <= 0
            && snapshot.totalTokens.totalTokens > 0
            && !snapshot.liveUnknownPricingModels.isEmpty
    }

    private var totalValue: String {
        // UsageSnapshot is the canonical total for the queried range. Do not
        // re-sum presentation points here: model grouping may filter or merge
        // rows, while the budget resolver intentionally uses this same source.
        guard snapshot.hasData else { return "—" }
        if metric == .tokens {
            return NumberFormat.compact(snapshot.totalTokens.totalTokens)
        }
        return isTotalCostUnknown ? "—" : Currency.format(snapshot.estimatedCost)
    }

    private var seriesCountValue: String {
        snapshot.hasData ? "\(data.seriesNames.count)" : "—"
    }

    private func secondaryValue(_ format: () -> String) -> String {
        snapshot.hasData ? format() : "—"
    }

    private var peakValue: String {
        guard snapshot.hasData, let peak = data.peakDate else { return "—" }
        return ChartDate.display(peak, timeZone: data.timeZone)
    }

    private func legend(colors: [String: Color]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 6) {
            ForEach(data.seriesNames, id: \.self) { name in
                let label = Label(name, systemImage: "circle.fill")
                    .appFont(.metadata)
                    .foregroundStyle(colors[name] ?? Color.signal)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(name)
                    .accessibilityLabel(name)
                if name == UsageChartData.otherSeries, !showAllModels, data.hasOtherModels {
                    Button {
                        withAnimation(ChartMotion.panelResize) {
                            showAllModels = true
                        }
                    } label: { label }
                        .buttonStyle(.plain)
                        .help(copy.expandOtherModels)
                } else {
                    label
                }
            }
        }
        .animation(ChartMotion.panelResize, value: data.seriesNames)
    }
}

private struct UsageChartInteractionOverlay: View {
    @ObservedObject var hoverChannel: UsageChartSelection.HoverChannel
    @ObservedObject var pinChannel: UsageChartSelection.PinChannel
    let selection: UsageChartSelection
    let data: UsageChartData
    let proxy: ChartProxy
    let plotWidth: CGFloat
    let plotHeight: CGFloat
    let accentColor: Color

    @State private var hoverX: CGFloat?
    @State private var isHoverVisible = false
    @State private var pinnedX: CGFloat?
    @State private var isPinVisible = false

    private var isPinned: Bool { pinChannel.date != nil }

    private var bandWidth: CGFloat {
        let count = data.dates.count
        guard count > 0, plotWidth > 0 else { return 16 }
        if count >= 2,
           let firstX = proxy.position(forX: data.dates[0]),
           let secondX = proxy.position(forX: data.dates[1]) {
            return min(28, max(10, abs(secondX - firstX)))
        }
        return min(28, max(10, plotWidth / CGFloat(count)))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .contentShape(Rectangle())
            hoverIndicator
            pinnedIndicator
        }
        .frame(width: plotWidth, height: plotHeight, alignment: .topLeading)
        .onAppear {
            syncPin(with: pinChannel.date, animated: false)
            syncHover(with: hoverChannel.date, animated: false)
        }
        .onChange(of: hoverChannel.date) { date in
            syncHover(with: date, animated: true)
        }
        .onChange(of: pinChannel.date) { date in
            syncPin(with: date, animated: true)
            syncHover(with: hoverChannel.date, animated: true)
        }
        .onChange(of: plotWidth) { _ in
            syncPin(with: pinChannel.date, animated: false)
            syncHover(with: hoverChannel.date, animated: false)
        }
        .onChange(of: data.dates) { _ in
            syncPin(with: pinChannel.date, animated: false)
            syncHover(with: hoverChannel.date, animated: false)
        }
        .onContinuousHover { phase in
            switch phase {
            case let .active(location): selection.hover(nearestDate(atX: location.x))
            case .ended: selection.hover(nil)
            }
        }
        .onTapGesture(coordinateSpace: .local) { location in
            // Resolve the click itself instead of relying on a hover update
            // having already arrived for the clicked day.
            if let date = nearestDate(atX: location.x) {
                withAnimation(ChartMotion.panelResize) {
                    selection.tap(date)
                }
            }
        }
    }

    private var hoverIndicator: some View {
        let x = hoverX ?? 0
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.bone.opacity(isPinned ? 0.045 : 0.075))
                .frame(width: bandWidth, height: plotHeight)
                .offset(x: x - bandWidth / 2)
            Path { path in
                path.move(to: CGPoint(x: 0.5, y: 0))
                path.addLine(to: CGPoint(x: 0.5, y: plotHeight))
            }
            .stroke(
                Color.bone.opacity(isPinned ? 0.42 : 0.72),
                style: StrokeStyle(lineWidth: 1, dash: [4, 3])
            )
            .frame(width: 1, height: plotHeight)
            .offset(x: x - 0.5)
            if !isPinned {
                Circle()
                    .fill(accentColor)
                    .frame(width: 5, height: 5)
                    .offset(x: x - 2.5, y: -1)
            }
        }
        .opacity(isHoverVisible && hoverX != nil ? 1 : 0)
        .allowsHitTesting(false)
    }

    private var pinnedIndicator: some View {
        let x = pinnedX ?? 0
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(accentColor.opacity(0.11))
                .frame(width: bandWidth, height: plotHeight)
                .offset(x: x - bandWidth / 2)
            Rectangle()
                .fill(accentColor.opacity(0.82))
                .frame(width: 1.5, height: plotHeight)
                .offset(x: x - 0.75)
            Circle()
                .fill(accentColor)
                .overlay(Circle().stroke(Color.panel, lineWidth: 1))
                .frame(width: 6, height: 6)
                .offset(x: x - 3, y: -1)
        }
        .opacity(isPinVisible && pinnedX != nil ? 1 : 0)
        .allowsHitTesting(false)
    }

    private func syncHover(with date: Date?, animated: Bool) {
        guard let date, date != pinChannel.date, data[date] != nil, let x = proxy.position(forX: date) else {
            if isHoverVisible {
                if animated {
                    withAnimation(ChartMotion.hoverFade) { isHoverVisible = false }
                } else {
                    isHoverVisible = false
                }
            }
            return
        }
        if !isHoverVisible || hoverX == nil || !animated {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                hoverX = x
            }
            if animated {
                withAnimation(ChartMotion.hoverFade) { isHoverVisible = true }
            } else {
                isHoverVisible = true
            }
        } else {
            withAnimation(ChartMotion.hoverGlide) {
                hoverX = x
            }
        }
    }

    private func syncPin(with date: Date?, animated: Bool) {
        guard let date, data[date] != nil, let x = proxy.position(forX: date) else {
            if isPinVisible {
                if animated {
                    withAnimation(ChartMotion.hoverFade) { isPinVisible = false }
                } else {
                    isPinVisible = false
                }
            }
            return
        }
        if !isPinVisible || pinnedX == nil || !animated {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                pinnedX = x
            }
            if animated {
                withAnimation(ChartMotion.hoverFade) { isPinVisible = true }
            } else {
                isPinVisible = true
            }
        } else {
            withAnimation(ChartMotion.pinGlide) {
                pinnedX = x
            }
        }
    }

    private func nearestDate(atX x: CGFloat) -> Date? {
        guard let date = proxy.value(atX: x, as: Date.self) else { return nil }
        return data.nearestDate(to: date)
    }
}

private struct UsageChartDetailPanel: View {
    @ObservedObject var pinChannel: UsageChartSelection.PinChannel
    let selection: UsageChartSelection
    let snapshot: UsageSnapshot
    let data: UsageChartData
    let metric: ChartMetric
    let grouping: ChartGrouping
    let periodLabel: String
    let colors: [String: Color]
    let language: AppLanguage
    let pricingProviderDisplayNames: [String: String]
    let pricingDetails: (String) -> PricingCatalogMatch?
    @Environment(\.interfaceTextSize) private var interfaceTextSize
    @State private var pinnedHeight: CGFloat?

    private var collapsedHeight: CGFloat { CGFloat(interfaceTextSize.detailPreviewHeight) }
    private var panelHeight: CGFloat {
        if let date = pinChannel.date, data[date] != nil {
            return pinnedHeight ?? collapsedHeight
        }
        return collapsedHeight
    }

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: panelHeight)
            .overlay(alignment: .top) {
                ZStack(alignment: .top) {
                    if let date = pinChannel.date, let day = data[date] {
                        UsageChartDetail(
                            day: day,
                            timeZone: data.timeZone,
                            metric: metric,
                            grouping: grouping,
                            colors: colors,
                            modelSeriesByName: data.modelSeriesByName,
                            language: language,
                            pricingProviderDisplayNames: pricingProviderDisplayNames,
                            pricingDetails: pricingDetails,
                            onUnpin: {
                                withAnimation(ChartMotion.panelResize) {
                                    selection.unpin()
                                }
                            }
                        )
                        .fixedSize(horizontal: false, vertical: true)
                        .background {
                            GeometryReader { geometry in
                                Color.clear.preference(
                                    key: DetailPanelNaturalHeightKey.self,
                                    value: ceil(geometry.size.height)
                                )
                            }
                        }
                        .transition(.opacity)
                    } else if data.points.isEmpty {
                        Text(L10n(language: language).waitingRefresh)
                            .appFont(.metadata)
                            .foregroundStyle(Color.muted)
                            .frame(maxWidth: .infinity)
                            .frame(height: collapsedHeight, alignment: .center)
                            .transition(.opacity)
                    } else {
                        UsageChartUnpinnedPreview(
                            hoverChannel: selection.hoverChannel,
                            snapshot: snapshot,
                            data: data,
                            metric: metric,
                            periodLabel: periodLabel,
                            language: language,
                            height: collapsedHeight
                        )
                        .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .background(AppSurfacePanelBackground())
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.line, lineWidth: 1))
            .onPreferenceChange(DetailPanelNaturalHeightKey.self) { height in
                guard pinChannel.date != nil, height > 0, height.isFinite else { return }
                let target = ceil(height)
                if pinnedHeight != target {
                    withAnimation(ChartMotion.panelResize) {
                        pinnedHeight = target
                    }
                }
            }
            .onChange(of: pinChannel.date) { date in
                if date == nil {
                    pinnedHeight = nil
                }
            }
    }
}

private struct UsageChartUnpinnedPreview: View {
    @ObservedObject var hoverChannel: UsageChartSelection.HoverChannel
    let snapshot: UsageSnapshot
    let data: UsageChartData
    let metric: ChartMetric
    let periodLabel: String
    let language: AppLanguage
    let height: CGFloat

    var body: some View {
        ZStack {
            if let date = hoverChannel.date, let day = data[date] {
                let isCostUnknown = day.cost <= 0 && day.tokens > 0 && day.hasUnknownPricing
                CompactDetailPreview(
                    date: date,
                    value: metric == .tokens
                        ? NumberFormat.compact(day.tokens)
                        : (isCostUnknown ? L10n(language: language).unknown : Currency.format(day.cost)),
                    metric: metric,
                    language: language,
                    timeZone: data.timeZone
                )
                .transition(.opacity)
            } else {
                let isTotalCostUnknown = snapshot.hasData
                    && snapshot.estimatedCost <= 0
                    && snapshot.totalTokens.totalTokens > 0
                    && !snapshot.liveUnknownPricingModels.isEmpty
                PeriodDetailPreview(
                    period: periodLabel,
                    tokens: snapshot.totalTokens.totalTokens,
                    cost: snapshot.estimatedCost,
                    isCostUnknown: isTotalCostUnknown,
                    language: language
                )
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .animation(ChartMotion.previewSwap, value: hoverChannel.date != nil)
    }
}

private struct ChartSummaryTile: View {
    let title: String
    let value: String
    let accent: Color
    var emphasis = false
    @Environment(\.interfaceTextSize) private var interfaceTextSize

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .appFont(emphasis ? .metadataEmphasis : .metadata)
                .foregroundStyle(Color.muted)
            Text(value)
                .appFont(emphasis ? .chartValueEmphasis : .chartValue)
                .foregroundStyle(accent)
                .lineLimit(1)
                .numericValueTransition(value: value)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .frame(height: CGFloat(interfaceTextSize.summaryTileHeight))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title + ", " + value)
    }
}

private struct PeriodDetailPreview: View {
    let period: String
    let tokens: Int64
    let cost: Double
    let isCostUnknown: Bool
    let language: AppLanguage
    @Environment(\.interfaceTextSize) private var interfaceTextSize

    private var copy: L10n { L10n(language: language) }

    var body: some View {
        let formattedCost = isCostUnknown ? "—" : Currency.format(cost)
        HStack(spacing: 9) {
            Image(systemName: "chart.bar.fill")
                .appFont(.metadataEmphasis)
                .foregroundStyle(Color.muted)
            VStack(alignment: .leading, spacing: 2) {
                Text(period)
                    .appFont(.metadataEmphasis)
                    .foregroundStyle(Color.bone)
                Text(copy.clickToPin)
                    .appFont(.metadata)
                    .foregroundStyle(Color.muted)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(NumberFormat.compact(tokens)) \(copy.tokensShort)")
                    .appFont(.metadataEmphasis)
                    .foregroundStyle(Color.signal)
                    .numericValueTransition(value: tokens)
                Text(formattedCost)
                    .appFont(.metadataEmphasis)
                    .foregroundStyle(Color.warning)
                    .numericValueTransition(value: formattedCost)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(height: CGFloat(interfaceTextSize.detailPreviewHeight))
    }
}

private struct CompactDetailPreview: View {
    let date: Date
    let value: String
    let metric: ChartMetric
    let language: AppLanguage
    let timeZone: TimeZone
    @Environment(\.interfaceTextSize) private var interfaceTextSize

    private var copy: L10n { L10n(language: language) }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "cursorarrow.rays")
                .appFont(.metadataEmphasis)
                .foregroundStyle(metric == .tokens ? Color.signal : Color.warning)
            Text(ChartDate.display(date, timeZone: timeZone))
                .appFont(.metadataEmphasis)
                .foregroundStyle(Color.bone)
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.15), value: date)
            Spacer()
            Text(value)
                .appFont(.metadataEmphasis)
                .foregroundStyle(metric == .tokens ? Color.signal : Color.warning)
                .numericValueTransition(value: value, duration: 0.15)
            Text(copy.clickToPinShort)
                .appFont(.metadata)
                .foregroundStyle(Color.muted)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(height: CGFloat(interfaceTextSize.detailPreviewHeight))
    }
}

private struct UsageChartDetail: View {
    let day: UsageChartData.Day
    let timeZone: TimeZone
    let metric: ChartMetric
    let grouping: ChartGrouping
    let colors: [String: Color]
    let modelSeriesByName: [String: String]
    let language: AppLanguage
    let pricingProviderDisplayNames: [String: String]
    let pricingDetails: (String) -> PricingCatalogMatch?
    let onUnpin: () -> Void

    private var copy: L10n { L10n(language: language) }

    var body: some View {
        let tokens = grouping == .model ? day.modelTotalTokens : day.tokens
        let cost = grouping == .model ? day.modelTotalCost : day.cost
        let isCostUnknown = cost <= 0 && tokens > 0 && day.hasUnknownPricing
        let formattedTokens = NumberFormat.compact(tokens)
        let formattedCost = isCostUnknown ? copy.unknown : Currency.format(cost)
        let value = metric == .tokens ? formattedTokens : formattedCost
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(ChartDate.display(day.date, timeZone: timeZone))
                    .appFont(.bodyAlert)
                    .foregroundStyle(Color.bone)
                Spacer()
                Label(copy.pinned, systemImage: "pin.fill")
                    .appFont(.metadataEmphasis)
                    .foregroundStyle(Color.signal)
                Button(action: onUnpin) {
                    Image(systemName: "xmark")
                        .appFont(.metadataEmphasis)
                        .foregroundStyle(Color.muted)
                }
                .buttonStyle(.plain)
                .help(copy.unpin)
                .accessibilityLabel(copy.unpin)
                Text(value)
                    .appFont(.bodyAlert)
                    .foregroundStyle(metric == .tokens ? Color.signal : Color.warning)
                    .numericValueTransition(value: value, duration: 0.22)
            }
            let totals = "\(grouping.localizedTitle(copy)) · \(formattedTokens) \(copy.tokensShort) · \(formattedCost)"
            Text(totals)
                .appFont(.metadata)
                .foregroundStyle(Color.muted)
                .numericValueTransition(value: totals, duration: 0.22)
            if grouping == .model {
                ForEach(day.dailyModels.sorted { metric.value(for: $0) > metric.value(for: $1) }) { model in
                    ModelDetailRow(
                        model: model,
                        color: colors[modelSeriesByName[model.name] ?? model.name] ?? Color.warning,
                        metric: metric,
                        language: language,
                        pricingProviderDisplayNames: pricingProviderDisplayNames,
                        pricingDetails: pricingDetails(model.name)
                    )
                }
                ForEach(day.unattributedUsage.sorted {
                    let lhs = metric == .tokens ? Double($0.tokens.totalTokens) : $0.estimatedCost
                    let rhs = metric == .tokens ? Double($1.tokens.totalTokens) : $1.estimatedCost
                    return lhs == rhs ? $0.agent < $1.agent : lhs > rhs
                }) { item in
                    UsageDetailRow(
                        point: UsageChartPoint(
                            period: item.period,
                            series: copy.unattributedModelUsage(agent: item.agent),
                            date: day.date,
                            tokens: item.tokens,
                            cost: item.estimatedCost
                        ),
                        color: colors[UsageChartData.otherSeries] ?? Color.muted,
                        metric: metric,
                        isCostUnknown: item.estimatedCost <= 0 && item.tokens.totalTokens > 0 && day.hasUnknownPricing,
                        language: language
                    )
                }
            } else {
                ForEach(day.points.sorted { $0.value(for: metric) > $1.value(for: metric) }) { point in
                    UsageDetailRow(
                        point: point,
                        color: colors[point.series] ?? Color.signal,
                        metric: metric,
                        isCostUnknown: point.cost <= 0
                            && point.tokens.totalTokens > 0
                            && (point.series == "All" ? day.hasUnknownPricing : day.hasUnknownPricing(forAgent: point.series)),
                        language: language
                    )
                }
            }
        }
        .padding(11)
        .animation(.easeOut(duration: 0.20), value: day.period)
    }

}

private struct UsageDetailRow: View {
    let point: UsageChartPoint
    let color: Color
    let metric: ChartMetric
    let isCostUnknown: Bool
    let language: AppLanguage

    init(
        point: UsageChartPoint,
        color: Color,
        metric: ChartMetric,
        isCostUnknown: Bool = false,
        language: AppLanguage
    ) {
        self.point = point
        self.color = color
        self.metric = metric
        self.isCostUnknown = isCostUnknown
        self.language = language
    }

    var body: some View {
        let copy = L10n(language: language)
        let formattedValue = metric == .tokens
            ? NumberFormat.compact(point.tokens.totalTokens)
            : (isCostUnknown ? copy.unknown : Currency.format(point.cost))
        HStack(spacing: 7) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(point.series)
                .appFont(.metadata)
                .foregroundStyle(Color.muted)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(formattedValue)
                .appFont(.metadataEmphasis)
                .foregroundStyle(metric == .cost && isCostUnknown ? Color.warning : Color.bone)
                .numericValueTransition(value: formattedValue)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(point.series + ", " + formattedValue)
    }
}

private enum TokenBreakdownKind: String, CaseIterable, Identifiable, Hashable {
    case input
    case output
    case cacheRead
    case cacheWrite

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .input: return Color.signal
        case .output: return Color.warning
        case .cacheRead: return Color.blue
        case .cacheWrite: return Color.purple
        }
    }

    func title(_ copy: L10n) -> String {
        switch self {
        case .input: return copy.input
        case .output: return copy.output
        case .cacheRead: return copy.cacheRead
        case .cacheWrite: return copy.cacheWrite
        }
    }

    func shortTitle(_ copy: L10n) -> String {
        switch self {
        case .input: return copy.inputShort
        case .output: return copy.outputShort
        case .cacheRead: return copy.cacheReadShort
        case .cacheWrite: return copy.cacheWriteShort
        }
    }

    func value(in tokens: TokenTotals) -> Int64 {
        switch self {
        case .input: return tokens.inputTokens
        case .output: return tokens.outputTokens
        case .cacheRead: return tokens.cacheReadTokens
        case .cacheWrite: return tokens.cacheCreationTokens
        }
    }
}

private enum ModelDetailLayout {
    static let contentIndent: CGFloat = 27
}

private struct TokenBreakdownSummary: View {
    let tokens: TokenTotals
    let language: AppLanguage

    private var copy: L10n { L10n(language: language) }
    private var visibleKinds: [TokenBreakdownKind] {
        TokenBreakdownKind.allCases.filter { $0.value(in: tokens) > 0 }
    }

    var body: some View {
        if !visibleKinds.isEmpty {
            HStack(spacing: 5) {
                ForEach(Array(visibleKinds.enumerated()), id: \.element) { index, kind in
                    if index > 0 {
                        Text("·")
                            .foregroundStyle(Color.subtle)
                    }
                    HStack(spacing: 2) {
                        Text(kind.shortTitle(copy))
                            .foregroundStyle(kind.color.opacity(0.86))
                        Text(NumberFormat.compact(kind.value(in: tokens)))
                            .foregroundStyle(Color.muted)
                            .numericValueTransition(value: kind.value(in: tokens))
                    }
                    .lineLimit(1)
                    .truncationMode(.middle)
                }
            }
            .appFont(.metadata)
            .padding(.leading, ModelDetailLayout.contentIndent)
            .lineLimit(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
        }
    }

    private var accessibilityText: String {
        visibleKinds.map { kind in
            "\(kind.title(copy)) \(NumberFormat.grouped(kind.value(in: tokens)))"
        }.joined(separator: ", ")
    }
}

private struct ModelDetailRow: View {
    let model: DailyModelUsage
    let color: Color
    let metric: ChartMetric
    let language: AppLanguage
    let pricingProviderDisplayNames: [String: String]
    let pricingDetails: PricingCatalogMatch?

    private var copy: L10n { L10n(language: language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Circle().fill(color).frame(width: 6, height: 6)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.name)
                            .appFont(.metadata)
                            .foregroundStyle(Color.muted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(model.agent)
                            .appFont(.metadata)
                            .foregroundStyle(Color.subtle)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(NumberFormat.compact(model.tokens.totalTokens) + " " + copy.tokensShort)
                            .appFont(.metadataEmphasis)
                            .foregroundStyle(metric == .tokens ? Color.bone : Color.muted)
                            .numericValueTransition(value: model.tokens.totalTokens)
                        Text(model.hasKnownPricing ? Currency.format(model.estimatedCost) : copy.unknown)
                            .appFont(.metadataEmphasis)
                            .foregroundStyle(model.hasKnownPricing ? (metric == .cost ? Color.warning : Color.subtle) : Color.warning)
                            .numericValueTransition(value: model.hasKnownPricing ? model.estimatedCost : 0)
                    }
                }
                TokenBreakdownSummary(tokens: model.tokens, language: language)
            }
            if let pricingDetails {
                HStack(spacing: 4) {
                    Image(systemName: isApproximatePricing ? "exclamationmark.triangle" : "checkmark.seal")
                        .appFont(.metadataEmphasis)
                    Text(pricingSourceTitle)
                    Text(copy.perMillionTokens)
                        .foregroundStyle(Color.subtle)
                }
                .appFont(.metadataEmphasis)
                .foregroundStyle(isApproximatePricing ? Color.warning : Color.signal)
                .padding(.leading, ModelDetailLayout.contentIndent)
                .help(priceSourceTooltip)
                if isApproximatePricing {
                    Text(copy.approximateTierNote)
                        .appFont(.metadata)
                        .foregroundStyle(Color.subtle)
                        .padding(.leading, ModelDetailLayout.contentIndent)
                }
                ModelPricingGrid(
                    schedule: pricingDetails.schedule,
                    selectedThreshold: model.pricingTierThreshold,
                    backendThreshold: model.pricingBackendThreshold,
                    isApproximate: isApproximatePricing,
                    language: language
                )
            } else if model.pricingSource == .custom || model.pricingSource == .approximate {
                HStack(spacing: 4) {
                    Image(systemName: isApproximatePricing ? "exclamationmark.triangle" : "checkmark.seal")
                        .appFont(.metadataEmphasis)
                    Text(isApproximatePricing ? copy.approximatePriceSource : copy.customPriceSource)
                    Text(copy.unitPricingUnavailable)
                        .foregroundStyle(Color.subtle)
                }
                .appFont(.metadataEmphasis)
                .foregroundStyle(isApproximatePricing ? Color.warning : Color.signal)
                .padding(.leading, ModelDetailLayout.contentIndent)
            } else if model.hasKnownPricing {
                HStack(spacing: 4) {
                    Image(systemName: "info.circle")
                        .appFont(.metadataEmphasis)
                    Text(copy.pricingStatusSourceLabel(
                        model.pricingSource,
                        providerNames: providerNames
                    ))
                }
                .appFont(.metadata)
                .foregroundStyle(Color.subtle)
                .padding(.leading, ModelDetailLayout.contentIndent)
                .help(priceSourceTooltip)
            } else {
                HStack(spacing: 4) {
                    Image(systemName: "info.circle")
                        .appFont(.metadataEmphasis)
                    Text(copy.noPricingAvailable)
                        .lineLimit(1)
                }
                .appFont(.metadata)
                .foregroundStyle(Color.subtle)
                .padding(.leading, ModelDetailLayout.contentIndent)
            }
        }
    }

    private var isApproximatePricing: Bool {
        model.pricingSource == .approximate
    }

    private var providerNames: [String] {
        model.pricingProviderIDs.map { pricingProviderDisplayNames[$0] ?? $0 }
    }

    private var pricingSourceTitle: String {
        switch model.pricingSource {
        case .remote:
            return copy.priceListSourceLabel(providerNames)
        case .approximate:
            return copy.approximatePriceSource
        case .custom:
            return copy.customPriceSource
        case .mixed:
            return copy.pricingStatusSourceLabel(.mixed, providerNames: providerNames)
        case .ccusage, .unknown:
            return copy.pricingStatusSourceLabel(model.pricingSource, providerNames: providerNames)
        }
    }

    private var priceSourceTooltip: String {
        if model.pricingSource == .remote {
            return copy.priceListSourceTooltip(providerNames)
        }
        return copy.officialAPIPriceTooltip
    }
}

private struct ModelPricingGrid: View {
    let schedule: CanonicalModelPricing
    let selectedThreshold: Int64?
    let backendThreshold: Int64?
    let isApproximate: Bool
    let language: AppLanguage

    private var copy: L10n { L10n(language: language) }

    private var tiers: [PricingTier] {
        schedule.tiers
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !tiers.isEmpty {
                PricingTierHeader(title: baseTierTitle, color: Color.muted)
            }
            LazyVGrid(
                columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                alignment: .leading,
                spacing: 4
            ) {
                PricingRateCell(title: copy.input, rate: schedule.base.input)
                PricingRateCell(title: copy.output, rate: schedule.base.output)
                PricingRateCell(title: copy.cacheWrite, rate: schedule.base.cacheCreation)
                PricingRateCell(title: copy.cacheRead, rate: schedule.base.cacheRead)
            }
            ForEach(tiers, id: \.threshold) { tier in
                VStack(alignment: .leading, spacing: 4) {
                    Divider()
                        .overlay(Color.line.opacity(0.7))
                    PricingTierHeader(
                        title: tierTitle(tier),
                        color: selectedThreshold == tier.threshold ? Color.warning : Color.subtle
                    )
                    LazyVGrid(
                        columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                        alignment: .leading,
                        spacing: 4
                    ) {
                        PricingRateCell(title: copy.input, rate: tier.rates.input)
                        PricingRateCell(title: copy.output, rate: tier.rates.output)
                        PricingRateCell(title: copy.cacheWrite, rate: tier.rates.cacheCreation)
                        PricingRateCell(title: copy.cacheRead, rate: tier.rates.cacheRead)
                    }
                }
            }
        }
        .padding(.leading, ModelDetailLayout.contentIndent)
        .padding(.vertical, 4)
        .background(AppSurfacePanelBackground(opacity: 0.35))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var baseTierTitle: String {
        isApproximate ? "\(copy.basePricingTier) · \(copy.approximatePriceSource)" : copy.basePricingTier
    }

    private func tierTitle(_ tier: PricingTier) -> String {
        let sourceTitle = "\(copy.longContextPricingTier) · \(copy.above) \(NumberFormat.threshold(tier.threshold))"
        let title: String
        if isApproximate, selectedThreshold == tier.threshold, let backendThreshold, backendThreshold != tier.threshold {
            title = "\(sourceTitle) → \(copy.above) \(NumberFormat.threshold(backendThreshold))"
        } else {
            title = sourceTitle
        }
        guard selectedThreshold == tier.threshold else { return title }
        return "\(title) · \(copy.selectedPricingTier)"
    }
}

private struct PricingTierHeader: View {
    let title: String
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.up.right")
                .appFont(.metadataEmphasis)
            Text(title)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .appFont(.metadataEmphasis)
        .foregroundStyle(color)
    }
}

private struct PricingRateCell: View {
    let title: String
    let rate: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .appFont(.metadata)
                .foregroundStyle(Color.muted)
            Text(rateText)
                .appFont(.metadataEmphasis)
                .foregroundStyle(Color.bone)
                .lineLimit(1)
                .numericValueTransition(value: rate)
        }
    }

    @MainActor
    private static let rateFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 4
        return formatter
    }()

    private var rateText: String {
        guard let rate, rate.isFinite else { return "—" }
        let perMillion = rate * 1_000_000
        let formatted = Self.rateFormatter.string(from: NSNumber(value: perMillion)) ?? "0"
        return "$\(formatted)"
    }
}

private struct EmptyChart: View {
    let text: String

    var body: some View {
        Text(text)
            .appFont(.caption)
            .foregroundStyle(Color.muted)
            .frame(maxWidth: .infinity, minHeight: 110, alignment: .center)
            .background(AppSurfacePanelBackground())
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

@MainActor
private enum ChartDate {
    private static var formatters: [String: DateFormatter] = [:]

    static func display(_ date: Date, timeZone: TimeZone) -> String {
        let locale = Locale.current
        let key = "\(timeZone.identifier)::\(locale.identifier)"
        let formatter = formatters[key] ?? {
            let created = DateFormatter()
            created.calendar = Calendar(identifier: .gregorian)
            created.locale = locale
            created.timeZone = timeZone
            created.dateFormat = "EEE, MMM d"
            formatters[key] = created
            return created
        }()
        return formatter.string(from: date)
    }
}

private struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration)
    }

    private struct BodyView: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovering = false

        var body: some View {
            let opacity: Double = !isEnabled ? 0.55 : (configuration.isPressed ? 0.72 : (isHovering ? 0.90 : 1))
            configuration.label
                .appFont(.button)
                .foregroundStyle(Color.ink)
                .padding(.horizontal, 12)
                .appControlHeight()
                .background(Color.signal.opacity(opacity))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.14), value: isHovering)
                .animation(.easeOut(duration: 0.16), value: isEnabled)
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isHovering = hovering
                    }
                }
        }
    }
}

private struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration)
    }

    private struct BodyView: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .appFont(.button)
                .foregroundStyle(Color.bone)
                .padding(.horizontal, 11)
                .appControlHeight()
                .background(
                    ZStack {
                        AppSurfacePanelBackground(opacity: configuration.isPressed ? 0.65 : 1)
                        if isHovering && isEnabled {
                            AppWindowTheme.primary.opacity(0.05)
                        }
                    }
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(isHovering && isEnabled ? AppWindowTheme.primary.opacity(0.24) : Color.line, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .opacity(isEnabled ? 1 : 0.55)
                .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.14), value: isHovering)
                .animation(.easeOut(duration: 0.16), value: isEnabled)
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isHovering = hovering
                    }
                }
        }
    }
}

private extension RefreshPhase {
    var isHealthy: Bool {
        switch self {
        case .failed: return false
        default: return true
        }
    }
}

private extension Color {
    static var ink: Color { AppWindowTheme.canvas }
    static var panel: Color { AppWindowTheme.panel }
    static var bone: Color { AppWindowTheme.primary }
    static var muted: Color { AppWindowTheme.secondary }
    static var subtle: Color { AppWindowTheme.tertiary }
    static var line: Color { AppWindowTheme.separator }
    static var signal: Color { AppWindowTheme.signal }
    static var warning: Color { Color(nsColor: NSColor.systemOrange) }
    static var alert: Color { AppWindowTheme.alert }
    static var tooltipBackground: Color { AppWindowTheme.panel }
}
