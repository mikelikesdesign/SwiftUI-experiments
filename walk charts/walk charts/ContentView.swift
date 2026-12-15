//
//  ContentView.swift
//  walk charts
//
//  Created by @mikelikesdesign
//

import SwiftUI
import Charts

struct ContentView: View {
    @State private var pager = PagerState(offset: 0, pageHeight: 0)

    var body: some View {
        GeometryReader { geometry in
            let insets = geometry.safeAreaInsets
            let pageHeight = geometry.size.height + insets.top + insets.bottom

            ScrollViewReader { scrollProxy in
                ScrollView(.vertical) {
                    VStack(spacing: 0) {
                        Group {
                            MonthlyStepsPage().id(0)
                            ProgressPage().id(1)
                            GoalPage().id(2)
                            ActivitiesPage().id(3)
                            ForecastPage().id(4)
                        }
                        .frame(height: pageHeight)
                    }
                    .onGeometryChange(for: PagerState.self) { proxy in
                        PagerState(offset: -proxy.frame(in: .scrollView(axis: .vertical)).minY, pageHeight: pageHeight)
                    } action: { new in
                        if new.pageHeight != pager.pageHeight {
                            // Rotating resizes every page, so line the current one up again.
                            let page = pager.page
                            Task { scrollProxy.scrollTo(page, anchor: .top) }
                        }
                        pager = new
                    }
                }
                .scrollTargetBehavior(.paging)
                .scrollIndicators(.hidden)
                .ignoresSafeArea()
                .environment(\.pageInsets, insets)
            }
        }
        // Pages can't scroll internally, so stop growing text before it pushes content off the page.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        // Every page has a fixed light background, so keep the axis labels and status bar dark.
        .preferredColorScheme(.light)
    }
}

private struct PagerState: Equatable {
    let page: Int
    let pageHeight: CGFloat

    init(offset: CGFloat, pageHeight: CGFloat) {
        self.page = pageHeight > 0 ? Int((offset / pageHeight).rounded()) : 0
        self.pageHeight = pageHeight
    }
}

// MARK: - Shared page layout

extension EnvironmentValues {
    /// Safe area insets that each full-bleed page applies to its own content.
    @Entry var pageInsets = EdgeInsets()
}

/// A full-screen page with a headline, a chart that grows in when the page arrives,
/// and an optional footer.
struct ChartPage<ChartContent: View, Footer: View>: View {
    let headline: Text
    /// Says what the chart measures, and over what period.
    let caption: Text
    let foreground: Color
    let background: Color
    @ViewBuilder let chart: (_ progress: Double) -> ChartContent
    @ViewBuilder let footer: Footer

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.pageInsets) private var pageInsets
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @ScaledMetric(relativeTo: .title2) private var headlineSize: CGFloat = 24
    @State private var progress = 0.0

    var body: some View {
        // Landscape phones are too short to stack the footer under the chart.
        let isCompact = verticalSizeClass == .compact
        let chartLayout = isCompact
            ? AnyLayout(HStackLayout(spacing: 24))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 20))

        VStack(alignment: .leading, spacing: 20) {
            headline
                .font(.system(size: headlineSize))
                .foregroundStyle(foreground)
                .fixedSize(horizontal: false, vertical: true)
            chartLayout {
                VStack(alignment: .leading, spacing: 12) {
                    caption
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(foreground)
                        .fixedSize(horizontal: false, vertical: true)
                    chart(reduceMotion ? 1 : progress)
                        .frame(minHeight: 160, maxHeight: 300)
                }
                .padding(.top, isCompact ? 0 : 16)
                .layoutPriority(isCompact ? 0 : 1)
                footer
                    .fixedSize(horizontal: false, vertical: true)
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
        }
        .padding()
        .padding(pageInsets)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(background)
        .onGeometryChange(for: PagePosition.self) { proxy in
            PagePosition(offset: proxy.frame(in: .scrollView(axis: .vertical)).minY, height: proxy.size.height)
        } action: { position in
            switch position {
            case .offscreen:
                // Reset out of sight, so a finished chart never blanks while it is visible.
                progress = 0
            case .settling:
                break
            case .current:
                withAnimation(.easeInOut(duration: 1)) {
                    progress = 1
                }
            }
        }
    }
}

extension ChartPage where Footer == EmptyView {
    init(
        headline: Text,
        caption: Text,
        foreground: Color,
        background: Color,
        @ViewBuilder chart: @escaping (_ progress: Double) -> ChartContent
    ) {
        self.init(headline: headline, caption: caption, foreground: foreground, background: background, chart: chart) {
            EmptyView()
        }
    }
}

private enum PagePosition: Equatable {
    case offscreen, settling, current

    init(offset: CGFloat, height: CGFloat) {
        let distance = height > 0 ? abs(offset) / height : 1
        if distance < 0.1 {
            self = .current
        } else if distance < 0.99 {
            self = .settling
        } else {
            self = .offscreen
        }
    }
}

/// Leading step-count axis, labelled in thousands.
func stepsAxis(values: [Int], color: Color) -> some AxisContent {
    AxisMarks(position: .leading, values: values) { value in
        AxisGridLine().foregroundStyle(color.opacity(0.2))
        AxisValueLabel {
            if let steps = value.as(Int.self) {
                Text(steps == 0 ? "0" : "\(steps / 1000)k")
                    .foregroundStyle(color)
            }
        }
    }
}

/// Bottom axis that names each bar. Bars don't need vertical grid lines between them.
func categoryAxis(color: Color) -> some AxisContent {
    AxisMarks { _ in
        AxisValueLabel()
            .foregroundStyle(color)
    }
}

/// An exact step count, placed on the marks the headline is about.
struct ValueLabel: View {
    let steps: Int
    let color: Color

    var body: some View {
        Text("\(steps)")
            .font(.footnote.bold())
            .foregroundStyle(color)
    }
}

// MARK: - Pages

struct MonthlyStepsPage: View {
    var body: some View {
        ChartPage(
            headline: Text("You walked \(Text("\(julySteps)").bold()) steps this month. That's your highest month yet."),
            caption: Text("Steps per month, March to July"),
            foreground: .black,
            background: .white
        ) { progress in
            Chart(monthlySteps) { data in
                BarMark(
                    x: .value("Month", data.month),
                    y: .value("Steps", Double(data.steps) * progress)
                )
                .foregroundStyle((data.month == "Jul" ? Color.black : Color.gray).opacity(0.5).gradient)
                .cornerRadius(12)
                .annotation(position: .top) {
                    if data.month == "Jul" {
                        ValueLabel(steps: data.steps, color: .black)
                    }
                }
                .accessibilityLabel(data.month)
                .accessibilityValue("\(data.steps) steps")
            }
            .chartYScale(domain: 0...90_000)
            .chartXAxis { categoryAxis(color: .black.opacity(0.6)) }
            .chartYAxis { stepsAxis(values: monthlyTicks, color: .black.opacity(0.6)) }
        }
    }
}

struct ProgressPage: View {
    private static let goal = 50_000
    private static let goalDay = cumulativeStepsJuly.first { $0.steps >= goal }?.day ?? cumulativeStepsJuly.count

    var body: some View {
        ChartPage(
            headline: Text("This month, you \(Text("reached \(julySteps) steps,").bold()) exceeding your \(Self.goal) goal by day \(Self.goalDay) and continuing to build momentum."),
            caption: Text("Running total of steps, July 1 to 31"),
            foreground: .progressInk,
            background: Color(hex: "F4F9E1")
        ) { progress in
            Chart {
                ForEach(cumulativeStepsJuly) { data in
                    AreaMark(
                        x: .value("Day", data.day),
                        y: .value("Steps", Double(data.steps) * progress)
                    )
                    .foregroundStyle(Gradient(colors: [
                        Color(hex: "9CC740").opacity(0.8),
                        .progressGreen.opacity(0.3)
                    ]))
                    .interpolationMethod(.catmullRom)

                    LineMark(
                        x: .value("Day", data.day),
                        y: .value("Steps", Double(data.steps) * progress)
                    )
                    .foregroundStyle(Color.progressGreen)
                    .lineStyle(StrokeStyle(lineWidth: 2.5))
                    .interpolationMethod(.catmullRom)
                    .accessibilityLabel("July \(data.day)")
                    .accessibilityValue("\(data.steps) steps in total")
                }

                RuleMark(y: .value("Goal", Self.goal))
                    .foregroundStyle(Color.progressInk)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .annotation(position: .top, alignment: .leading) {
                        Text("Goal \(Self.goal)")
                            .font(.footnote.bold())
                            .foregroundStyle(Color.progressInk)
                    }
                    .accessibilityLabel("Goal")
                    .accessibilityValue("\(Self.goal) steps, passed on July \(Self.goalDay)")

                if let last = cumulativeStepsJuly.last {
                    PointMark(
                        x: .value("Day", last.day),
                        y: .value("Steps", Double(last.steps) * progress)
                    )
                    .foregroundStyle(.white)
                    .symbolSize(150)
                    .accessibilityHidden(true)

                    PointMark(
                        x: .value("Day", last.day),
                        y: .value("Steps", Double(last.steps) * progress)
                    )
                    .foregroundStyle(Color.progressGreen)
                    .symbolSize(100)
                    .annotation(position: .topLeading, spacing: 2) {
                        ValueLabel(steps: last.steps, color: .progressInk)
                    }
                    .accessibilityHidden(true)
                }
            }
            .chartXScale(domain: 0.5...31.5)
            .chartYScale(domain: 0...70_000)
            .chartXAxis {
                AxisMarks(values: [1, 8, 15, 22]) { value in
                    dayLabel(for: value)
                }
                // The last label has no room to its right, so it hangs to the left of its day.
                AxisMarks(values: [31]) { value in
                    dayLabel(for: value, anchor: .topTrailing)
                }
            }
            .chartYAxis {
                stepsAxis(values: [0, 20_000, 40_000, 60_000], color: .progressInk)
            }
        }
    }

    private func dayLabel(for value: AxisValue, anchor: UnitPoint? = nil) -> some AxisMark {
        AxisValueLabel(anchor: anchor, collisionResolution: .disabled) {
            if let day = value.as(Int.self) {
                Text("Jul \(day)")
                    .font(.caption)
                    .foregroundStyle(Color.progressInk)
                    // Any larger and "Jul 22" runs into "Jul 31".
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
            }
        }
    }
}

struct GoalPage: View {
    private static let goal = 100_000

    var body: some View {
        ChartPage(
            headline: Text("In order to meet your goal of walking \(Text("\(Self.goal)").bold()) steps this month, you need to walk \(Text("\(Self.goal - julySteps)").bold()) more."),
            caption: Text("Steps in July compared with your goal"),
            foreground: .goalBlue,
            background: Color(hex: "E8E9FF")
        ) { progress in
            Chart {
                BarMark(
                    x: .value("Label", "Current"),
                    y: .value("Steps", Double(julySteps) * progress)
                )
                .foregroundStyle(Color(hex: "A1A4FF"))
                .cornerRadius(16)
                .annotation(position: .top) {
                    ValueLabel(steps: julySteps, color: .goalBlue)
                }
                .accessibilityLabel("Current")
                .accessibilityValue("\(julySteps) steps")

                BarMark(
                    x: .value("Label", "Goal"),
                    y: .value("Steps", Double(Self.goal) * progress)
                )
                .foregroundStyle(Color.goalBlue)
                .cornerRadius(16)
                .annotation(position: .top) {
                    ValueLabel(steps: Self.goal, color: .goalBlue)
                }
                .accessibilityLabel("Goal")
                .accessibilityValue("\(Self.goal) steps")
            }
            .chartYScale(domain: 0...112_000)
            .chartXAxis { categoryAxis(color: .goalBlue) }
            // Both bars carry their exact value, so a step axis would only repeat them.
            .chartYAxis {
                AxisMarks(values: [0]) { _ in
                    AxisGridLine().foregroundStyle(Color.goalBlue.opacity(0.2))
                }
            }
        }
    }
}

struct ActivitiesPage: View {
    var body: some View {
        ChartPage(
            headline: Text("Your steps come from \(Text("various activities.").bold()) Most steps were accumulated from casual walking."),
            caption: Text("Share of July steps by activity"),
            foreground: .activityBlue,
            background: Color(hex: "EBF5F7")
        ) { progress in
            Chart(activityData) { activity in
                SectorMark(
                    angle: .value("Steps", Double(activity.steps) * progress),
                    innerRadius: .ratio(0.6),
                    angularInset: 1.5
                )
                .cornerRadius(5)
                .foregroundStyle(activity.color)
                .accessibilityLabel(activity.name)
                .accessibilityValue("\(activity.percentage) percent, \(activity.steps) steps")
            }
            .chartBackground { _ in
                VStack(spacing: 2) {
                    Text("\(julySteps)")
                        .font(.title2.bold())
                    Text("total steps")
                        .font(.footnote)
                }
                .foregroundStyle(Color.activityBlue)
                .accessibilityElement(children: .combine)
            }
        } footer: {
            legend
        }
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(activityData) { activity in
                HStack {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(activity.color)
                        .frame(width: 20, height: 20)
                    Text(activity.name)
                    Spacer()
                    Text("\(activity.steps)")
                    Text("\(activity.percentage)%")
                        .bold()
                        .frame(minWidth: 48, alignment: .trailing)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .monospacedDigit()
                .foregroundStyle(Color.activityBlue)
                .accessibilityElement()
                .accessibilityLabel(activity.name)
                .accessibilityValue("\(activity.percentage) percent, \(activity.steps) steps")
            }
        }
        .padding(.top)
    }
}

struct ForecastPage: View {
    private static let forecast = StepData(month: "Aug", steps: 75_000)

    var body: some View {
        ChartPage(
            headline: Text("If you continue on this growth trajectory, you'll be walking \(Text("\(Self.forecast.steps)").bold()) steps in August."),
            caption: Text("Steps per month, with a forecast for August"),
            foreground: .forecastInk,
            background: Color(hex: "D9F8F6")
        ) { progress in
            Chart(monthlySteps + [Self.forecast]) { data in
                let isForecast = data.month == Self.forecast.month

                BarMark(
                    x: .value("Month", data.month),
                    y: .value("Steps", Double(data.steps) * progress)
                )
                .foregroundStyle(isForecast ? Self.forecastFill : Self.actualFill)
                .cornerRadius(8)
                .annotation(position: .top) {
                    if isForecast {
                        ValueLabel(steps: data.steps, color: .forecastInk)
                    }
                }
                .accessibilityLabel(data.month)
                .accessibilityValue(isForecast ? "\(data.steps) steps, forecast" : "\(data.steps) steps")
            }
            .chartYScale(domain: 0...90_000)
            .chartXAxis { categoryAxis(color: .forecastInk) }
            .chartYAxis { stepsAxis(values: monthlyTicks, color: .forecastInk) }
        } footer: {
            HStack(spacing: 20) {
                key("Actual", fill: Self.actualFill)
                key("Forecast", fill: Self.forecastFill)
            }
        }
    }

    // Solid bars are steps already walked. The forecast is lighter because it hasn't happened yet.
    private static let actualFill = Color.forecastTeal.gradient
    private static let forecastFill = Color.forecastTeal.opacity(0.35).gradient

    private func key(_ name: LocalizedStringKey, fill: AnyGradient) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 4)
                .fill(fill)
                .frame(width: 20, height: 20)
            Text(name)
                .font(.footnote)
                .foregroundStyle(Color.forecastInk)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Data

struct StepData: Identifiable {
    let month: String
    let steps: Int

    var id: String { month }
}

struct CumulativeStepData: Identifiable {
    let day: Int
    let steps: Int

    var id: Int { day }
}

struct ActivityData: Identifiable {
    let name: String
    let steps: Int
    let percentage: Int
    let color: Color

    var id: String { name }
}

/// Steps for each day of July, starting on the 1st.
let dailyStepsJuly = [
    1593, 1687, 1780, 1499, 1640, 1687, 1546,
    1780, 1968, 1593, 1733, 1827, 1687, 1640,
    2061, 2155, 1780, 1874, 1968, 1921, 1827,
    2249, 2343, 1968, 2061, 2015, 2155, 2061,
    2436, 2530, 2436
]

let julySteps = dailyStepsJuly.reduce(0, +)

let cumulativeStepsJuly: [CumulativeStepData] = {
    var total = 0
    return dailyStepsJuly.enumerated().map { index, steps in
        total += steps
        return CumulativeStepData(day: index + 1, steps: total)
    }
}()

let monthlySteps = [
    StepData(month: "Mar", steps: 45_000),
    StepData(month: "Apr", steps: 52_000),
    StepData(month: "May", steps: 48_000),
    StepData(month: "Jun", steps: 55_000),
    StepData(month: "Jul", steps: julySteps)
]

/// Shared by both monthly charts, so their bars can be compared.
let monthlyTicks = [0, 25_000, 50_000, 75_000]

/// Largest first, with darker blues for larger shares and gray for everything left over.
let activityData = [
    ActivityData(name: "Casual Walking", steps: 35_700, percentage: 60, color: Color(hex: "0E4A60")),
    ActivityData(name: "Running", steps: 11_900, percentage: 20, color: .activityBlue),
    ActivityData(name: "Hiking", steps: 5_950, percentage: 10, color: Color(hex: "2A8FA9")),
    ActivityData(name: "Shopping", steps: 3_570, percentage: 6, color: Color(hex: "58AABF")),
    ActivityData(name: "Other", steps: 2_380, percentage: 4, color: Color(hex: "93A3A9"))
]

// MARK: - Colors

extension Color {
    static let progressGreen = Color(hex: "76A32C")
    static let goalBlue = Color(hex: "1E25FF")
    static let activityBlue = Color(hex: "156C8A")
    static let forecastTeal = Color(hex: "01ACA1")

    // Darker steps of the two lighter hues, so text reaches a 4.5:1 contrast ratio.
    static let progressInk = Color(hex: "4F7313")
    static let forecastInk = Color(hex: "00736B")

    /// Creates a color from a six-digit RGB hex string.
    init(hex: String) {
        let value = UInt32(hex, radix: 16) ?? 0
        self.init(
            .sRGB,
            red: Double(value >> 16 & 0xFF) / 255,
            green: Double(value >> 8 & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

#Preview {
    ContentView()
}
