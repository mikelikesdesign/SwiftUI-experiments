//
//  swipe_rowsApp.swift
//  swipe rows
//
//  A prototype for clearing several messages in one go: swipe one off to
//  the left, as usual, and without lifting carry on down or up the list,
//  and the ones the thumb passes go with it.
//

import SwiftUI

@main
struct swipe_rowsApp: App {
    var body: some Scene {
        WindowGroup {
            InboxView()
                .ignoresSafeArea()
        }
    }
}

private struct InboxView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> InboxViewController {
        InboxViewController()
    }

    func updateUIViewController(_ uiViewController: InboxViewController, context: Context) {}
}
