//
//  RestaurantInfoView.swift
//  map explore
//
//  Created by Michael Lee on 7/17/24.
//

import SwiftUI

struct RestaurantInfoView: View {
    let restaurant: Restaurant
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(restaurant.name)
                .font(.title.bold())
                .lineLimit(2)
            
            Text(restaurant.address)
                .font(.subheadline)
                .lineLimit(2)
            
            HStack(spacing: 20) {
                if let phoneNumber = restaurant.phoneNumber, let phoneURL = restaurant.phoneURL {
                    Link(destination: phoneURL) {
                        ContactLabel(text: phoneNumber, systemImage: "phone.fill")
                    }
                    .layoutPriority(1)
                }
                
                if let websiteName = restaurant.websiteName, let websiteURL = restaurant.websiteURL {
                    Link(destination: websiteURL) {
                        ContactLabel(text: websiteName, systemImage: "globe")
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ContactLabel: View {
    let text: String
    let systemImage: String
    
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.footnote)
            Text(text)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
