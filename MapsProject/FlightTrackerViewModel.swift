//
//  FlightTrackerViewModel.swift
//  MapsProject
//
//  Drives the ADS-B flight tracker tab: polls the aircraft service, runs the
//  active `FilterSet` off the main actor via `FilterEngine`, and pushes only
//  the filtered result into the Leaflet map. The raw fleet is fetched once per
//  poll at a fixed wide radius; every filter (including distance) then narrows
//  it client-side, which is the concurrency/performance story the map exists
//  to showcase.
//

import Foundation
import Observation

@MainActor
@Observable
final class FlightTrackerViewModel {

    /// Active filters. Mutating any field (including through a SwiftUI binding
    /// to a nested property) persists the set and re-runs filtering; toggling
    /// the military feed additionally forces an immediate refetch, since that
    /// changes which endpoint we hit.
    var filters: FilterSet {
        didSet {
            persistFilters()
            if filters.militaryOnly != oldValue.militaryOnly {
                Task { await fetchOnce() }
            } else if filters != oldValue {
                scheduleFilter()
            }
        }
    }

    /// The most recent filtered result, mirrored for the map.
    private(set) var visibleAircraft: [Aircraft] = []

    /// Total aircraft returned by the last successful fetch (the "M" in "N of M").
    private(set) var totalCount: Int = 0

    /// Aircraft the user tapped on the map; drives the detail sheet.
    var selectedAircraft: Aircraft?

    /// User-facing error from the last fetch, if any.
    private(set) var errorMessage: String?

    /// Whether a poll loop is currently active.
    private(set) var isPolling = false

    /// Owns the map so filtered results can be pushed imperatively.
    let mapController = FlightMapController()

    // MARK: - Configuration

    /// Search anchored on Tampa (the project's target locale).
    static let searchCenter = Coordinate(latitude: 27.95, longitude: -82.46)
    /// Fetch a wide fixed radius; the distance filter narrows it client-side.
    private static let searchRadiusNM = 250.0
    private static let pollInterval: Duration = .seconds(8)
    private static let filterDebounce: Duration = .milliseconds(150)
    private static let filtersDefaultsKey = "flightTracker.filterSet"

    private let service: AircraftService
    private let filterEngine = FilterEngine()

    /// The unfiltered fleet from the last fetch, kept so filter changes can be
    /// re-applied without a network round-trip.
    private var allAircraft: [Aircraft] = []

    private var pollTask: Task<Void, Never>?
    private var filterTask: Task<Void, Never>?

    // MARK: - Init

    init(service: AircraftService? = nil) {
        self.service = service ?? ADSBLolService()
        self.filters = Self.loadFilters()

        mapController.onSelectAircraft = { [weak self] hex in
            self?.selectAircraft(hex: hex)
        }
    }

    var shownCount: Int { visibleAircraft.count }

    // MARK: - Polling lifecycle

    /// Starts polling if not already running. Safe to call repeatedly (e.g. on
    /// every `scenePhase == .active`).
    func startPolling() {
        guard pollTask == nil else { return }
        isPolling = true
        pollTask = Task { [weak self] in
            await self?.pollLoop()
        }
    }

    /// Suspends polling — call when the app backgrounds. In-flight results are
    /// discarded on the next `startPolling`.
    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
        isPolling = false
    }

    private func pollLoop() async {
        while !Task.isCancelled {
            await fetchOnce()
            try? await Task.sleep(for: Self.pollInterval)
        }
    }

    private func fetchOnce() async {
        do {
            let aircraft = try await service.fetch(
                center: Self.searchCenter,
                radiusNM: Self.searchRadiusNM,
                militaryOnly: filters.militaryOnly
            )
            guard !Task.isCancelled else { return }
            allAircraft = aircraft
            totalCount = aircraft.count
            errorMessage = nil
            await applyFilters()
        } catch is CancellationError {
            // Expected on stop/background.
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? "Couldn't reach the aircraft feed."
        }
    }

    // MARK: - Filtering

    /// Debounces filter re-runs so a slider drag doesn't recompute and cross the
    /// JS bridge on every pixel of movement.
    private func scheduleFilter() {
        filterTask?.cancel()
        filterTask = Task { [weak self] in
            try? await Task.sleep(for: Self.filterDebounce)
            guard let self, !Task.isCancelled else { return }
            await self.applyFilters()
        }
    }

    private func applyFilters() async {
        let result = await filterEngine.apply(filters, to: allAircraft, center: Self.searchCenter)
        visibleAircraft = result
        mapController.setAircraft(result)
    }

    func resetFilters() {
        filters = FilterSet()
    }

    // MARK: - Selection

    private func selectAircraft(hex: String) {
        selectedAircraft = allAircraft.first { $0.icaoHex == hex }
    }

    // MARK: - Persistence

    private func persistFilters() {
        guard let data = try? JSONEncoder().encode(filters) else { return }
        UserDefaults.standard.set(data, forKey: Self.filtersDefaultsKey)
    }

    private static func loadFilters() -> FilterSet {
        guard let data = UserDefaults.standard.data(forKey: filtersDefaultsKey),
              let set = try? JSONDecoder().decode(FilterSet.self, from: data) else {
            return FilterSet()
        }
        return set
    }
}
