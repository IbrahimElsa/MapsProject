//
//  LeafletMapView.swift
//  MapsProject
//
//  SwiftUI wrapper around a WKWebView that renders a bundled Leaflet map.
//  Hops are pushed into the map imperatively through `LeafletMapController`,
//  which bridges to the JavaScript `addHop` / `reset` functions defined in
//  map.html.
//

import SwiftUI
import WebKit

/// Controls the Leaflet map from Swift. JavaScript calls made before the web
/// content finishes loading are queued and flushed once it is ready.
@MainActor
final class LeafletMapController {
    fileprivate weak var webView: WKWebView?
    private var isLoaded = false
    private var pending: [String] = []

    /// Drops a numbered marker and extends the route polyline.
    func addHop(index: Int, latitude: Double, longitude: Double, label: String) {
        let safeLabel = label
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
        run("window.addHop(\(index), \(latitude), \(longitude), '\(safeLabel)');")
    }

    /// Pans and zooms the map to a previously added hop and opens its popup.
    func focusHop(index: Int) {
        run("window.focusHop(\(index));")
    }

    /// Clears the map for a new trace.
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
            pending.append(js)
        }
    }

    private func evaluate(_ js: String) {
        webView?.evaluateJavaScript(js)
    }
}

struct LeafletMapView: UIViewRepresentable {
    let controller: LeafletMapController

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView()
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.scrollView.isScrollEnabled = false
        controller.attach(webView)

        if let url = Self.mapURL() {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    /// Locates map.html whether the web assets are bundled as a folder
    /// reference (in a `web` subdirectory) or flattened into the bundle root.
    private static func mapURL() -> URL? {
        Bundle.main.url(forResource: "map", withExtension: "html", subdirectory: "web")
            ?? Bundle.main.url(forResource: "map", withExtension: "html")
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let controller: LeafletMapController

        init(controller: LeafletMapController) {
            self.controller = controller
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            MainActor.assumeIsolated {
                controller.markLoaded()
            }
        }
    }
}
