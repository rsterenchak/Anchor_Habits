//
//  AnchorApp.swift
//  Anchor
//
//  Created by Robert Sterenchak on 12/6/26.
//

import SwiftUI
import SwiftData

@main
struct AnchorApp: App {
    /// The on-disk store in the App Group, opened once at launch.
    private let store: AnchorStore?
    private let storeError: String?

    init() {
        do {
            store = AnchorStore(container: try AnchorPersistence.makeContainer())
            storeError = nil
        } catch {
            store = nil
            storeError = error.localizedDescription
        }
    }

    var body: some Scene {
        WindowGroup {
            if let store {
                ContentView(store: store)
                    .modelContainer(store.container)
            } else {
                Text("Could not open the habit store. \(storeError ?? "")")
                    .padding()
            }
        }
    }
}
