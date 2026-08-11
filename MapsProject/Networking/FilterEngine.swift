//
//  FilterEngine.swift
//  MapsProject
//
//  Applies a `FilterSet` to a fleet of aircraft off the main actor. This is the
//  piece the project is really about: keeping the (potentially expensive)
//  predicate evaluation off the main thread so slider drags never stutter the
//  UI. Only the already-filtered result crosses back to the main actor and into
//  the Leaflet bridge — filtering deliberately does NOT happen in JavaScript.
//

import Foundation

actor FilterEngine {

    /// Returns the subset of `aircraft` matching `filters`, measured from `center`.
    ///
    /// All predicates AND together. Distance is computed with the haversine
    /// formula so the radius filter is accurate regardless of latitude.
    func apply(_ filters: FilterSet, to aircraft: [Aircraft], center: Coordinate) -> [Aircraft] {
        let query = filters.callsignQuery
            .trimmingCharacters(in: .whitespaces)
            .uppercased()
        let squawk = filters.squawk.trimmingCharacters(in: .whitespaces)

        return aircraft.filter { ac in
            // Airborne / on-ground
            if filters.airborneOnly && ac.onGround { return false }

            // Altitude band. Treat on-ground / unknown altitude as 0 ft so it
            // participates sensibly at the low end of the range.
            let altitude = ac.baroAltitude ?? 0
            if altitude < filters.minAltitude || altitude > filters.maxAltitude { return false }

            // Ground-speed band. Unknown speed passes only if the low bound is 0.
            let speed = ac.groundSpeed ?? 0
            if speed < filters.minSpeed || speed > filters.maxSpeed { return false }

            // Callsign / operator prefix.
            if !query.isEmpty {
                guard let callsign = ac.callsign?.uppercased(),
                      callsign.contains(query) else { return false }
            }

            // Exact squawk.
            if !squawk.isEmpty && ac.squawk != squawk { return false }

            // Vertical trend.
            if !matchesTrend(ac, filters.verticalTrend) { return false }

            // Distance radius.
            if Self.distanceNM(from: center, to: ac.coordinate) > filters.maxDistance { return false }

            return true
        }
    }

    private func matchesTrend(_ ac: Aircraft, _ trend: VerticalTrend) -> Bool {
        guard trend != .any else { return true }
        let rate = ac.verticalRate ?? 0
        switch trend {
        case .climbing: return rate > 100
        case .descending: return rate < -100
        case .level: return abs(rate) <= 100
        case .any: return true
        }
    }

    // MARK: - Distance

    /// Great-circle distance between two coordinates, in nautical miles.
    static func distanceNM(from a: Coordinate, to b: Coordinate) -> Double {
        let earthRadiusNM = 3440.065
        let lat1 = a.latitude * .pi / 180
        let lat2 = b.latitude * .pi / 180
        let dLat = (b.latitude - a.latitude) * .pi / 180
        let dLon = (b.longitude - a.longitude) * .pi / 180

        let h = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return earthRadiusNM * 2 * atan2(sqrt(h), sqrt(1 - h))
    }
}
