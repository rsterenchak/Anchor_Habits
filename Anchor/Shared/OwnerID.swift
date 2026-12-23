//
//  OwnerID.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//

import Foundation

/// The local user's ID, stamped on every record.
///
/// Generated once and kept in the App Group's UserDefaults so the app and the
/// widget stamp the same ID. When accounts arrive, this is replaced by the
/// signed-in user's ID.
nonisolated enum OwnerID {
    static let appGroup = "group.com.rsterenchak.anchor"
    private static let key = "ownerID"

    /// The stored ID. The first call creates one and stores it.
    ///
    /// Falls back to `UserDefaults.standard` when the App Group suite is
    /// unavailable. The app and the widget would then not share the ID,
    /// because each process has its own standard defaults.
    static func current(defaults: UserDefaults? = UserDefaults(suiteName: appGroup)) -> UUID {
        let defaults = defaults ?? .standard
        if let stored = defaults.string(forKey: key), let id = UUID(uuidString: stored) {
            return id
        }
        let id = UUID()
        defaults.set(id.uuidString, forKey: key)
        return id
    }
}
