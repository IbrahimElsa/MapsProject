//
//  Aircraft.swift
//  MapsProject
//
//  Provider-agnostic model for a single aircraft, plus the composable set of
//  filters applied to a fleet. Networking implementations (adsb.lol today,
//  OpenSky later) normalize their raw payloads into `Aircraft` so the map and
//  filter layers never know which source the data came from.
//

import Foundation

/// A geographic coordinate. Kept minimal and `Sendable` so aircraft can cross
/// actor boundaries during off-main-thread filtering.
struct Coordinate: Equatable, Sendable {
    let latitude: Double
    let longitude: Double
}

/// A single aircraft, normalized from whichever provider supplied it.
///
/// `icaoHex` is the stable identity used both for `Identifiable` and for
/// diffing markers on the map, so it must be unique and non-empty.
struct Aircraft: Identifiable, Equatable, Sendable {
    var id: String { icaoHex }

    /// 24-bit ICAO address, lowercase hex (e.g. "a1b2c3").
    let icaoHex: String

    /// Flight/callsign, whitespace-trimmed. `nil` when the aircraft is not
    /// broadcasting one.
    let callsign: String?

    /// Last known position. Aircraft without a position fix are dropped during
    /// normalization, so this is always present.
    let coordinate: Coordinate

    /// Barometric altitude in feet. `nil` when on the ground or unavailable.
    let baroAltitude: Double?

    /// Ground speed in knots.
    let groundSpeed: Double?

    /// True track over ground in degrees (0 = north). Drives marker rotation.
    let trueTrack: Double?

    /// Vertical rate in feet per minute. Positive = climbing.
    let verticalRate: Double?

    /// Whether the aircraft is reporting itself as on the ground.
    let onGround: Bool

    /// Mode-A transponder code (e.g. "1200", or "7700" for an emergency).
    let squawk: String?

    /// Whether the aircraft is flagged military by the provider.
    let isMilitary: Bool

    /// Seconds since this aircraft was last seen by the feed.
    let lastSeen: Double?

    static func == (lhs: Aircraft, rhs: Aircraft) -> Bool {
        lhs.icaoHex == rhs.icaoHex
            && lhs.coordinate == rhs.coordinate
            && lhs.baroAltitude == rhs.baroAltitude
            && lhs.groundSpeed == rhs.groundSpeed
            && lhs.trueTrack == rhs.trueTrack
    }
}

// MARK: - Vertical trend

/// Coarse climb/descend/level classification used by the filter surface.
enum VerticalTrend: String, Codable, CaseIterable, Sendable {
    case any, climbing, descending, level

    var label: String {
        switch self {
        case .any: return "Any"
        case .climbing: return "Climbing"
        case .descending: return "Descending"
        case .level: return "Level"
        }
    }
}

// MARK: - Filter set

/// The full set of active filters. All active filters compose with AND — an
/// aircraft must satisfy every one to be shown.
///
/// `Codable` so it can be persisted across launches (see `FlightTrackerViewModel`).
struct FilterSet: Codable, Equatable, Sendable {
    /// Inclusive altitude band in feet.
    var minAltitude: Double = 0
    var maxAltitude: Double = 50_000

    /// Inclusive ground-speed band in knots.
    var minSpeed: Double = 0
    var maxSpeed: Double = 600

    /// When true, on-ground aircraft are hidden.
    var airborneOnly: Bool = false

    /// When true, only military aircraft are fetched (dedicated adsb.lol endpoint).
    var militaryOnly: Bool = false

    /// Case-insensitive callsign / operator prefix. Empty = no constraint.
    var callsignQuery: String = ""

    /// Exact squawk match. Empty = no constraint.
    var squawk: String = ""

    /// Maximum distance from the search center, in nautical miles.
    var maxDistance: Double = 250

    /// Required vertical trend.
    var verticalTrend: VerticalTrend = .any

    /// The bounds the sliders operate within.
    static let altitudeRange: ClosedRange<Double> = 0...50_000
    static let speedRange: ClosedRange<Double> = 0...600
    static let distanceRange: ClosedRange<Double> = 10...250

    /// Whether this set differs from the untouched defaults — used to show a
    /// "Reset" affordance only when it would do something.
    var isModified: Bool { self != FilterSet() }

    /// Emergency squawk codes surfaced as quick chips.
    static let emergencySquawks = ["7500", "7600", "7700"]
}
