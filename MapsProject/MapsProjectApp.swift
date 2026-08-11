//
//  MapsProjectApp.swift
//  MapsProject
//
//  Created by Ibrahim Elsawalhi on 8/9/26.
//

import SwiftUI

@main
struct MapsProjectApp: App {
    var body: some Scene {
        WindowGroup {
            TabView {
                ContentView()
                    .tabItem {
                        Label("Traceroute", systemImage: "point.3.connected.trianglepath.dotted")
                    }

                FlightTrackerView()
                    .tabItem {
                        Label("Flights", systemImage: "airplane")
                    }
            }
        }
    }
}
