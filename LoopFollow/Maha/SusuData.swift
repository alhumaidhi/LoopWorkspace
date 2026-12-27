// LoopFollow
// SusuData.swift

import Combine
import Foundation

/// What the Arabic screens show, gathered from the data LoopFollow already
/// downloads. Read only: nothing here writes to Nightscout or to Loop.
struct SusuSnapshot {
    struct Point: Identifiable, Equatable {
        let date: Date
        let value: Double
        var id: TimeInterval { date.timeIntervalSince1970 }
    }

    struct BasalStep: Identifiable, Equatable {
        let start: Date
        let end: Date
        /// U/h relative to the scheduled basal.
        let rate: Double
        var id: TimeInterval { start.timeIntervalSince1970 }
    }

    struct Meal: Identifiable, Equatable {
        let index: Int
        let date: Date
        let grams: Double
        let absorptionTime: TimeInterval
        let food: String?
        var id: Int { index }
    }

    enum Reservoir: Equatable {
        case units(Double)
        /// The pod leaves its volume out of many reports; this is the last one it gave.
        case last(Double, Date)
        case aboveLimit
        case unknown
    }

    var glucose: [Point] = []
    var forecast: [Point] = []
    var delta: Double?
    var arrow = ""
    var eventual: Double?

    var iob: Double?
    var cob: Double?
    var iobHistory: [Point] = []
    var cobHistory: [Point] = []

    var boluses: [Point] = []
    var basal: [BasalStep] = []
    var bolusToday = 0.0

    var meals: [Meal] = []
    var carbsToday = 0.0
    var absorption: [Int: CarbAbsorption.Status] = [:]
    var changes: [CarbAbsorption.Change] = []

    var reservoir = Reservoir.unknown
    var loopDate: Date?
    var closedLoop: Bool?
    /// Loop's own settings have reached Nightscout. Without them the absorbed
    /// amounts and the scheduled basal can not be worked out.
    var hasLoopSettings = false

    var latest: Point? { glucose.last }
}

final class SusuData: ObservableObject {
    static let shared = SusuData()

    @Published private(set) var snapshot = SusuSnapshot()
    @Published private(set) var now = Date()

    private var cancellables = Set<AnyCancellable>()
    private var generation = 0
    private let queue = DispatchQueue(label: "com.loopfollow.susudata", qos: .userInitiated)

    private init() {}

    /// Follows the data pipeline. Safe to call repeatedly.
    func start() {
        guard cancellables.isEmpty, let controller = MainViewController.shared else { return }

        controller.chartModel.objectWillChange
            .debounce(for: .milliseconds(400), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)

        Observable.shared.alertLastLoopTime.$value
            .dropFirst()
            .debounce(for: .milliseconds(400), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)

        Timer.publish(every: 30, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] date in self?.now = date }
            .store(in: &cancellables)

        refresh()
    }

    func reload() {
        MainViewController.shared?.refresh()
    }

    // MARK: - Gathering

    func refresh() {
        guard let controller = MainViewController.shared else { return }
        now = Date()
        let nowTime = now.timeIntervalSince1970
        var next = SusuSnapshot()

        next.glucose = controller.bgData
            .map { SusuSnapshot.Point(date: Date(timeIntervalSince1970: $0.date), value: Double($0.sgv)) }
            .sorted { $0.date < $1.date }
        if next.glucose.count > 1 {
            let last = next.glucose[next.glucose.count - 1]
            let prior = next.glucose[next.glucose.count - 2]
            if last.date.timeIntervalSince(prior.date) < 11 * 60 {
                next.delta = last.value - prior.value
            }
        }
        next.arrow = Observable.shared.directionText.value

        let samples = DeviceStatusHistory.shared.state.samples
        next.iobHistory = samples.compactMap { sample in
            sample.iob.map { SusuSnapshot.Point(date: Date(timeIntervalSince1970: sample.date), value: $0) }
        }
        next.cobHistory = samples.compactMap { sample in
            sample.cob.map { SusuSnapshot.Point(date: Date(timeIntervalSince1970: sample.date), value: $0) }
        }
        next.iob = controller.latestIOB?.value ?? next.iobHistory.last?.value
        next.cob = controller.latestCOB?.value ?? next.cobHistory.last?.value

        if let sample = samples.last, nowTime - sample.date < 16 * 60, let forecast = sample.forecast,
           let values = forecast.curves[DeviceStatusHistorySample.Forecast.loopCurve]
        {
            next.forecast = values.enumerated().map { index, value in
                SusuSnapshot.Point(
                    date: Date(timeIntervalSince1970: forecast.start + Double(index) * DeviceStatusHistorySample.Forecast.step),
                    value: Double(value)
                )
            }
            next.eventual = sample.eventualBG
        }

        let loopTime = Observable.shared.alertLastLoopTime.value ?? Storage.shared.lastLoopTime.value
        next.loopDate = loopTime > 0 ? Date(timeIntervalSince1970: loopTime) : nil

        if let units = Storage.shared.lastPumpReservoirU.value {
            next.reservoir = .units(units)
        } else if controller.latestPumpVolume != nil {
            next.reservoir = .aboveLimit
        } else if let reading = Storage.shared.pumpReservoirCache.value?.reading {
            next.reservoir = .last(reading.units, reading.date)
        }

        let midnight = Calendar.current.startOfDay(for: now).timeIntervalSince1970
        let doses = (controller.bolusData + controller.smbData)
            .filter { $0.date <= nowTime && $0.value > 0 }
            .sorted { $0.date < $1.date }
        next.boluses = doses.map { SusuSnapshot.Point(date: Date(timeIntervalSince1970: $0.date), value: $0.value) }
        next.bolusToday = doses.filter { $0.date >= midnight }.reduce(0) { $0 + $1.value }

        let meals = controller.carbData.filter { $0.value > 0 }.sorted { $0.date < $1.date }
        next.meals = meals.enumerated().map { index, meal in
            SusuSnapshot.Meal(
                index: index,
                date: Date(timeIntervalSince1970: meal.date),
                grams: meal.value,
                absorptionTime: meal.absorptionTime > 0 ? TimeInterval(meal.absorptionTime * 60) : CarbAbsorption.defaultAbsorptionTime,
                food: meal.foodType
            )
        }
        next.carbsToday = meals.filter { $0.date >= midnight && $0.date <= nowTime }.reduce(0) { $0 + $1.value }

        // Either Loop sent its settings or someone entered them on the site by
        // hand. The starter profile Nightscout makes for a new site is neither.
        let profile = ProfileManager.shared
        next.closedLoop = profile.loopDosingEnabled
        next.hasLoopSettings = !profile.isfSchedule.isEmpty && !profile.carbRatioSchedule.isEmpty
            && !profile.basalSchedule.isEmpty
            && (profile.loopDosingEnabled != nil || !Self.isStarterProfile(profile))

        generation += 1
        let current = generation

        guard next.hasLoopSettings else {
            snapshot = next
            return
        }

        let overrides = controller.overrideGraphData.map {
            LoopInsulinActivity.Override(start: $0.date, end: $0.endDate, insulinNeedsScaleFactor: $0.insulNeedsScaleFactor)
        }
        let delivered = controller.basalData
        let basalEnd = max(nowTime, delivered.last?.date ?? nowTime)
        let scheduled = profile.scheduledBasalSegments(
            from: Date(timeIntervalSince1970: delivered.first?.date ?? nowTime),
            to: Date(timeIntervalSince1970: basalEnd)
        ).map { MainViewController.basalGraphStruct(basalRate: $0.rate, date: $0.start.timeIntervalSince1970) }

        next.basal = Self.relativeBasal(delivered: delivered, scheduled: scheduled, until: nowTime)

        let basalDoses = LoopInsulinActivity.netBasalDoses(delivered: delivered, scheduled: scheduled, overrides: overrides, until: basalEnd)
        let allDoses = doses.map { LoopInsulinActivity.Dose(date: $0.date, units: $0.value) } + basalDoses
        let model = Storage.shared.loopInsulinModel.value
        let readings = next.glucose.map { CarbAbsorption.Reading(date: $0.date.timeIntervalSince1970, value: $0.value) }
        let entries = next.meals
            .filter { $0.date.timeIntervalSince1970 <= nowTime }
            .map { (index: $0.index, meal: CarbAbsorption.Meal(date: $0.date.timeIntervalSince1970, grams: $0.grams, absorptionTime: $0.absorptionTime)) }

        // Schedules are read here, on the main thread, as five-minute tables.
        let tableStart = min(readings.first?.date ?? nowTime, entries.first?.meal.date ?? nowTime) - 600
        let sensitivity = Self.table(from: tableStart, to: nowTime) { time in
            let factor = Self.factor(at: time, in: overrides)
            return (profile.isf(at: Date(timeIntervalSince1970: time))?.doubleValue(for: .milligramsPerDeciliter) ?? 0) / factor
        }
        let ratio = Self.table(from: tableStart, to: nowTime) { time in
            (profile.carbRatio(at: Date(timeIntervalSince1970: time)) ?? 0) / Self.factor(at: time, in: overrides)
        }

        let base = next
        queue.async { [weak self] in
            let changes = CarbAbsorption.changes(readings: readings, doses: allDoses, model: model, sensitivity: sensitivity)
            let statuses = CarbAbsorption.statuses(meals: entries.map(\.meal), changes: changes, sensitivity: sensitivity, carbRatio: ratio)
            var byIndex: [Int: CarbAbsorption.Status] = [:]
            for entry in entries {
                byIndex[entry.index] = statuses.first { $0.meal == entry.meal }
            }
            DispatchQueue.main.async {
                guard let self, self.generation == current else { return }
                var done = base
                done.changes = changes
                done.absorption = byIndex
                self.snapshot = done
            }
        }
    }

    private static func isStarterProfile(_ profile: ProfileManager) -> Bool {
        profile.isfSchedule.count == 1 && profile.carbRatioSchedule.count == 1 && profile.basalSchedule.count == 1
            && profile.carbRatioSchedule[0].value == 30
            && profile.basalSchedule[0].value == 0.1
            && abs(profile.isfSchedule[0].value.doubleValue(for: .milligramsPerDeciliter) - 100) < 0.01
    }

    private static func factor(at time: TimeInterval, in overrides: [LoopInsulinActivity.Override]) -> Double {
        let value = overrides.last { $0.start <= time && time < $0.end }?.insulinNeedsScaleFactor ?? 1
        return value > 0 ? value : 1
    }

    private static func table(
        from start: TimeInterval,
        to end: TimeInterval,
        value: (TimeInterval) -> Double
    ) -> (TimeInterval) -> Double {
        let step: TimeInterval = 300
        let count = max(1, Int(((end - start) / step).rounded(.up)) + 1)
        let values = (0 ..< count).map { value(start + Double($0) * step) }
        return { time in
            let index = Int(((time - start) / step).rounded(.down))
            return values[min(max(index, 0), values.count - 1)]
        }
    }

    /// Delivered basal less scheduled basal, as steps.
    private static func relativeBasal(
        delivered: [MainViewController.basalGraphStruct],
        scheduled: [MainViewController.basalGraphStruct],
        until end: TimeInterval
    ) -> [SusuSnapshot.BasalStep] {
        guard !scheduled.isEmpty else { return [] }
        var result: [SusuSnapshot.BasalStep] = []
        for index in delivered.indices {
            let start = delivered[index].date
            let stop = min(index + 1 < delivered.count ? delivered[index + 1].date : end, end)
            guard stop > start else { continue }
            let planned = scheduled.last { $0.date <= start }?.basalRate ?? scheduled[0].basalRate
            result.append(SusuSnapshot.BasalStep(
                start: Date(timeIntervalSince1970: start),
                end: Date(timeIntervalSince1970: stop),
                rate: delivered[index].basalRate - planned
            ))
        }
        return result
    }
}
