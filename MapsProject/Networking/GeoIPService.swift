//
//  GeoIPService.swift
//  MapsProject
//
//  Resolves IPv4 addresses to geographic coordinates using the free ipwho.is
//  HTTPS API (no key required). Results are cached in-memory, and private /
//  reserved addresses are skipped without a network round-trip.
//

import Foundation

actor GeoIPService {

    private var cache: [String: GeoLocation] = [:]
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    /// Looks up the location of `ip`. Returns `nil` for private/reserved
    /// addresses and for public addresses the provider cannot locate.
    func lookup(_ ip: String) async throws -> GeoLocation? {
        if let cached = cache[ip] { return cached }
        if Self.isPrivateOrReserved(ip) { return nil }

        guard let url = URL(string: "https://ipwho.is/\(ip)") else { return nil }

        let (data, _) = try await session.data(from: url)
        let response = try JSONDecoder().decode(Response.self, from: data)

        guard response.success,
              let latitude = response.latitude,
              let longitude = response.longitude else {
            return nil
        }

        let location = GeoLocation(latitude: latitude,
                                   longitude: longitude,
                                   city: response.city,
                                   country: response.country)
        cache[ip] = location
        return location
    }

    // MARK: - Response

    /// Minimal subset of the ipwho.is JSON payload.
    private struct Response: Decodable {
        let success: Bool
        let latitude: Double?
        let longitude: Double?
        let city: String?
        let country: String?
    }

    // MARK: - Private-range filtering

    /// Returns `true` for IPv4 ranges that will never geolocate: RFC 1918
    /// private space, loopback, link-local, and CGNAT.
    static func isPrivateOrReserved(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return true }
        let (a, b) = (parts[0], parts[1])

        switch a {
        case 10, 127: return true                    // private, loopback
        case 169 where b == 254: return true         // link-local
        case 172 where (16...31).contains(b): return true // private
        case 192 where b == 168: return true         // private
        case 100 where (64...127).contains(b): return true // CGNAT
        case 0: return true                          // "this network"
        default: return false
        }
    }
}
