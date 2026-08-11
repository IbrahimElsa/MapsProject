//
//  AircraftService.swift
//  MapsProject
//
//  Networking layer for live aircraft, hidden behind a protocol so a second
//  provider (e.g. OpenSky) can be swapped in without touching the view model
//  or map. The concrete `ADSBLolService` talks to the community-run adsb.lol
//  v2 API, which needs no auth.
//
//  Fetch + decode happen off the main actor (the service is a plain `actor`),
//  and raw payloads are normalized into `Aircraft` here so the rest of the app
//  never sees provider-specific field names or quirks.
//

import Foundation

/// Errors surfaced to the view model for user-facing messaging.
enum AircraftServiceError: LocalizedError {
    case badResponse
    case rateLimited
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .badResponse: return "The aircraft feed returned an unexpected response."
        case .rateLimited: return "The aircraft feed is rate-limiting requests. Backing off…"
        case .httpStatus(let code): return "The aircraft feed responded with HTTP \(code)."
        }
    }
}

/// Abstracts a live-aircraft data source. Implementations must be safe to call
/// concurrently and must return already-normalized `Aircraft` values.
protocol AircraftService: Sendable {
    /// Fetches aircraft near `center`.
    /// - Parameters:
    ///   - center: The geographic center of the search.
    ///   - radiusNM: Search radius in nautical miles (provider may cap this).
    ///   - militaryOnly: When true, queries the dedicated military feed instead
    ///     of the positional search.
    func fetch(center: Coordinate, radiusNM: Double, militaryOnly: Bool) async throws -> [Aircraft]
}

// MARK: - adsb.lol

/// Primary provider. Docs: https://api.adsb.lol/docs
///
/// Endpoints used:
///   - `/v2/lat/{lat}/lon/{lon}/dist/{nm}` — aircraft within `nm` of a point
///   - `/v2/mil`                            — military aircraft, network-wide
actor ADSBLolService: AircraftService {

    private let session: URLSession
    private let decoder = JSONDecoder()

    /// adsb.lol caps the positional search radius at 250 NM.
    private static let maxRadiusNM = 250.0
    private static let base = "https://api.adsb.lol/v2"

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetch(center: Coordinate, radiusNM: Double, militaryOnly: Bool) async throws -> [Aircraft] {
        let url = try endpoint(center: center, radiusNM: radiusNM, militaryOnly: militaryOnly)

        var request = URLRequest(url: url)
        request.setValue("MapsProject-ADSB/1.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)

        if let http = response as? HTTPURLResponse {
            switch http.statusCode {
            case 200...299: break
            case 429: throw AircraftServiceError.rateLimited
            default: throw AircraftServiceError.httpStatus(http.statusCode)
            }
        }

        let payload = try decoder.decode(FeedResponse.self, from: data)
        return payload.ac?.compactMap { $0.normalized(militaryFeed: militaryOnly) } ?? []
    }

    private func endpoint(center: Coordinate, radiusNM: Double, militaryOnly: Bool) throws -> URL {
        let string: String
        if militaryOnly {
            string = "\(Self.base)/mil"
        } else {
            let dist = Int(min(radiusNM, Self.maxRadiusNM).rounded())
            string = "\(Self.base)/lat/\(center.latitude)/lon/\(center.longitude)/dist/\(dist)"
        }
        guard let url = URL(string: string) else { throw AircraftServiceError.badResponse }
        return url
    }
}

// MARK: - Raw payload

/// Mirrors the adsb.lol v2 JSON envelope. Only the fields we consume are decoded.
private struct FeedResponse: Decodable {
    let ac: [RawAircraft]?
}

/// One raw aircraft record. adsb.lol has a couple of decoding quirks handled here:
///   - `alt_baro` is either an integer (feet) or the string `"ground"`.
///   - `flight` (callsign) is space-padded.
///   - `lat`/`lon` are absent for aircraft without a position fix.
private struct RawAircraft: Decodable {
    let hex: String?
    let flight: String?
    let lat: Double?
    let lon: Double?
    let altBaro: AltBaro?
    let gs: Double?
    let track: Double?
    let baroRate: Double?
    let squawk: String?
    let seen: Double?
    let dbFlags: Int?

    enum CodingKeys: String, CodingKey {
        case hex, flight, lat, lon, gs, track, squawk, seen
        case altBaro = "alt_baro"
        case baroRate = "baro_rate"
        case dbFlags
    }

    /// `alt_baro` is polymorphic: a number in feet, or `"ground"`.
    enum AltBaro: Decodable {
        case feet(Double)
        case ground

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(Double.self) {
                self = .feet(value)
            } else if let text = try? container.decode(String.self), text == "ground" {
                self = .ground
            } else {
                self = .ground
            }
        }

        var feetValue: Double? {
            if case .feet(let v) = self { return v }
            return nil
        }
    }

    /// Converts to the app model, or `nil` when the record is unusable (no hex
    /// or no position fix — those must never reach the map, per the handoff).
    func normalized(militaryFeed: Bool) -> Aircraft? {
        guard let hex, !hex.isEmpty, let lat, let lon else { return nil }

        let onGround: Bool
        if case .ground = altBaro { onGround = true } else { onGround = false }

        let callsign = flight?.trimmingCharacters(in: .whitespaces)
        let isMilitary = militaryFeed || ((dbFlags ?? 0) & 1) == 1

        return Aircraft(
            icaoHex: hex.lowercased(),
            callsign: (callsign?.isEmpty ?? true) ? nil : callsign,
            coordinate: Coordinate(latitude: lat, longitude: lon),
            baroAltitude: altBaro?.feetValue,
            groundSpeed: gs,
            trueTrack: track,
            verticalRate: baroRate,
            onGround: onGround,
            squawk: squawk,
            isMilitary: isMilitary,
            lastSeen: seen
        )
    }
}
