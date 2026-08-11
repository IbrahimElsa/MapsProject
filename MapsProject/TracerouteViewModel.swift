//
//  TracerouteViewModel.swift
//  MapsProject
//
//  Orchestrates the traceroute engine, geo-IP resolution, and the Leaflet map.
//  Hops are appended to `hops` as soon as they are discovered (so the list
//  updates live, including timeouts), then geolocated concurrently and pushed
//  onto the map.
//

import Foundation
import Observation

@MainActor
@Observable
final class TracerouteViewModel {

    /// The host or IP the user wants to trace.
    var host: String = ""

    /// Hops discovered so far, in path order.
    var hops: [Hop] = []

    /// Whether a trace is currently running.
    var isRunning: Bool = false

    /// A user-facing error message, if the trace could not start/complete.
    var errorMessage: String?

    /// Owns the map so hops can be pushed to it imperatively.
    let mapController = LeafletMapController()

    private let engine = TracerouteEngine()
    private let geoService = GeoIPService()
    private var traceTask: Task<Void, Never>?

    // MARK: - Control

    func start() {
        let target = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty, !isRunning else { return }

        hops = []
        errorMessage = nil
        mapController.reset()
        isRunning = true

        traceTask = Task { [weak self] in
            await self?.runTrace(target)
        }
    }

    func stop() {
        traceTask?.cancel()
        traceTask = nil
        isRunning = false
    }

    /// Centers the map on the given hop. Hops without a resolved location
    /// (timeouts, private IPs) have no marker, so this is a safe no-op for them.
    func focus(_ hop: Hop) {
        mapController.focusHop(index: hop.ttl)
    }

    // MARK: - Trace loop

    private func runTrace(_ target: String) async {
        var discovered = false

        for await hop in engine.trace(host: target) {
            discovered = true
            hops.append(hop)

            if let ip = hop.ipAddress {
                let id = hop.id
                let number = hop.ttl
                Task { [weak self] in
                    await self?.geolocate(ip: ip, hopID: id, hopNumber: number)
                }
            }
        }

        if !discovered {
            errorMessage = "Couldn't resolve or reach \"\(target)\"."
        }
        isRunning = false
        traceTask = nil
    }

    private func geolocate(ip: String, hopID: UUID, hopNumber: Int) async {
        let location = try? await geoService.lookup(ip)

        guard let index = hops.firstIndex(where: { $0.id == hopID }) else { return }

        guard let location else {
            hops[index].locationStatus = .unavailable
            return
        }

        hops[index].location = location
        hops[index].locationStatus = .resolved

        mapController.addHop(index: hopNumber,
                             latitude: location.latitude,
                             longitude: location.longitude,
                             label: Self.label(hopNumber: hopNumber, ip: ip, location: location))
    }

    private static func label(hopNumber: Int, ip: String, location: GeoLocation) -> String {
        var parts = ["Hop \(hopNumber): \(ip)"]
        let place = [location.city, location.country].compactMap { $0 }.joined(separator: ", ")
        if !place.isEmpty { parts.append(place) }
        return parts.joined(separator: " — ")
    }
}
