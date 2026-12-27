//
//  ContentView.swift
//  map explore
//
//  Created by Michael Lee on 7/17/24.
//

import MapKit
import SwiftUI

struct ContentView: View {
    @State private var model = MapExploreModel()
    
    var body: some View {
        VStack(spacing: 0) {
            RestaurantHeader(restaurant: model.restaurant)
            RestaurantMap(model: model)
        }
        .ignoresSafeArea()
    }
}

/// Top half: a placeholder photo with the restaurant's details.
private struct RestaurantHeader: View {
    let restaurant: Restaurant
    
    var body: some View {
        ProgressiveBlurImage(name: restaurant.photoName)
            .overlay(alignment: .bottom) {
                RestaurantInfoView(restaurant: restaurant)
                    .padding(.horizontal)
                    .padding(.bottom, 4)
            }
    }
}

/// Bottom half: moving the map finds a restaurant near its new center.
private struct RestaurantMap: View {
    let model: MapExploreModel
    @State private var position: MapCameraPosition = .region(Self.initialRegion)
    
    var body: some View {
        Map(position: $position) {
            Annotation(model.restaurant.name, coordinate: model.restaurant.coordinate) {
                RestaurantDot()
                    .id(model.restaurant.name) // Replays the animation for each new restaurant
            }
            .annotationTitles(.hidden)
        }
        .onMapCameraChange(frequency: .onEnd) { context in
            // Ignore changes that come from the map loading rather than the user moving it.
            guard position.positionedByUser else { return }
            model.findRestaurant(near: context.region.center)
        }
    }
    
    private static let initialRegion = MKCoordinateRegion(
        center: Restaurant.noreetuh.coordinate,
        span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
    )
}

/// Marks the restaurant with a dot that pops in and sends out a single ripple.
private struct RestaurantDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasAppeared = false
    
    var body: some View {
        Circle()
            .fill(.white)
            .frame(width: 10, height: 10)
            .padding(7)
            .background(.blue, in: .circle)
            .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
            .scaleEffect(hasAppeared || reduceMotion ? 1 : 0)
            .animation(.spring(duration: 0.45, bounce: 0.4), value: hasAppeared)
            .background {
                Circle()
                    .fill(.blue.opacity(0.45))
                    .scaleEffect(hasAppeared ? 4 : 0.5)
                    .opacity(hasAppeared || reduceMotion ? 0 : 1)
                    .animation(.easeOut(duration: 1.1), value: hasAppeared)
            }
            .onAppear { hasAppeared = true }
    }
}

#Preview {
    ContentView()
}
