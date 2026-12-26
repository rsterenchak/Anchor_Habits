//
//  AuthClient+App.swift
//  Anchor
//
//  The app's one sign-in client.
//

import Foundation

extension AuthClient {
    /// Make no other client in the app: its callers share one refresh.
    nonisolated static let shared = AuthClient(
        config: .live,
        transport: URLSessionTransport(),
        store: KeychainSessionStore(),
        onSignOut: { SyncState.shared.clear() }
    )
}
