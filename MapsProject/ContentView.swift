//
//  ContentView.swift
//  MapsProject
//
//  Traceroute UI: enter a host, watch hops populate live, and see the path
//  drawn on a Leaflet map.
//

import SwiftUI

struct ContentView: View {
    @State private var viewModel: TracerouteViewModel

    init() {
        _viewModel = State(initialValue: TracerouteViewModel())
    }

    init(viewModel: TracerouteViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color(.systemGroupedBackground).ignoresSafeArea()

                VStack(spacing: 14) {
                    inputCard
                    mapCard
                    hopPanel
                }
                .padding(.horizontal)
                .padding(.top, 4)
            }
            .navigationTitle("Traceroute")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var canStart: Bool {
        !viewModel.host.trimmingCharacters(in: .whitespaces).isEmpty
    }

    // MARK: - Input

    private var inputCard: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)

                TextField("Host or IP (e.g. google.com)", text: $viewModel.host)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .onSubmit { if canStart { viewModel.start() } }

                if !viewModel.host.isEmpty {
                    Button {
                        viewModel.host = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Button(action: toggle) {
                Image(systemName: viewModel.isRunning ? "stop.fill" : "arrow.right")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(
                        (viewModel.isRunning ? Color.red : (canStart ? Color.accentColor : Color.gray)).gradient,
                        in: Circle()
                    )
                    .shadow(color: (viewModel.isRunning ? Color.red : Color.accentColor).opacity(canStart ? 0.35 : 0),
                            radius: 6, y: 3)
            }
            .disabled(!canStart && !viewModel.isRunning)
            .animation(.easeInOut(duration: 0.15), value: viewModel.isRunning)
        }
    }

    private func toggle() {
        if viewModel.isRunning {
            viewModel.stop()
        } else {
            viewModel.start()
        }
    }

    // MARK: - Map

    private var mapCard: some View {
        LeafletMapView(controller: viewModel.mapController)
            .frame(height: 300)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.black.opacity(0.08), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.12), radius: 10, y: 5)
    }

    // MARK: - Hop panel

    private var hopPanel: some View {
        VStack(spacing: 0) {
            summaryHeader
            Divider()
            hopContent
        }
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.black.opacity(0.06), lineWidth: 1)
        )
        .frame(maxHeight: .infinity)
    }

    private var summaryHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)

            Text("Route")
                .font(.subheadline.weight(.semibold))

            Spacer()

            if viewModel.isRunning {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Tracing…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if !viewModel.hops.isEmpty {
                Text(viewModel.hops.count == 1 ? "1 hop" : "\(viewModel.hops.count) hops")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var hopContent: some View {
        if let error = viewModel.errorMessage {
            ContentUnavailableView("Trace Failed",
                                   systemImage: "exclamationmark.triangle",
                                   description: Text(error))
                .frame(maxHeight: .infinity)
        } else if viewModel.hops.isEmpty {
            ContentUnavailableView("No Trace Yet",
                                   systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                                   description: Text("Enter a host and tap the arrow to trace the route."))
                .frame(maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(viewModel.hops.enumerated()), id: \.element.id) { index, hop in
                        Button {
                            viewModel.focus(hop)
                        } label: {
                            HopRow(hop: hop,
                                   isFirst: index == 0,
                                   isLast: index == viewModel.hops.count - 1)
                        }
                        .buttonStyle(HopButtonStyle())
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }
}

/// Row press highlight for the hop list.
private struct HopButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.primary.opacity(0.06) : Color.clear)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A single hop rendered as a node on a connected route timeline.
private struct HopRow: View {
    let hop: Hop
    let isFirst: Bool
    let isLast: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            timeline
            info
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    // MARK: Timeline node

    private var timeline: some View {
        ZStack {
            VStack(spacing: 0) {
                Rectangle().fill(isFirst ? Color.clear : lineColor).frame(width: 2)
                Rectangle().fill(isLast ? Color.clear : lineColor).frame(width: 2)
            }
            Circle()
                .fill(Color(.secondarySystemGroupedBackground))
                .frame(width: 36, height: 36)
            node
        }
        .frame(width: 36)
    }

    private var node: some View {
        Text("\(hop.ttl)")
            .font(.system(.footnote, design: .rounded).weight(.bold))
            .foregroundStyle(hop.didTimeout ? Color.secondary : Color.white)
            .frame(width: 30, height: 30)
            .background(nodeFill.gradient, in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(hop.didTimeout ? 0 : 0.6), lineWidth: 1))
            .shadow(color: nodeFill.opacity(hop.didTimeout ? 0 : 0.4), radius: 3, y: 1)
    }

    // MARK: Info

    private var info: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(hop.didTimeout ? "No response" : hop.displayName)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(hop.didTimeout ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let tag = roleTag {
                    Text(tag)
                        .font(.system(size: 10, weight: .bold))
                        .textCase(.uppercase)
                        .foregroundStyle(tagColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(tagColor.opacity(0.15), in: Capsule())
                }
            }

            Label {
                Text(subtitle.text)
            } icon: {
                Image(systemName: subtitle.icon)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
        }
    }

    /// The location line shown under every hop. Distinguishes resolved
    /// locations, private networks, in-progress lookups, and timeouts.
    private var subtitle: (text: String, icon: String) {
        if hop.didTimeout {
            return ("Request timed out", "clock.badge.exclamationmark")
        }
        if let place = placeText {
            return (place, "mappin.circle.fill")
        }
        if let ip = hop.ipAddress, GeoIPService.isPrivateOrReserved(ip) {
            return ("Private network", "house.circle.fill")
        }
        switch hop.locationStatus {
        case .pending:
            return ("Locating…", "location.circle")
        case .resolved, .unavailable:
            return ("Location unavailable", "mappin.slash.circle.fill")
        }
    }

    // MARK: Trailing

    @ViewBuilder
    private var trailing: some View {
        if let rtt = hop.rttMillis {
            Text(String(format: "%.0f ms", rtt))
                .font(.system(.caption, design: .rounded).weight(.semibold))
                .foregroundStyle(latencyColor(rtt))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(latencyColor(rtt).opacity(0.15), in: Capsule())
        }
    }

    // MARK: Styling helpers

    private var lineColor: Color { Color.secondary.opacity(0.3) }

    private var nodeFill: Color {
        if hop.didTimeout { return Color.gray.opacity(0.35) }
        if isLast { return .green }
        if isFirst { return .indigo }
        return .accentColor
    }

    private var roleTag: String? {
        if hop.didTimeout { return nil }
        if isLast { return "Destination" }
        if isFirst { return "Origin" }
        return nil
    }

    private var tagColor: Color { isLast ? .green : .indigo }

    private func latencyColor(_ ms: Double) -> Color {
        switch ms {
        case ..<40: return .green
        case ..<120: return .orange
        default: return .red
        }
    }

    private var placeText: String? {
        guard let location = hop.location else { return nil }
        let text = [location.city, location.country]
            .compactMap { $0 }
            .joined(separator: ", ")
        if !text.isEmpty { return text }
        // Resolved but no city/country — fall back to coordinates.
        return String(format: "%.2f, %.2f", location.latitude, location.longitude)
    }
}

#Preview("Empty") {
    ContentView()
}

#Preview("With hops") {
    let vm = TracerouteViewModel()
    vm.host = "google.com"
    vm.hops = [
        Hop(ttl: 1, ipAddress: "192.168.4.1", rttMillis: 3, locationStatus: .unavailable),
        Hop(ttl: 2, ipAddress: nil),
        Hop(ttl: 3, ipAddress: "74.40.1.65", rttMillis: 28,
            location: GeoLocation(latitude: 0, longitude: 0, city: "Tampa", country: "United States"),
            locationStatus: .resolved),
        Hop(ttl: 4, ipAddress: "108.170.255.9", rttMillis: 96, locationStatus: .pending),
        Hop(ttl: 5, ipAddress: "8.8.8.8", hostname: "dns.google", rttMillis: 165,
            location: GeoLocation(latitude: 0, longitude: 0, city: "Mountain View", country: "United States"),
            locationStatus: .resolved),
    ]
    return ContentView(viewModel: vm)
}
