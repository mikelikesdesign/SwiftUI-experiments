//
//  MapExploreModel.swift
//  map explore
//
//  Created by Michael Lee on 7/17/24.
//

import MapKit
import Observation

@MainActor
@Observable
final class MapExploreModel {
    private(set) var restaurant = Restaurant.noreetuh
    
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    
    /// Shows a random restaurant near the coordinate, replacing any search still in progress.
    func findRestaurant(near coordinate: CLLocationCoordinate2D) {
        searchTask?.cancel()
        searchTask = Task {
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = "restaurant"
            request.resultTypes = .pointOfInterest
            request.pointOfInterestFilter = MKPointOfInterestFilter(including: [.restaurant])
            request.region = MKCoordinateRegion(center: coordinate, latitudinalMeters: 1000, longitudinalMeters: 1000)
            
            // If the search fails or finds nothing, keep showing the current restaurant.
            guard let response = try? await MKLocalSearch(request: request).start(),
                  !Task.isCancelled,
                  let mapItem = response.mapItems.randomElement() else { return }
            
            restaurant = Restaurant(mapItem: mapItem)
        }
    }
}
