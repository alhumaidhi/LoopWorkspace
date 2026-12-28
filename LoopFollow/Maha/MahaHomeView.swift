// LoopFollow
// MahaHomeView.swift

import SwiftUI

enum MahaPage: Hashable {
    case glucose, insulin, carbs
}

/// Loop's status screen in Arabic, for watching only: taps open details, and
/// nothing on it can send anything.
struct MahaHomeView: View {
    @ObservedObject private var data = SusuData.shared

    private var snapshot: SusuSnapshot { data.snapshot }
    private var span: ChartSpan { .around(data.now, back: 4, ahead: 3) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    StatusHeader(snapshot: snapshot, now: data.now)
                        .padding(.bottom, 14)

                    card(.glucose, title: "السكر", value: eventualText, valueColor: eventualColor) {
                        GlucoseChart(snapshot: snapshot, span: span, showsTimes: true).frame(height: 190)
                    }
                    card(.insulin, title: "الأنسولين النشط", value: snapshot.iob.map(MahaFormat.units) ?? "—") {
                        ActiveChart(points: snapshot.iobHistory, color: MahaColor.insulin, span: span, minimumTop: 1, showsTimes: true)
                            .frame(height: 110)
                    }
                    card(.insulin, title: "ضخ الأنسولين", value: "اليوم " + MahaFormat.units(snapshot.bolusToday)) {
                        DeliveryChart(snapshot: snapshot, span: span, showsTimes: true).frame(height: 110)
                    }
                    card(.carbs, title: "الكارب النشط", value: snapshot.cob.map(MahaFormat.grams) ?? "—") {
                        ActiveChart(points: snapshot.cobHistory, color: MahaColor.carbs, span: span, minimumTop: 10, showsTimes: true)
                            .frame(height: 110)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }
            .refreshable { data.reload() }
            .navigationTitle("سوسو")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { ViewOnlyLabel() }
            }
            .navigationDestination(for: MahaPage.self) { page in
                switch page {
                case .glucose: MahaGlucosePage()
                case .insulin: MahaInsulinPage()
                case .carbs: MahaCarbsPage()
                }
            }
        }
    }

    private var eventualText: String {
        guard let eventual = snapshot.eventual else { return "—" }
        return "المتوقع " + MahaFormat.glucose(eventual)
    }

    private var eventualColor: Color {
        guard let eventual = snapshot.eventual, eventual < 70 else { return .secondary }
        return MahaColor.low
    }

    private func card<Content: View>(
        _ page: MahaPage,
        title: String,
        value: String,
        valueColor: Color = .secondary,
        @ViewBuilder chart: () -> Content
    ) -> some View {
        NavigationLink(value: page) {
            VStack(spacing: 6) {
                HStack {
                    Text(title).font(.title3.weight(.semibold)).foregroundColor(.primary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Spacer()
                    Text(value).font(.body).foregroundColor(valueColor)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Color(.tertiaryLabel))
                }
                // The whole card is the button; the chart does not take touches.
                chart().allowsHitTesting(false)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .overlay(alignment: .top) {
                Rectangle().fill(Color(.separator)).frame(height: 0.5)
            }
        }
        .buttonStyle(.plain)
    }
}

struct ViewOnlyLabel: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "eye")
            Text("للمشاهدة فقط")
        }
        .font(.subheadline)
        .foregroundColor(.secondary)
        .dynamicTypeSize(...DynamicTypeSize.large)
        .fixedSize()
    }
}

/// The loop circle, the glucose and the pump.
struct StatusHeader: View {
    let snapshot: SusuSnapshot
    let now: Date

    var body: some View {
        HStack(alignment: .center) {
            VStack(spacing: 6) {
                LoopCircle(closed: snapshot.closedLoop ?? true, color: loopColor)
                    .frame(width: 50, height: 50)
                Text(snapshot.loopDate.map { MahaFormat.ago($0, now: now) } ?? "—")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
            .frame(width: sideWidth)

            VStack(spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(glucoseText)
                        .font(.system(size: 54, weight: .semibold))
                        .foregroundColor(glucoseColor)
                        .strikethrough(isStale, color: .red)
                    if !isStale {
                        Text(snapshot.arrow).font(.system(size: 30, weight: .semibold))
                    }
                }
                .environment(\.layoutDirection, .leftToRight)
                .lineLimit(1)
                .minimumScaleFactor(0.5)

                HStack(spacing: 6) {
                    if let delta = snapshot.delta, !isStale {
                        Text(String(format: "%+.0f", delta))
                    }
                    Text("mg/dL")
                }
                .environment(\.layoutDirection, .leftToRight)
                .font(.subheadline)
                .foregroundColor(.secondary)

                Text(snapshot.latest.map { MahaFormat.ago($0.date, now: now) } ?? "ما فيه قراءة")
                    .font(.subheadline)
                    .foregroundColor(isStale ? .red : .secondary)
            }
            .frame(maxWidth: .infinity)

            VStack(spacing: 6) {
                Image(systemName: "drop.fill")
                    .font(.system(size: 30))
                    .foregroundColor(reservoirColor)
                    .frame(height: 40)
                Text(reservoirText).font(.subheadline)
                Text(reservoirNote).font(.subheadline).foregroundColor(.secondary)
            }
            .frame(width: sideWidth)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        // The numbers here are already large; more growth would push them off the row.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private let sideWidth: CGFloat = 84

    private var reservoirNote: String {
        if case let .last(_, date) = snapshot.reservoir { return MahaFormat.ago(date, now: now) }
        return "المضخة"
    }

    /// The same limits Loop colors its circle by.
    private var loopColor: Color {
        guard let date = snapshot.loopDate else { return .gray }
        let age = now.timeIntervalSince(date)
        if age <= 6 * 60 { return .green }
        if age <= 16 * 60 { return .yellow }
        return .red
    }

    private var isStale: Bool {
        guard let latest = snapshot.latest else { return false }
        return now.timeIntervalSince(latest.date) >= 12 * 60
    }

    private var glucoseText: String {
        guard let latest = snapshot.latest else { return "---" }
        if latest.value < 40 { return "<40" }
        if latest.value > 400 { return ">400" }
        return MahaFormat.whole(latest.value)
    }

    private var glucoseColor: Color {
        if isStale { return .secondary }
        if let latest = snapshot.latest, latest.value < 70 { return MahaColor.low }
        return .primary
    }

    private var reservoirText: String {
        switch snapshot.reservoir {
        case let .units(units), let .last(units, _): return MahaFormat.whole(units) + " وحدة"
        case .aboveLimit: return "أكثر من 50"
        case .unknown: return "—"
        }
    }

    private var reservoirColor: Color {
        if case let .units(units) = snapshot.reservoir, units <= 10 { return .red }
        return MahaColor.insulin
    }
}

/// Closed when Loop doses by itself, open at the top when it does not.
private struct LoopCircle: View {
    let closed: Bool
    let color: Color

    var body: some View {
        Circle()
            .trim(from: closed ? 0 : 0.1, to: closed ? 1 : 0.9)
            .stroke(color, style: StrokeStyle(lineWidth: 8))
            .rotationEffect(.degrees(-90))
            .padding(4)
            .accessibilityLabel(closed ? "اللوب شغال" : "اللوب مفتوح")
    }
}
