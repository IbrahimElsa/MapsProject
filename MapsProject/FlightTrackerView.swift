//
//  FlightTrackerView.swift
//  MapsProject
//
//  The ADS-B flight tracker tab: a live Leaflet map of nearby aircraft with a
//  composable filter surface. Filtering runs off the main actor in the view
//  model; this layer only presents controls, the "N of M shown" count, and a
//  detail sheet for a tapped aircraft.
//

import SwiftUI

struct FlightTrackerView: View {
    @State private var viewModel: FlightTrackerViewModel
    @State private var showFilters = false
    @Environment(\.scenePhase) private var scenePhase

    init() {
        _viewModel = State(initialValue: FlightTrackerViewModel())
    }

    init(viewModel: FlightTrackerViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                FlightMapView(controller: viewModel.mapController)
                    .ignoresSafeArea(edges: .bottom)

                statusBar
                    .padding(.horizontal)
                    .padding(.top, 6)
            }
            .navigationTitle("Flights")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showFilters = true
                    } label: {
                        Image(systemName: viewModel.filters.isModified
                              ? "line.3.horizontal.decrease.circle.fill"
                              : "line.3.horizontal.decrease.circle")
                    }
                    .accessibilityLabel("Filters")
                }
            }
            .sheet(isPresented: $showFilters) {
                FilterSheet(filters: $viewModel.filters,
                            onReset: viewModel.resetFilters)
            }
            .sheet(item: $viewModel.selectedAircraft) { aircraft in
                AircraftDetailSheet(aircraft: aircraft)
            }
            .task { viewModel.startPolling() }
            .onDisappear { viewModel.stopPolling() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    viewModel.startPolling()
                } else {
                    viewModel.stopPolling()
                }
            }
        }
    }

    // MARK: - Status bar

    private var statusBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "airplane")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                Text("\(viewModel.shownCount) of \(viewModel.totalCount) shown")
                    .font(.subheadline.weight(.semibold))
                    .contentTransition(.numericText())
                    .animation(.easeInOut(duration: 0.2), value: viewModel.shownCount)
            }

            if let error = viewModel.errorMessage {
                Divider().frame(height: 16)
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            } else if viewModel.isPolling {
                ProgressView().controlSize(.mini)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.black.opacity(0.06), lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }
}

// MARK: - Filter sheet

/// The filter surface. Every control binds directly into the view model's
/// `FilterSet`, so edits persist and re-filter automatically (debounced).
private struct FilterSheet: View {
    @Binding var filters: FilterSet
    let onReset: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                altitudeSection
                speedSection
                distanceSection
                statusSection
                verticalSection
                squawkSection
                callsignSection
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Reset", role: .destructive, action: onReset)
                        .disabled(!filters.isModified)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.large])
    }

    // MARK: Sections

    private var altitudeSection: some View {
        Section {
            slider(value: minAltitude, in: FilterSet.altitudeRange, step: 500)
            slider(value: maxAltitude, in: FilterSet.altitudeRange, step: 500)
        } header: {
            sectionHeader("Altitude",
                          value: "\(Int(filters.minAltitude).formatted()) – \(Int(filters.maxAltitude).formatted()) ft")
        }
    }

    private var speedSection: some View {
        Section {
            slider(value: minSpeed, in: FilterSet.speedRange, step: 10)
            slider(value: maxSpeed, in: FilterSet.speedRange, step: 10)
        } header: {
            sectionHeader("Ground speed",
                          value: "\(Int(filters.minSpeed)) – \(Int(filters.maxSpeed)) kt")
        }
    }

    private var distanceSection: some View {
        Section {
            Slider(value: $filters.maxDistance, in: FilterSet.distanceRange, step: 5)
        } header: {
            sectionHeader("Distance", value: "Within \(Int(filters.maxDistance)) NM of Tampa")
        }
    }

    private var statusSection: some View {
        Section("Status") {
            Toggle("Airborne only", isOn: $filters.airborneOnly)
            Toggle("Military only", isOn: $filters.militaryOnly)
        }
    }

    private var verticalSection: some View {
        Section("Vertical trend") {
            Picker("Trend", selection: $filters.verticalTrend) {
                ForEach(VerticalTrend.allCases, id: \.self) { trend in
                    Text(trend.label).tag(trend)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private var squawkSection: some View {
        Section {
            HStack(spacing: 8) {
                ForEach(FilterSet.emergencySquawks, id: \.self) { code in
                    let active = filters.squawk == code
                    Button {
                        filters.squawk = active ? "" : code
                    } label: {
                        Text(code)
                            .font(.footnote.weight(.semibold).monospacedDigit())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(active ? Color.red : Color.red.opacity(0.12),
                                        in: Capsule())
                            .foregroundStyle(active ? .white : .red)
                    }
                    .buttonStyle(.plain)
                }
            }
            TextField("Squawk code (e.g. 1200)", text: $filters.squawk)
                .keyboardType(.numberPad)
        } header: {
            Text("Squawk")
        } footer: {
            Text("7500 hijack · 7600 radio failure · 7700 general emergency")
        }
    }

    private var callsignSection: some View {
        Section("Callsign / operator") {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("e.g. UAL, DAL, RCH", text: $filters.callsignQuery)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
            }
        }
    }

    // MARK: Helpers

    private func sectionHeader(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .textCase(nil)
        }
    }

    private func slider(value: Binding<Double>, in range: ClosedRange<Double>, step: Double) -> some View {
        Slider(value: value, in: range, step: step)
    }

    // Clamped bindings so the min handle can never cross the max handle.
    private var minAltitude: Binding<Double> {
        Binding(get: { filters.minAltitude },
                set: { filters.minAltitude = min($0, filters.maxAltitude) })
    }
    private var maxAltitude: Binding<Double> {
        Binding(get: { filters.maxAltitude },
                set: { filters.maxAltitude = max($0, filters.minAltitude) })
    }
    private var minSpeed: Binding<Double> {
        Binding(get: { filters.minSpeed },
                set: { filters.minSpeed = min($0, filters.maxSpeed) })
    }
    private var maxSpeed: Binding<Double> {
        Binding(get: { filters.maxSpeed },
                set: { filters.maxSpeed = max($0, filters.minSpeed) })
    }
}

// MARK: - Detail sheet

/// Read-only detail for a tapped aircraft, presented via the map's message
/// handler → `selectedAircraft`.
private struct AircraftDetailSheet: View {
    let aircraft: Aircraft
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    detailRow("Callsign", aircraft.callsign ?? "—")
                    detailRow("ICAO hex", aircraft.icaoHex.uppercased())
                    if aircraft.isMilitary {
                        HStack {
                            Text("Type")
                            Spacer()
                            Text("Military")
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Color.orange.opacity(0.18), in: Capsule())
                                .foregroundStyle(.orange)
                        }
                    }
                }
                Section("Telemetry") {
                    detailRow("Altitude", aircraft.onGround
                              ? "On ground"
                              : format(aircraft.baroAltitude, unit: "ft"))
                    detailRow("Ground speed", format(aircraft.groundSpeed, unit: "kt"))
                    detailRow("Track", format(aircraft.trueTrack, unit: "°", fractionDigits: 0))
                    detailRow("Vertical rate", format(aircraft.verticalRate, unit: "ft/min"))
                    detailRow("Squawk", aircraft.squawk ?? "—")
                    detailRow("Distance", String(format: "%.0f NM from Tampa",
                        FilterEngine.distanceNM(from: FlightTrackerViewModel.searchCenter,
                                                to: aircraft.coordinate)))
                }
            }
            .navigationTitle(aircraft.callsign ?? aircraft.icaoHex.uppercased())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.medium)
        }
    }

    private func format(_ value: Double?, unit: String, fractionDigits: Int = 0) -> String {
        guard let value else { return "—" }
        return "\(value.formatted(.number.precision(.fractionLength(fractionDigits)))) \(unit)"
    }
}

#Preview {
    FlightTrackerView()
}
