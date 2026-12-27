//
//  ProgressiveBlurImage.swift
//  map explore
//
//  Created by Michael Lee on 7/17/24.
//

import SwiftUI

/// An image that gets gradually blurrier and darker towards the bottom.
struct ProgressiveBlurImage: View {
    let name: String
    
    // Each layer is blurrier than the last and fades in lower down.
    private static let layers: [(radius: CGFloat, start: CGFloat, end: CGFloat)] = [
        (2, 0.40, 0.55),
        (5, 0.48, 0.65),
        (10, 0.56, 0.75),
        (20, 0.64, 0.88)
    ]
    
    var body: some View {
        ZStack {
            FilledImage(name: name)
            
            ForEach(Self.layers, id: \.radius) { layer in
                FilledImage(name: name)
                    .blur(radius: layer.radius, opaque: true)
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: layer.start),
                                .init(color: .black, location: layer.end)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
            }
            
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.4),
                    .init(color: .black.opacity(0.55), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

/// Fills the available space with an image, cropping whatever doesn't fit.
private struct FilledImage: View {
    let name: String
    
    var body: some View {
        Color.clear
            .overlay {
                Image(name)
                    .resizable()
                    .scaledToFill()
            }
            .clipped()
    }
}
