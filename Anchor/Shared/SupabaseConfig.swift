//
//  SupabaseConfig.swift
//  Shared (Anchor app and AnchorWidgetExtension)
//
//  Where the account server is, and the key the app and the widget send to it.
//

import Foundation

/// The Supabase project the app signs in to. `AuthClient` takes one as a
/// value, so tests and previews pass their own.
nonisolated struct SupabaseConfig: Equatable, Sendable {
    var url: String
    /// The publishable key, the one meant to ship inside an app. No other key
    /// of the project ever goes in the repo.
    var publishableKey: String

    /// With either value empty the app has no account: no row, no request.
    var isConfigured: Bool { !url.isEmpty && !publishableKey.isEmpty }

    static let live = SupabaseConfig(
        url: "https://vrztmnqkovxomhopunvk.supabase.co",
        publishableKey: "sb_publishable_bSJeQIBxS-f-rZYYjMZr9Q_9x2PiKAQ"
    )
}
