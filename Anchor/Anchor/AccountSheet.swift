//
//  AccountSheet.swift
//  Anchor
//
//  The Habits screen's "Account" row and the sheet it opens, from
//  docs/mockups/account-sheet.html: an email field, then the emailed code,
//  then the signed-in email, the last upload, what a download would change,
//  "Sync now" and "Sign out". Signing in or out, uploading and checking the
//  download change no habit, so nothing here reloads the widget or the
//  reminders.
//
//  The state is in AccountModel, not in the views, and ContentView presents
//  the sheet: the Habits screen is rebuilt each time the app returns to the
//  foreground, which is what reading the code in Mail does, and a sheet of
//  its own would close on the way back.
//

import Observation
import SwiftUI

// MARK: Model

/// What the row and the sheet show, and what their buttons do.
@MainActor @Observable
final class AccountModel {
    /// The sheet's three states.
    enum Screen: Equatable {
        case signedOut
        case codeSent(email: String)
        case signedIn(email: String)
    }

    /// How long the server makes the app wait between two codes.
    static let resendWait: TimeInterval = 60

    private let client: AuthClient
    private let syncState: SyncState
    private let now: () -> Date

    private(set) var status = AccountStatus.signedOut
    /// How the uploads have gone.
    private(set) var sync = SyncStatus()
    /// What the last "Sync now" found a download would change. Kept nowhere
    /// else, and forgotten at sign-out.
    private(set) var downloadCheck: SyncDownload.Check?
    /// Whether "Sync now" is waiting for its upload and check.
    private(set) var isSyncing = false
    /// Goes up by one at each sign-in, for ContentView to upload after it.
    private(set) var signIns = 0
    var isSheetShown = false
    var email = ""
    var code = ""
    /// The email a code was sent to, until it is used or given up.
    private(set) var sentTo: String?
    private(set) var lastSent: Date?
    /// The last failure in plain words, shown under the field.
    private(set) var failure: String?
    /// Whether a call is in flight; the buttons wait for it.
    private(set) var isWorking = false

    init(client: AuthClient, syncState: SyncState = .shared, now: @escaping () -> Date = { .now }) {
        self.client = client
        self.syncState = syncState
        self.now = now
    }

    /// The Account row's value.
    var rowText: String { SyncStatus.rowText(account: status, sync: sync, now: now()) }
    /// The signed-in state's line under the email.
    var syncLine: String { sync.line(now: now()) }

    /// Whether the app has an account server. Without one there is no row.
    var isAvailable: Bool { client.config.isConfigured }

    var screen: Screen {
        if case .signedIn(let email) = status { return .signedIn(email: email) }
        if let sentTo { return .codeSent(email: sentTo) }
        return .signedOut
    }

    // MARK: Rules

    /// Whether `text` has an @ with something on both sides.
    static func isEmail(_ text: String) -> Bool {
        trimmed(text).dropFirst().dropLast().contains("@")
    }

    /// The digits of a typed or pasted code, such as "123456" for "123 456".
    static func digits(in text: String) -> String {
        text.compactMap(\.wholeNumberValue).filter { (0...9).contains($0) }.map(String.init).joined()
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var canSendCode: Bool { !isWorking && Self.isEmail(email) }
    var canSignIn: Bool { !isWorking && Self.digits(in: code).count >= 6 }

    func canSendNewCode(at date: Date) -> Bool {
        guard !isWorking else { return false }
        guard let lastSent else { return true }
        return date.timeIntervalSince(lastSent) >= Self.resendWait
    }

    // MARK: Actions

    /// Reads the account and the sync status again. Makes no request.
    func refresh() async {
        guard isAvailable else { return }
        status = await client.status()
        sync = syncState.status
        if case .signedIn = status {} else { downloadCheck = nil }
    }

    func openSheet() {
        failure = nil
        isSheetShown = true
    }

    func sendCode() async {
        guard canSendCode else { return }
        await send(to: Self.trimmed(email))
    }

    func sendNewCode() async {
        guard let sentTo, canSendNewCode(at: now()) else { return }
        await send(to: sentTo)
    }

    private func send(to address: String) async {
        await run(.sendCode) {
            try await client.sendCode(to: address)
            sentTo = address
            lastSent = now()
            code = ""
        }
    }

    func signIn() async {
        guard let sentTo, canSignIn else { return }
        await run(.verify) {
            try await client.signIn(email: sentTo, code: Self.digits(in: code))
            useDifferentEmail()
            email = ""
            signIns += 1
        }
        await refresh()
    }

    /// Back to the email field, which keeps the email to correct.
    func useDifferentEmail() {
        sentTo = nil
        lastSent = nil
        code = ""
        failure = nil
    }

    func signOut() async {
        guard !isWorking else { return }
        isWorking = true
        await client.signOut()
        isWorking = false
        await refresh()
    }

    /// Runs `sync`, an upload and then a check, which "Sync now" waits for.
    func syncNow(_ sync: () async -> SyncDownload.Check?) async {
        guard !isWorking, !isSyncing else { return }
        isSyncing = true
        downloadCheck = await sync()
        isSyncing = false
        await refresh()
    }

    private func run(_ step: AuthError.Step, _ call: () async throws -> Void) async {
        isWorking = true
        failure = nil
        do {
            try await call()
        } catch {
            failure = (error as? AuthError ?? .unreachable).text(after: step)
        }
        isWorking = false
    }
}

// MARK: Row

/// "Off", "On" with the last upload, or "Sign in again" once the server has
/// ended the session.
struct AccountRow: View {
    let account: AccountModel

    var body: some View {
        Button(action: account.openSheet) {
            HStack {
                Text("Account")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Text(account.rowText)
                    .font(.system(size: 15))
                    .foregroundStyle(AppColor.secondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppColor.secondary)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .background(AppColor.card, in: RoundedRectangle(cornerRadius: 18))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens sign-in, sync and sign-out")
    }
}

// MARK: Sheet

struct AccountSheet: View {
    @Bindable var account: AccountModel
    /// Uploads the store and checks what a download would change, for "Sync
    /// now".
    let sync: () async -> SyncDownload.Check?

    @Environment(\.dismiss) private var dismiss
    @State private var isConfirmingSignOut = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                switch account.screen {
                case .signedOut: signedOut
                case .codeSent(let email): codeSent(email)
                case .signedIn(let email): signedIn(email)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .background(AppColor.background.ignoresSafeArea())
        .foregroundStyle(AppColor.text)
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
        .task { await account.refresh() }
        .alert("Sign out?", isPresented: $isConfirmingSignOut) {
            Button("Cancel", role: .cancel) {}
            Button("Sign out", role: .destructive) { Task { await account.signOut() } }
        } message: {
            Text("Your habits stay on this phone.")
        }
    }

    /// Closing keeps a sent code's state, so the sheet reopens on it.
    private var header: some View {
        ZStack {
            Text("Account")
                .font(.system(size: 16, weight: .bold))
            HStack {
                Button("Close") { dismiss() }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppColor.secondary)
                Spacer()
            }
        }
        .frame(minHeight: 44)
        .padding(.top, 16)
    }

    // MARK: States

    @ViewBuilder
    private var signedOut: some View {
        line("Sign in with a code sent to your email.")
        field {
            TextField("Email", text: $account.email)
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
        failureLine
        mainButton("Send code", isEnabled: account.canSendCode) { await account.sendCode() }
    }

    @ViewBuilder
    private func codeSent(_ email: String) -> some View {
        line("Enter the code sent to \(email)")
        field {
            TextField("Code", text: $account.code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
        }
        failureLine
        mainButton("Sign in", isEnabled: account.canSignIn) { await account.signIn() }
        VStack(spacing: 0) {
            // Ticks so the button comes back when the wait is over.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                textButton("Send a new code", isEnabled: account.canSendNewCode(at: context.date)) {
                    Task { await account.sendNewCode() }
                }
            }
            textButton("Use a different email", isEnabled: !account.isWorking, action: account.useDifferentEmail)
        }
    }

    @ViewBuilder
    private func signedIn(_ email: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Signed in as")
                .font(.system(size: 13))
                .foregroundStyle(AppColor.secondary)
            Text(verbatim: email)
                .font(.system(size: 16, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: account.syncLine)
                .font(.system(size: 15))
            if let failure = account.sync.failure {
                line(failure)
            }
            if let check = account.downloadCheck {
                ForEach(check.lines, id: \.self) { line($0) }
            }
        }
        .accessibilityElement(children: .combine)
        mainButton(account.isSyncing ? "Syncing…" : "Sync now", isEnabled: !account.isWorking && !account.isSyncing) {
            await account.syncNow(sync)
        }
        Button { isConfirmingSignOut = true } label: {
            Text("Sign out")
                .font(.system(size: 16, weight: .bold))
                .frame(maxWidth: .infinity, minHeight: 52)
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(AppColor.border, lineWidth: 1))
                .contentShape(Rectangle())
                .opacity(account.isWorking ? 0.4 : 1)
        }
        .buttonStyle(.plain)
        .disabled(account.isWorking)
    }

    // MARK: Parts

    private func line(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 13))
            .foregroundStyle(AppColor.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func field(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .font(.system(size: 16, weight: .semibold))
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(AppColor.card, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(AppColor.border, lineWidth: 1))
    }

    @ViewBuilder
    private var failureLine: some View {
        if let failure = account.failure {
            line(failure)
        }
    }

    private func mainButton(_ title: String, isEnabled: Bool, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Text(title)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(AppColor.background)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(AppColor.accent, in: RoundedRectangle(cornerRadius: 16))
                .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }

    private func textButton(_ title: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
                .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }
}

// MARK: Previews

extension AccountModel {
    /// A model that never reaches a server, for previews.
    static func preview(config: SupabaseConfig = .preview) -> AccountModel {
        AccountModel(client: AuthClient(config: config, transport: PreviewTransport(), store: InMemorySessionStore()))
    }
}

extension SupabaseConfig {
    nonisolated static let preview = SupabaseConfig(url: "https://preview.invalid", publishableKey: "preview")
}

/// Accepts every email, and refuses every code.
nonisolated private struct PreviewTransport: AuthTransport {
    func send(_ request: URLRequest) async throws -> (body: Data, status: Int) {
        (Data("{}".utf8), request.url?.lastPathComponent == "otp" ? 200 : 400)
    }
}

#Preview {
    Text("Habits")
        .sheet(isPresented: .constant(true)) { AccountSheet(account: .preview()) { nil } }
}
