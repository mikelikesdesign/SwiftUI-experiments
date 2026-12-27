//
//  Restaurant.swift
//  map explore
//
//  Created by Michael Lee on 7/17/24.
//

import CoreLocation
import MapKit

struct Restaurant {
    let name: String
    let address: String
    let phoneNumber: String?
    let websiteURL: URL?
    let coordinate: CLLocationCoordinate2D
    
    /// One of the five placeholder photos. The same restaurant always gets the same one.
    var photoName: String {
        let seed = name.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return "restaurant_\(seed % 5 + 1)"
    }
    
    var phoneURL: URL? {
        guard let phoneNumber else { return nil }
        let dialable = phoneNumber.filter { $0.isASCII && ($0.isNumber || $0 == "+") }
        return dialable.isEmpty ? nil : URL(string: "tel:\(dialable)")
    }
    
    var websiteName: String? {
        guard let host = websiteURL?.host() else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

extension Restaurant {
    static let noreetuh = Restaurant(
        name: "Noreetuh",
        address: "128 1st Avenue, New York, NY 10009",
        phoneNumber: "(646) 892-3050",
        websiteURL: URL(string: "https://www.noreetuh.com"),
        coordinate: CLLocationCoordinate2D(latitude: 40.7268, longitude: -73.9845)
    )
    
    init(mapItem: MKMapItem) {
        name = mapItem.name ?? "Unknown"
        address = mapItem.placemark.title ?? "Unknown address"
        phoneNumber = mapItem.phoneNumber
        websiteURL = mapItem.url
        coordinate = mapItem.placemark.coordinate
    }
}
