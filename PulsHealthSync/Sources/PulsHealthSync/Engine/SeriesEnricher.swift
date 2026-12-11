import Foundation
import HealthKit
import CoreLocation

/// Permission for a quantity type applies across workouts. Remember undetermined
/// types for this pass only so later syncs and exports can try them again.
struct WorkoutStreamAccess {
    private(set) var undeterminedTypes: Set<String> = []

    mutating func points(
        for identifier: String, read: () async throws -> [SeriesPoint]
    ) async throws -> [SeriesPoint] {
        try Task.checkCancellation()
        guard !undeterminedTypes.contains(identifier) else { return [] }
        do {
            return try await read()
        } catch let error as HKError where error.code == .errorAuthorizationNotDetermined {
            undeterminedTypes.insert(identifier)
            return []
        } catch {
            if SeriesEnricher.isPhaseAbortingError(error) { throw error }
            return []
        }
    }
}

/// Fetches the secondary data attached to series-style samples: heartbeat offsets,
/// ECG voltage traces, workout GPS routes, and workout effort scores. These all
/// require follow-up queries that `SampleMapper` (synchronous) can't run.
struct SeriesEnricher: Sendable {
    let healthStore: HKHealthStore

    // MARK: - Heartbeat series

    func heartbeats(for sample: HKHeartbeatSeriesSample) async throws -> [Heartbeat] {
        var out: [Heartbeat] = []
        for try await beat in HKHeartbeatSeriesQueryDescriptor(sample).results(for: healthStore) {
            out.append(Heartbeat(
                timeSinceSeriesStart: beat.timeIntervalSinceStart,
                precededByGap: beat.precededByGap
            ))
        }
        return out
    }

    // MARK: - ECG voltages

    func voltagesUV(for ecg: HKElectrocardiogram) async throws -> [Double] {
        let microvolt = HKUnit.voltUnit(with: .micro)
        var out: [Double] = []
        out.reserveCapacity(ecg.numberOfVoltageMeasurements)
        for try await measurement in HKElectrocardiogramQueryDescriptor(ecg).results(for: healthStore) {
            if let quantity = measurement.quantity(for: .appleWatchSimilarToLeadI) {
                out.append(quantity.doubleValue(for: microvolt))
            }
        }
        return out
    }

    // MARK: - Workout routes

    /// All GPS points for a workout, split into payloads of at most
    /// `RoutePayload.maxPointsPerPayload` points so a single NDJSON line stays bounded.
    func routePayloads(for workout: HKWorkout) async throws -> [RoutePayload] {
        let routePredicate = HKSamplePredicate<HKSample>.sample(
            type: HKSeriesType.workoutRoute(),
            predicate: HKQuery.predicateForObjects(from: workout)
        )
        let routes = try await HKSampleQueryDescriptor(
            predicates: [routePredicate], sortDescriptors: []
        ).result(for: healthStore)

        var points: [RoutePoint] = []
        for case let route as HKWorkoutRoute in routes {
            for try await location in HKWorkoutRouteQueryDescriptor(route).results(for: healthStore) {
                points.append(RoutePoint(
                    t: location.timestamp,
                    temporalContext: .deviceCurrent(for: location.timestamp),
                    lat: location.coordinate.latitude,
                    lon: location.coordinate.longitude,
                    alt: location.verticalAccuracy >= 0 ? location.altitude : nil,
                    hAcc: location.horizontalAccuracy >= 0 ? location.horizontalAccuracy : nil,
                    vAcc: location.verticalAccuracy >= 0 ? location.verticalAccuracy : nil,
                    speed: location.speed >= 0 ? location.speed : nil,
                    course: location.course >= 0 ? location.course : nil
                ))
            }
        }
        guard !points.isEmpty else { return [] }
        return stride(from: 0, to: points.count, by: RoutePayload.maxPointsPerPayload).map {
            RoutePayload(
                workoutUUID: workout.uuid,
                points: Array(points[$0 ..< min($0 + RoutePayload.maxPointsPerPayload, points.count)])
            )
        }
    }

    // MARK: - Workout series streams

    /// Quantity types whose intra-workout *curve* (vs a single aggregate) is worth
    /// capturing. Only types also present in the catalog (so we have a canonical
    /// unit) and in a given workout's `allStatistics` are actually queried.
    static let streamableTypes: Set<String> = [
        HKQuantityTypeIdentifier.heartRate,
        .activeEnergyBurned, .basalEnergyBurned,
        .distanceWalkingRunning, .distanceCycling, .distanceSwimming,
        .stepCount, .swimmingStrokeCount,
        .runningSpeed, .runningPower, .runningStrideLength,
        .runningVerticalOscillation, .runningGroundContactTime,
        .cyclingSpeed, .cyclingPower, .cyclingCadence,
        .walkingSpeed, .respiratoryRate, .oxygenSaturation,
    ].map(\.rawValue).reduce(into: Set<String>()) { $0.insert($1) }

    /// Stop on store-wide failures. Route reads also stop for undetermined
    /// route access. Workout quantity reads handle that error per metric first.
    static func isPhaseAbortingError(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        guard let hk = error as? HKError else { return false }
        return hk.code == .errorDatabaseInaccessible
            || hk.code == .errorAuthorizationNotDetermined
    }

    /// Per-type time series for a workout, fetched with `HKQuantitySeriesSampleQuery`
    /// (which expands HealthKit's condensed series-backed samples back into the full
    /// curve). Best-effort: a type that errors on its own or has no points is
    /// skipped, but errors that mean the store is unreadable (see
    /// `isPhaseAbortingError`) are rethrown. Long streams are split into
    /// `maxPointsPerPayload`-sized payloads.
    func seriesPayloads(for workout: HKWorkout, access: inout WorkoutStreamAccess) async throws -> [WorkoutSeriesPayload] {
        let withinWorkout = HKQuery.predicateForObjects(from: workout)
        var out: [WorkoutSeriesPayload] = []
        for type in workout.allStatistics.keys {
            guard Self.streamableTypes.contains(type.identifier),
                  let descriptor = HealthTypeCatalog.descriptor(for: type.identifier),
                  let unit = descriptor.unit else { continue }
            let predicate = HKSamplePredicate.quantitySample(type: type, predicate: withinWorkout)
            let queryDescriptor = HKQuantitySeriesSampleQueryDescriptor(predicate: predicate, options: [])
            var points = try await access.points(for: type.identifier) {
                var points: [SeriesPoint] = []
                for try await result in queryDescriptor.results(for: healthStore)
                where result.quantity.is(compatibleWith: unit) {
                    points.append(SeriesPoint(
                        t: result.dateInterval.start,
                        temporalContext: .deviceCurrent(for: result.dateInterval.start),
                        value: result.quantity.doubleValue(for: unit)
                    ))
                }
                return points
            }
            guard !points.isEmpty else { continue }
            points.sort { $0.t < $1.t }
            for start in stride(from: 0, to: points.count, by: WorkoutSeriesPayload.maxPointsPerPayload) {
                out.append(WorkoutSeriesPayload(
                    workoutUUID: workout.uuid,
                    type: type.identifier,
                    unit: descriptor.unitString,
                    points: Array(points[start ..< min(start + WorkoutSeriesPayload.maxPointsPerPayload, points.count)])
                ))
            }
        }
        return out
    }

    // MARK: - Workout effort (iOS 18)

    /// Effort scores related to a workout, keyed by quantity type identifier in the
    /// same canonical unit the catalog uses ("appleEffortScore").
    @available(iOS 18.0, *)
    func effortScores(for workout: HKWorkout) async -> [String: Double] {
        let descriptor = HKWorkoutEffortRelationshipQueryDescriptor(
            predicate: HKQuery.predicateForObject(with: workout.uuid),
            anchor: nil,
            option: .mostRelevant
        )
        guard let result = try? await descriptor.result(for: healthStore) else { return [:] }
        var out: [String: Double] = [:]
        let unit = HKUnit(from: "appleEffortScore")
        for relationship in result.relationships {
            for case let sample as HKQuantitySample in relationship.samples ?? []
            where sample.quantity.is(compatibleWith: unit) {
                out[sample.quantityType.identifier] = sample.quantity.doubleValue(for: unit)
            }
        }
        return out
    }
}
