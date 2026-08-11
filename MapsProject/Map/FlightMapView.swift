//
//  FlightMapView.swift
//  MapsProject
//
//  SwiftUI wrapper around a WKWebView rendering the bundled Leaflet flight map
//  (flights.html). The filtered fleet is pushed in imperatively through
//  `FlightMapController`; marker taps come back out through a
//  `WKScriptMessageHandler`.
//
//  Two things worth noting for anyone reading this cold:
//   * The WKWebView is created once in `makeUIView` and held via the controller
//     (which the view model owns), so unrelated SwiftUI redraws never reset the
//     map's zoom/center.
//   * `WKUserContentController.add(_:name:)` retains its handler. To avoid a
//     retain cycle (coordinator owns web view, web view owns handler owns
//     coordinator) the handler is registered through a weak proxy and removed
//     in the coordinator's `deinit`.
//

import SwiftUI
import WebKit

/// Controls the Leaflet flight map from Swift. Calls made before the web content
/// finishes loading are queued and flushed on load.
@MainActor
final class FlightMapController {
    fileprivate weak var webView: WKWebView?
    private var isLoaded = false
    private var pending: [String] = []

    /// Invoked with an aircraft's ICAO hex when its marker is tapped.
    var onSelectAircraft: ((String) -> Void)?

    /// Replaces the visible fleet. The JS side diffs by hex, moving existing
    /// markers with `setLatLng` and adding/removing the rest, so the layer is
    /// never torn down and rebuilt (which would flicker).
    func setAircraft(_ aircraft: [Aircraft]) {
        let payload = aircraft.map(MarkerPayload.init)
        guard let data = try? JSONEncoder().encode(payload),
              let json = String(data: data, encoding: .utf8) else { return }
        run("window.setAircraft(\(json));")
    }

    /// Removes all markers.
    func reset() {
        run("window.reset();")
    }

    fileprivate func attach(_ webView: WKWebView) {
        self.webView = webView
    }

    fileprivate func markLoaded() {
        isLoaded = true
        pending.forEach(evaluate)
        pending.removeAll()
    }

    private func run(_ js: String) {
        if isLoaded {
            evaluate(js)
        } else {
            // Only the most recent fleet snapshot matters; collapse the queue so
            // a slow first load can't leave a backlog of stale updates.
            pending = pending.filter { !$0.hasPrefix("window.setAircraft(") || !js.hasPrefix("window.setAircraft(") }
            pending.append(js)
        }
    }

    private func evaluate(_ js: String) {
        webView?.evaluateJavaScript(js)
    }

    /// Compact per-marker payload sent across the JS bridge.
    private struct MarkerPayload: Encodable {
        let hex: String
        let lat: Double
        let lon: Double
        let track: Double
        let callsign: String
        let alt: Double
        let gs: Double
        let mil: Bool

        init(_ ac: Aircraft) {
            hex = ac.icaoHex
            lat = ac.coordinate.latitude
            lon = ac.coordinate.longitude
            track = ac.trueTrack ?? 0
            callsign = ac.callsign ?? ac.icaoHex.uppercased()
            alt = ac.baroAltitude ?? 0
            gs = ac.groundSpeed ?? 0
            mil = ac.isMilitary
        }
    }
}

struct FlightMapView: UIViewRepresentable {
    let controller: FlightMapController

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // Register the tap handler through a weak proxy so the web view doesn't
        // retain the coordinator (see file header).
        configuration.userContentController.add(
            WeakScriptMessageHandler(context.coordinator),
            name: Coordinator.tapMessageName
        )

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        #if DEBUG
        if #available(iOS 16.4, *) { webView.isInspectable = true }
        #endif
        controller.attach(webView)

        if let url = Self.mapURL() {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    /// Locates flights.html whether the web assets are a folder reference
    /// (`web` subdirectory) or flattened into the bundle root.
    private static func mapURL() -> URL? {
        Bundle.main.url(forResource: "flights", withExtension: "html", subdirectory: "web")
            ?? Bundle.main.url(forResource: "flights", withExtension: "html")
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        static let tapMessageName = "aircraftTap"
        let controller: FlightMapController

        init(controller: FlightMapController) {
            self.controller = controller
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            MainActor.assumeIsolated {
                controller.markLoaded()
            }
        }

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard message.name == Self.tapMessageName,
                  let hex = message.body as? String else { return }
            MainActor.assumeIsolated {
                controller.onSelectAircraft?(hex)
            }
        }
    }
}

/// Weakly forwards script messages to its delegate, breaking the retain cycle
/// that `WKUserContentController.add(_:name:)` would otherwise create.
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var delegate: WKScriptMessageHandler?

    init(_ delegate: WKScriptMessageHandler) {
        self.delegate = delegate
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}
