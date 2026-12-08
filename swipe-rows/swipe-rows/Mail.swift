//
//  Mail.swift
//  swipe rows
//
//  A list with plenty in it that nobody needs to keep: updates from coding
//  agents at work on an iOS app.
//

import Foundation

struct Message {
    /// The task, and what the agent has to say about it.
    let sender: String
    let opening: String
    let when: String
    var isUnread = false
}

enum Mail {
    static let inbox: [Message] = [
        Message(sender: "Migrate settings to SwiftUI", opening: "Should the colour picker stay in UIKit behind a wrapper, or be rebuilt? Waiting on you.", when: "5m", isUnread: true),
        Message(sender: "Fix list scrolling hitch", opening: "Row identity was changing on every update. It is stable now and scrolling is smooth.", when: "20m", isUnread: true),
        Message(sender: "Bump deployment target", opening: "Updated the min version and removed the availability checks that no longer do anything.", when: "1h"),
        Message(sender: "Dark mode for onboarding", opening: "Replaced the hard-coded colours with asset catalogue colours. Screenshots attached.", when: "1h"),
        Message(sender: "Swift Testing migration", opening: "Working through the old test cases. Nothing is failing that passed before.", when: "2h"),
        Message(sender: "Dynamic Type audit", opening: "Some screens clipped at the largest sizes. Most are fixed; the tab bar needs a design decision.", when: "3h", isUnread: true),
        Message(sender: "Bump deployment target", opening: "Every scheme compiles with no new warnings.", when: "1d"),
        Message(sender: "Share extension crash", opening: "The extension reads shared storage before it exists on a fresh install. A fix is on the branch.", when: "1d", isUnread: true),
        Message(sender: "Replace NavigationView", opening: "Every screen now uses NavigationStack, and deep links go through one path.", when: "1d"),
        Message(sender: "Swift Testing migration", opening: "Converted the networking tests. Parameterised cases made the file much shorter.", when: "1d"),
        Message(sender: "Localise new strings", opening: "Moved the remaining strings into the string catalogue, with comments for translators.", when: "1d"),
        Message(sender: "Widget timeline refresh", opening: "The widget asked for a reload on every launch. It now reloads only when the data changes.", when: "2d"),
        Message(sender: "Swift Testing migration", opening: "Plan: models first, then networking, then the view models. UI tests stay as they are.", when: "2d"),
        Message(sender: "Diffable data source", opening: "The collection view no longer reloads everything. Inserts and deletes animate as they should.", when: "2d"),
        Message(sender: "Lint pass", opening: "Cleared the warnings, mostly unused imports and force unwraps in the tests.", when: "2d"),
        Message(sender: "Bump deployment target", opening: "Checking which availability checks and fallbacks can go.", when: "3d"),
        Message(sender: "Keyboard avoidance in chat", opening: "The composer sat under the keyboard on iPad. It follows the keyboard layout guide now.", when: "3d"),
        Message(sender: "App Intents for shortcuts", opening: "Added intents for a new entry, search, and opening today. They show in Spotlight.", when: "3d"),
        Message(sender: "Observable migration", opening: "Some view models are shared with the watch app. Move those as well, or leave them for now?", when: "4d"),
        Message(sender: "Lint pass", opening: "Running the linter over the whole project before touching anything.", when: "4d"),
        Message(sender: "Image cache memory", opening: "Capped the cache and downsample on decode. The gallery uses far less memory.", when: "5d"),
        Message(sender: "Localise new strings", opening: "Looking for strings that are still written into the views.", when: "5d"),
        Message(sender: "Dark mode for onboarding", opening: "Listing every colour the onboarding screens use.", when: "6d"),
        Message(sender: "Launch time", opening: "Moved the database open off the main thread. Cold launch is noticeably quicker.", when: "6d"),
        Message(sender: "Replace NavigationView", opening: "No warnings left about deprecated navigation.", when: "1w"),
        Message(sender: "Accessibility labels", opening: "Icon buttons that had no label are all named, and the custom slider is adjustable.", when: "1w"),
    ]
}
