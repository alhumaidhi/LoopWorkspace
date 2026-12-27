// LoopFollow
// MahaCharts.swift

import Charts
import SwiftUI

/// The time span every chart on a screen shares, as on Loop's status screen.
struct ChartSpan: Equatable {
    let start: Date
    let end: Date

    var range: ClosedRange<Date> { start ... end }

    /// Whole hours, with the present about halfway when a forecast is shown.
    static func around(_ now: Date, back: Double, ahead: Double) -> ChartSpan {
        let hour: TimeInterval = 3600
        let start = ((now.timeIntervalSince1970 - back * hour) / hour).rounded(.down) * hour
        return ChartSpan(start: Date(timeIntervalSince1970: start), end: now.addingTimeInterval(ahead * hour))
    }

    func contains(_ date: Date) -> Bool {
        date >= start && date <= end
    }
}

private struct LoopAxes: ViewModifier {
    let span: ChartSpan
    let showsTimes: Bool
    let hourStep: Int

    func body(content: Content) -> some View {
        content
            .chartXScale(domain: span.range)
            .chartXAxis {
                AxisMarks(values: .stride(by: .hour, count: hourStep)) { value in
                    AxisGridLine()
                    if showsTimes, let date = value.as(Date.self), hasRoom(for: date) {
                        AxisValueLabel {
                            Text(MahaFormat.clock(date)).font(.footnote).lineLimit(1).fixedSize()
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let number = value.as(Double.self) {
                            Text(Self.label(number))
                                .font(.footnote)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .frame(width: 36, alignment: .leading)
                        }
                    }
                }
            }
            // Time runs left to right here, as in Loop, on a right-to-left screen.
            .environment(\.layoutDirection, .leftToRight)
    }

    /// The label sits to the right of its line, so one near the edge would be cut off.
    private func hasRoom(for date: Date) -> Bool {
        span.end.timeIntervalSince(date) > span.end.timeIntervalSince(span.start) * 0.13
    }

    static func label(_ value: Double) -> String {
        abs(value - value.rounded()) < 0.001 ? String(format: "%.0f", value) : String(format: "%.1f", value)
    }
}

private extension View {
    func loopAxes(_ span: ChartSpan, showsTimes: Bool, hourStep: Int) -> some View {
        modifier(LoopAxes(span: span, showsTimes: showsTimes, hourStep: hourStep))
    }
}

struct GlucoseChart: View {
    let snapshot: SusuSnapshot
    let span: ChartSpan
    var showsTimes = false
    var hourStep = 2
    var selected: Date?

    private var readings: [SusuSnapshot.Point] { snapshot.glucose.filter { span.contains($0.date) } }
    private var forecast: [SusuSnapshot.Point] { snapshot.forecast.filter { span.contains($0.date) } }

    private var top: Double {
        let highest = max(readings.map(\.value).max() ?? 0, forecast.map(\.value).max() ?? 0)
        return max(200, ((highest + 20) / 50).rounded(.up) * 50)
    }

    var body: some View {
        Chart {
            RectangleMark(
                xStart: .value("s", span.start), xEnd: .value("e", span.end),
                yStart: .value("l", 70.0), yEnd: .value("h", 180.0)
            )
            .foregroundStyle(MahaColor.glucose.opacity(0.10))

            ForEach(forecast) { point in
                LineMark(x: .value("t", point.date), y: .value("g", point.value), series: .value("k", "forecast"))
                    .foregroundStyle(MahaColor.glucose.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 2, dash: [6, 5]))
            }

            ForEach(readings) { point in
                PointMark(x: .value("t", point.date), y: .value("g", point.value))
                    .symbolSize(16)
                    .foregroundStyle(point.value < 70 ? MahaColor.low : MahaColor.glucose)
            }

            if let selected {
                RuleMark(x: .value("t", selected)).foregroundStyle(Color.secondary)
            }
        }
        .chartYScale(domain: 0 ... top)
        .loopAxes(span, showsTimes: showsTimes, hourStep: hourStep)
    }
}

/// A filled line that keeps its value until the next sample: active insulin and active carbs.
struct ActiveChart: View {
    let points: [SusuSnapshot.Point]
    let color: Color
    let span: ChartSpan
    let minimumTop: Double
    var showsTimes = false
    var hourStep = 2
    var selected: Date?

    private var shown: [SusuSnapshot.Point] { points.filter { span.contains($0.date) } }
    private var top: Double { max(minimumTop, (shown.map(\.value).max() ?? 0) * 1.1) }
    private var bottom: Double { min(0, (shown.map(\.value).min() ?? 0) * 1.1) }

    var body: some View {
        Chart {
            ForEach(shown) { point in
                AreaMark(x: .value("t", point.date), yStart: .value("z", 0.0), yEnd: .value("v", point.value))
                    .foregroundStyle(color.opacity(0.2))
                LineMark(x: .value("t", point.date), y: .value("v", point.value))
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 2))
            }
            if let selected {
                RuleMark(x: .value("t", selected)).foregroundStyle(Color.secondary)
            }
        }
        .chartYScale(domain: bottom ... top)
        .loopAxes(span, showsTimes: showsTimes, hourStep: hourStep)
    }
}

/// Basal above and below the schedule, with a triangle for each bolus.
struct DeliveryChart: View {
    let snapshot: SusuSnapshot
    let span: ChartSpan
    var showsTimes = false
    var hourStep = 2

    private var steps: [SusuSnapshot.BasalStep] {
        snapshot.basal.filter { $0.end > span.start && $0.start < span.end }
    }

    private var boluses: [SusuSnapshot.Point] { snapshot.boluses.filter { span.contains($0.date) } }

    private var top: Double { max(1.5, (steps.map(\.rate).max() ?? 0) * 1.4) }
    private var bottom: Double { min(-0.5, (steps.map(\.rate).min() ?? 0) * 1.2) }

    var body: some View {
        Chart {
            RuleMark(y: .value("z", 0.0))
                .foregroundStyle(MahaColor.insulin.opacity(0.5))
                .lineStyle(StrokeStyle(lineWidth: 1))

            ForEach(steps) { step in
                RectangleMark(
                    xStart: .value("s", max(step.start, span.start)), xEnd: .value("e", min(step.end, span.end)),
                    yStart: .value("z", 0.0), yEnd: .value("r", step.rate)
                )
                .foregroundStyle(MahaColor.insulin.opacity(0.45))
            }

            ForEach(boluses) { bolus in
                PointMark(x: .value("t", bolus.date), y: .value("b", top * 0.75))
                    .symbol {
                        Image(systemName: "arrowtriangle.down.fill")
                            .font(.system(size: bolus.value >= 1 ? 14 : 7))
                            .foregroundColor(MahaColor.insulin)
                    }
            }
        }
        .chartYScale(domain: bottom ... top)
        .loopAxes(span, showsTimes: showsTimes, hourStep: hourStep)
    }
}

/// Loop's "Glucose Change": what insulin does not explain, with what the meals were expected to do.
struct GlucoseChangeChart: View {
    let snapshot: SusuSnapshot
    let span: ChartSpan

    private struct Bar: Identifiable {
        let start: Date
        let end: Date
        let value: Double
        var id: TimeInterval { start.timeIntervalSince1970 }
    }

    private var bars: [Bar] {
        snapshot.changes.compactMap { change in
            let start = Date(timeIntervalSince1970: change.start)
            let end = Date(timeIntervalSince1970: change.end)
            guard span.contains(start), span.contains(end), change.end > change.start else { return nil }
            return Bar(start: start, end: end, value: change.value / (change.end - change.start) * 300)
        }
    }

    private var top: Double { max(20, (bars.map(\.value).max() ?? 0) * 1.15) }
    private var bottom: Double { min(-5, (bars.map(\.value).min() ?? 0) * 1.15) }

    var body: some View {
        Chart {
            ForEach(bars) { bar in
                RectangleMark(
                    xStart: .value("s", bar.start), xEnd: .value("e", bar.end),
                    yStart: .value("z", 0.0), yEnd: .value("v", bar.value)
                )
                .foregroundStyle(MahaColor.carbs.opacity(bar.value >= 0 ? 0.55 : 0.25))
            }
            RuleMark(y: .value("z", 0.0)).foregroundStyle(Color.secondary.opacity(0.5))
        }
        .chartYScale(domain: bottom ... top)
        .loopAxes(span, showsTimes: true, hourStep: 2)
    }
}
