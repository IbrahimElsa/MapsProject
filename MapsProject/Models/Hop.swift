//
//  Hop.swift
//  MapsProject
//
//  Represents a single hop discovered during a traceroute and, when available,
//  its geographic location.
//

import Foundation

/// A geographic location resolved from an IP address.
struct GeoLocation: Equatable, Sendable {
    let latitude: Double
    let longitude: Double
    let city: String?
    let country: String?
}

/// Progress of the asynchronous geo-IP lookup for a hop.
enum LocationStatus: Sendable, Equatable {
    case pending      // lookup not finished yet
    case resolved     // coordinates available in `location`
    case unavailable  // no location (private/reserved IP, or lookup failed)
}

/// A single hop in a traceroute.
///
/// A hop with a `nil` `ipAddress` represents a probe that timed out (shown as
/// `* * *` in traditional traceroute output).
struct Hop: Identifiable, Equatable, Sendable {
    let id = UUID()

    /// The hop number, equal to the TTL used for the probe (1-based).
    let ttl: Int

    /// The responding router's IPv4 address, or `nil` if the probe timed out.
    var ipAddress: String?

    /// Best-effort reverse-DNS hostname for `ipAddress`.
    var hostname: String?

    /// Round-trip time for the probe, in milliseconds.
    var rttMillis: Double?

    /// Geolocation of `ipAddress`, resolved asynchronously after discovery.
    var location: GeoLocation?

    /// Progress of the geo-IP lookup for this hop.
    var locationStatus: LocationStatus = .pending

    /// Whether this hop represents a timed-out probe.
    var didTimeout: Bool { ipAddress == nil }

    /// A short label for display: hostname if known, else IP, else `*`.
    var displayName: String {
        hostname ?? ipAddress ?? "*"
    }

    static func == (lhs: Hop, rhs: Hop) -> Bool {
        lhs.id == rhs.id
    }
}
