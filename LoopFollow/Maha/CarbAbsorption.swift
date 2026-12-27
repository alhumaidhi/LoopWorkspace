// LoopFollow
// CarbAbsorption.swift

import Foundation

/// How much of each meal has been absorbed, worked out the way Loop does
/// (LoopAlgorithm's `CarbMath.map(to:)` with the piecewise linear model):
/// glucose change that insulin does not explain is credited to the active meals.
enum CarbAbsorption {
    struct Meal: Equatable {
        let date: TimeInterval
        let grams: Double
        let absorptionTime: TimeInterval
    }

    struct Reading: Equatable {
        let date: TimeInterval
        let value: Double
    }

    /// Glucose change between two readings after taking out the insulin effect.
    struct Change: Equatable {
        let start: TimeInterval
        let end: TimeInterval
        let value: Double
    }

    struct Status: Equatable {
        let meal: Meal
        /// Grams seen in the glucose; may exceed the meal's grams.
        let observed: Double
        /// `observed` kept between the slowest expected absorption and the meal's grams.
        let clamped: Double
        /// From the meal to its complete absorption, or to the last reading.
        let observedDuration: TimeInterval
        let timeRemaining: TimeInterval

        var isActive: Bool { timeRemaining > 0 }
        var totalDuration: TimeInterval { observedDuration + timeRemaining }
    }

    static let delay: TimeInterval = 10 * 60
    static let overrun = 1.5
    static let defaultAbsorptionTime: TimeInterval = 3 * 3600
    static let step: TimeInterval = 5 * 60

    // MARK: - Absorption curve

    enum Curve {
        static let rise = 0.15
        static let fall = 0.5
        static let scale = 2.0 / (1.0 + fall - rise)

        /// Share absorbed after a share `t` of the absorption time.
        static func absorbed(at t: Double) -> Double {
            if t <= 0 { return 0 }
            if t < rise { return 0.5 * scale * t * t / rise }
            if t < fall { return scale * (t - 0.5 * rise) }
            if t < 1 {
                let past = t - fall
                return scale * (fall - 0.5 * rise + past * (1 - 0.5 * past / (1 - fall)))
            }
            return 1
        }

        /// Inverse of `absorbed(at:)`.
        static func time(for share: Double) -> Double {
            if share <= 0 { return 0 }
            if share < 0.5 * scale * rise { return (2 * rise * share / scale).squareRoot() }
            if share < scale * (fall - 0.5 * rise) { return 0.5 * rise + share / scale }
            if share < 1 { return 1 - ((1 - fall) * (1 + fall - rise) * (1 - share)).squareRoot() }
            return 1
        }

        static func rate(at t: Double) -> Double {
            if t <= 0 || t >= 1 { return 0 }
            if t < rise { return scale * t / rise }
            if t < fall { return scale }
            return scale * (1 - t) / (1 - fall)
        }
    }

    // MARK: - Glucose changes

    /// `sensitivity` is mg/dL per unit at a time. `doses` are net of scheduled basal.
    static func changes(
        readings: [Reading],
        doses: [LoopInsulinActivity.Dose],
        model: LoopInsulinModel,
        sensitivity: (TimeInterval) -> Double
    ) -> [Change] {
        let sorted = readings.sorted { $0.date < $1.date }
        guard let first = sorted.first, let last = sorted.last, last.date > first.date else { return [] }

        // Cumulative insulin effect on a five-minute grid.
        let gridStart = (first.date / step).rounded(.down) * step
        let count = Int(((last.date - gridStart) / step).rounded(.up)) + 2
        let orderedDoses = doses.sorted { $0.date < $1.date }
        var effects = [Double](repeating: 0, count: count)
        var firstActive = 0
        for index in 1 ..< count {
            let end = gridStart + Double(index) * step
            let start = end - step
            while firstActive < orderedDoses.count, orderedDoses[firstActive].date + model.effectDuration <= start {
                firstActive += 1
            }
            var used = 0.0
            var doseIndex = firstActive
            while doseIndex < orderedDoses.count, orderedDoses[doseIndex].date < end {
                let dose = orderedDoses[doseIndex]
                used += dose.units * (model.percentEffectRemaining(at: start - dose.date) - model.percentEffectRemaining(at: end - dose.date))
                doseIndex += 1
            }
            effects[index] = effects[index - 1] - used * sensitivity(start)
        }

        func effect(at date: TimeInterval) -> Double {
            let index = Int(((date - gridStart) / step).rounded(.up))
            return effects[min(max(index, 0), count - 1)]
        }

        var result: [Change] = []
        var from = sorted[0]
        for reading in sorted.dropFirst() {
            guard reading.date - from.date > 4 * 60 else { continue }
            let unexplained = (reading.value - from.value) - (effect(at: reading.date) - effect(at: from.date))
            result.append(Change(start: from.date, end: reading.date, value: unexplained))
            from = reading
        }
        return result
    }

    // MARK: - Meals

    private final class Builder {
        let meal: Meal
        let gramEffect: Double
        let initialTime: TimeInterval
        let maxTime: TimeInterval
        let maxEnd: TimeInterval
        let lastDate: TimeInterval
        var observedEffect = 0.0
        var completion: TimeInterval?

        init(meal: Meal, gramEffect: Double, lastDate: TimeInterval) {
            self.meal = meal
            self.gramEffect = gramEffect
            initialTime = meal.absorptionTime * CarbAbsorption.overrun
            maxTime = initialTime
            maxEnd = meal.date + maxTime + CarbAbsorption.delay
            self.lastDate = min(maxEnd, max(lastDate, meal.date))
        }

        var observed: Double { observedEffect / gramEffect }
        var remainingEffect: Double { max(meal.grams * gramEffect - observedEffect, 0) }
        var observedDuration: TimeInterval { (completion ?? lastDate) - meal.date }

        var clamped: Double {
            let slowest = meal.grams * Curve.absorbed(at: (lastDate - meal.date - CarbAbsorption.delay) / maxTime)
            return min(meal.grams, max(slowest, observed))
        }

        var timeRemaining: TimeInterval {
            let time = lastDate - meal.date - CarbAbsorption.delay
            guard time > 0 else { return initialTime }
            let limit = max(maxTime - time, 0)
            guard limit > 0 else { return 0 }
            let used = min(Curve.time(for: clamped / meal.grams) * initialTime, maxTime)
            return min(initialTime - used, limit)
        }

        func rate(at time: TimeInterval) -> Double {
            let total = min(observedDuration + timeRemaining, maxTime)
            guard total > 0 else { return 0 }
            return meal.grams / total * Curve.rate(at: time / total)
        }

        func add(_ effect: Double, end: TimeInterval) {
            observedEffect += effect
            if completion == nil, observedEffect + 1e-7 >= meal.grams * gramEffect {
                completion = end
            }
        }
    }

    /// `carbRatio` is grams per unit at a time.
    static func statuses(
        meals: [Meal],
        changes: [Change],
        sensitivity: (TimeInterval) -> Double,
        carbRatio: (TimeInterval) -> Double
    ) -> [Status] {
        let builders: [Builder] = meals
            .filter { $0.grams > 0 && $0.absorptionTime > 0 }
            .sorted { $0.date < $1.date }
            .compactMap { meal in
                let ratio = carbRatio(meal.date)
                let isf = sensitivity(meal.date)
                guard ratio > 0, isf > 0 else { return nil }
                return Builder(meal: meal, gramEffect: isf / ratio, lastDate: changes.last?.end ?? meal.date)
            }

        for change in changes {
            let active = builders.filter { change.start >= $0.meal.date && change.start < $0.maxEnd }
            guard let lastBuilder = active.last else { continue }
            var effect = max(0, change.value)
            var totalRate = active.reduce(0) { $0 + $1.rate(at: change.start - $1.meal.date) }

            for builder in active {
                let rate = builder.rate(at: change.start - builder.meal.date)
                var part = 0.0
                if totalRate > 0 {
                    part = min(builder.remainingEffect, rate / totalRate * effect)
                    totalRate -= rate
                    effect -= part
                }
                builder.add(part, end: change.end)
            }
            // What no meal could take counts as extra on the newest one.
            if effect > 1e-7 {
                lastBuilder.add(effect, end: change.end)
            }
        }

        return builders.map {
            Status(
                meal: $0.meal,
                observed: $0.observed,
                clamped: $0.clamped,
                observedDuration: $0.observedDuration,
                timeRemaining: $0.timeRemaining
            )
        }
    }
}
