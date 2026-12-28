// LoopFollow
// MahaDetailPages.swift

import Charts
import SwiftUI

private struct ValueBox: View {
    let title: String
    let value: String
    let note: String
    var color: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline)
            Text(value).font(.title.weight(.semibold)).foregroundColor(color).lineLimit(1).minimumScaleFactor(0.6)
            Text(note).font(.subheadline).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Glucose

struct MahaGlucosePage: View {
    @ObservedObject private var data = SusuData.shared
    @State private var selected: Date?

    private var snapshot: SusuSnapshot { data.snapshot }

    private var picked: (point: SusuSnapshot.Point, isForecast: Bool)? {
        guard let selected else { return nil }
        func nearest(_ points: [SusuSnapshot.Point]) -> SusuSnapshot.Point? {
            points.min { abs($0.date.timeIntervalSince(selected)) < abs($1.date.timeIntervalSince(selected)) }
        }
        if let last = snapshot.latest, selected > last.date {
            return nearest(snapshot.forecast).map { ($0, true) }
        }
        return nearest(snapshot.glucose).map { ($0, false) }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(caption).font(.headline)
                    GlucoseChart(
                        snapshot: snapshot,
                        span: .around(data.now, back: 6, ahead: 3),
                        showsTimes: true,
                        hourStep: 3,
                        selected: picked?.point.date
                    )
                    .chartXSelection(value: $selected)
                    .frame(height: 280)
                }
                .padding(.vertical, 6)
            } footer: {
                Text("المسي الرسم وحركي إصبعك عشان تشوفين كل قراءة. الخط المقطع هو المتوقع من اللوب.")
            }

            Section {
                HStack {
                    ValueBox(title: "الآن", value: snapshot.latest.map { MahaFormat.glucose($0.value) } ?? "—",
                             note: snapshot.latest.map { MahaFormat.ago($0.date, now: data.now) } ?? "")
                    ValueBox(title: "المتوقع", value: snapshot.eventual.map(MahaFormat.glucose) ?? "—",
                             note: "حسب اللوب", color: (snapshot.eventual ?? 100) < 70 ? MahaColor.low : .primary)
                }
            }
        }
        .navigationTitle("السكر")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var caption: String {
        guard let picked else { return "آخر 6 ساعات" }
        let label = picked.isForecast ? "متوقع" : "السكر"
        return "\(label) \(MahaFormat.glucose(picked.point.value))، الساعة \(MahaFormat.clock(picked.point.date))"
    }
}

// MARK: - Insulin

struct MahaInsulinPage: View {
    @ObservedObject private var data = SusuData.shared

    private var snapshot: SusuSnapshot { data.snapshot }

    private var today: [SusuSnapshot.Point] {
        let midnight = Calendar.current.startOfDay(for: data.now)
        return snapshot.boluses.filter { $0.date >= midnight }.reversed()
    }

    var body: some View {
        let span = ChartSpan.around(data.now, back: 6, ahead: 0.5)
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("الأنسولين النشط").font(.headline)
                    ActiveChart(points: snapshot.iobHistory, color: MahaColor.insulin, span: span, minimumTop: 1, showsTimes: true)
                        .frame(height: 150)
                    Text("ضخ الأنسولين").font(.headline)
                    DeliveryChart(snapshot: snapshot, span: span, showsTimes: true).frame(height: 130)
                }
                .padding(.vertical, 6)
            } footer: {
                if !snapshot.hasLoopSettings {
                    Text("الضخ المستمر يظهر هنا لما توصل إعدادات اللوب من جوال سوسو. الجرعات تظهر عادي.")
                }
            }

            Section {
                HStack {
                    ValueBox(title: "الأنسولين النشط", value: snapshot.iob.map(MahaFormat.units) ?? "—",
                             note: snapshot.loopDate.map { "الساعة " + MahaFormat.clock($0) } ?? "", color: MahaColor.insulin)
                    ValueBox(title: "جرعات اليوم", value: MahaFormat.units(snapshot.bolusToday),
                             note: "منذ 00:00", color: MahaColor.insulin)
                }
            }

            Section("الجرعات") {
                if today.isEmpty {
                    Text("ما فيه جرعات اليوم").foregroundColor(.secondary)
                }
                ForEach(today) { dose in
                    HStack {
                        Text(MahaFormat.units(dose.value)).font(.body.weight(.medium))
                        Spacer()
                        Text(MahaFormat.clock(dose.date)).foregroundColor(.secondary)
                    }
                }
            }
        }
        .navigationTitle("الأنسولين")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Carbs

/// Loop's carbs screen: glucose change, totals, and how much of each meal has been absorbed.
struct MahaCarbsPage: View {
    @ObservedObject private var data = SusuData.shared

    private var snapshot: SusuSnapshot { data.snapshot }

    private var meals: [SusuSnapshot.Meal] {
        let start = min(Calendar.current.startOfDay(for: data.now), data.now.addingTimeInterval(-10 * 3600))
        return snapshot.meals.filter { $0.date >= start }.reversed()
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    if snapshot.hasLoopSettings {
                        Text("تغيّر السكر").font(.headline)
                        GlucoseChangeChart(snapshot: snapshot, span: .around(data.now, back: 6, ahead: 0.5))
                            .frame(height: 170)
                    } else {
                        Text("الكارب النشط").font(.headline)
                        ActiveChart(points: snapshot.cobHistory, color: MahaColor.carbs,
                                    span: .around(data.now, back: 6, ahead: 0.5), minimumTop: 10, showsTimes: true)
                            .frame(height: 170)
                    }
                }
                .padding(.vertical, 6)
            }

            Section {
                HStack {
                    ValueBox(title: "الكارب النشط", value: snapshot.cob.map(MahaFormat.grams) ?? "—",
                             note: snapshot.loopDate.map { "الساعة " + MahaFormat.clock($0) } ?? "", color: MahaColor.carbs)
                    ValueBox(title: "مجموع الكارب", value: MahaFormat.grams(snapshot.carbsToday),
                             note: "منذ 00:00", color: MahaColor.carbs)
                }
            }

            Section {
                if meals.isEmpty {
                    Text("ما فيه وجبات مسجلة").foregroundColor(.secondary)
                }
                ForEach(meals) { meal in
                    MealRow(meal: meal, status: snapshot.absorption[meal.index])
                }
            } header: {
                Text("الوجبات")
            } footer: {
                if snapshot.hasLoopSettings {
                    Text("الكمية الممتصة محسوبة في هذا الجوال، وممكن تختلف شوي عن جوال سوسو.")
                } else {
                    Text("كم انمتص من كل وجبة يظهر هنا لما توصل إعدادات اللوب من جوال سوسو.")
                }
            }
        }
        .navigationTitle("الكارب")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct MealRow: View {
    let meal: SusuSnapshot.Meal
    let status: CarbAbsorption.Status?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(MahaFormat.grams(meal.grams)).font(.title3.weight(.semibold))
                if let food = meal.food, !food.isEmpty { Text(food) }
                Spacer()
                Text(MahaFormat.clock(meal.date) + " + " + MahaFormat.duration(meal.absorptionTime))
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
            if let status {
                ProgressView(value: min(max(status.observed / meal.grams, 0), 1))
                    .tint(MahaColor.carbs)
                HStack {
                    Text("امتُص " + MahaFormat.grams(status.observed)).foregroundColor(absorbedColor(status))
                    Spacer()
                    Text(MahaFormat.duration(status.isActive ? status.totalDuration : status.observedDuration))
                        .foregroundColor(.secondary)
                }
                .font(.subheadline)
            }
        }
        .padding(.vertical, 4)
    }

    /// Loop's colors: green while absorbing, gray when it matched, orange when it did not.
    private func absorbedColor(_ status: CarbAbsorption.Status) -> Color {
        if status.isActive { return MahaColor.carbs }
        let share = status.observed / meal.grams
        return share >= 0.9 && share <= 1.1 ? .secondary : .orange
    }
}
