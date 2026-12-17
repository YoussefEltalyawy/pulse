import SwiftUI

/// Pulse Account & two-way cloud sync sheet (Cloudflare Workers + D1).
struct PulseAccountView: View {
    @Environment(PulseAccountStore.self) private var sync
    @Environment(PlayerModel.self) private var player
    @Environment(\.dismiss) private var dismiss

    @State private var mode = 0 // 0 Sign in, 1 Create account
    @State private var serverURL = ""
    @State private var displayName = ""
    @State private var email = ""
    @State private var password = ""
    @State private var busy = false
    @State private var errorText: String?
    @State private var serverReachable: Bool?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if sync.isSignedIn, let user = sync.user {
                        signedInView(user: user)
                    } else {
                        signedOutView
                    }
                }
                .padding(20)
            }
            .pulseBackground()
            .navigationTitle("Pulse Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                serverURL = sync.serverURL
                if displayName.isEmpty {
                    displayName = UserDefaults.standard.string(forKey: "userName") ?? ""
                }
            }
        }
    }

    // MARK: - Signed In

    private func signedInView(user: PulseSyncUser) -> some View {
        VStack(spacing: 16) {
            // Profile card
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(Theme.accent.opacity(0.2))
                    Text(initials(for: user))
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Theme.accent)
                }
                .frame(width: 52, height: 52)

                VStack(alignment: .leading, spacing: 3) {
                    Text(user.displayName.isEmpty ? "Pulse Listener" : user.displayName)
                        .font(.headline)
                    Text(user.email)
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                    Text(sync.serverURL)
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(16)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

            // Sync status card
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Cloud Sync", systemImage: "arrow.triangle.2.circlepath")
                        .font(.headline)
                    Spacer()
                    statusBadge
                }

                Divider().opacity(0.25)

                HStack {
                    Text("Last synced")
                        .foregroundStyle(Theme.muted)
                    Spacer()
                    if let at = sync.lastSyncedAt {
                        Text(at, style: .relative) + Text(" ago")
                    } else {
                        Text("Not yet").foregroundStyle(Theme.muted)
                    }
                }
                .font(.subheadline)

                HStack {
                    Text("Sync revision")
                        .foregroundStyle(Theme.muted)
                    Spacer()
                    Text("#\(sync.revision)")
                        .font(.subheadline.monospacedDigit())
                }
                .font(.subheadline)

                if case .error(let msg) = sync.status {
                    Text(msg)
                        .font(.footnote)
                        .foregroundStyle(Color.red)
                }

                Button {
                    tap()
                    Task { await sync.syncNow() }
                } label: {
                    HStack(spacing: 8) {
                        if sync.status == .syncing {
                            ProgressView().tint(.black)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text(sync.status == .syncing ? "Syncing…" : "Sync now")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Theme.accent, in: Capsule())
                    .foregroundStyle(Color.black)
                }
                .disabled(sync.status == .syncing)
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            .padding(16)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

            // Synced library summary
            VStack(alignment: .leading, spacing: 10) {
                Text("Synced across iPhone & Windows")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                HStack(spacing: 12) {
                    statPill(value: "\(player.lib.likes.count)", label: "Likes")
                    statPill(value: "\(player.lib.playlists.count)", label: "Playlists")
                    statPill(value: "\(player.lib.saved.count)", label: "Saved")
                    statPill(value: "\(player.lib.plays.count)", label: "Plays")
                }
            }
            .padding(16)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

            Button(role: .destructive) {
                tap()
                Task {
                    await sync.logout()
                    player.notify("Signed out of Pulse Account")
                }
            } label: {
                Text("Sign out")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Color.red.opacity(0.14), in: Capsule())
                    .foregroundStyle(Color.red)
            }
            .buttonStyle(.plain)
        }
    }

    private func statPill(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline.monospacedDigit())
            Text(label).font(.caption).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Theme.placeholder, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch sync.status {
        case .syncing:
            Text("Syncing")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Theme.accent.opacity(0.2), in: Capsule())
                .foregroundStyle(Theme.accent)
        case .synced:
            Text("Up to date")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Color.green.opacity(0.2), in: Capsule())
                .foregroundStyle(Color.green)
        case .error:
            Text("Error")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Color.red.opacity(0.2), in: Capsule())
                .foregroundStyle(Color.red)
        case .idle:
            Text("Ready")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Theme.placeholder, in: Capsule())
                .foregroundStyle(Theme.muted)
        }
    }

    // MARK: - Signed Out

    private var signedOutView: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Sync Pulse across devices")
                    .font(.title3.weight(.bold))
                Text("Sign in with your Pulse account to keep likes, playlists, history, stats, and appearance in sync between iPhone and Windows.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            }

            Picker("Mode", selection: $mode) {
                Text("Sign in").tag(0)
                Text("Create account").tag(1)
            }
            .pickerStyle(.segmented)

            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Sync Server URL")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.muted)
                        Spacer()
                        if let ok = serverReachable {
                            Label(ok ? "Online" : "Unreachable", systemImage: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(ok ? Color.green : Color.red)
                        }
                    }
                    HStack(spacing: 8) {
                        TextField(text: $serverURL, prompt: Text(verbatim: "https://pulse-sync.yourname.workers.dev")) { EmptyView() }
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(12)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Button("Test") {
                            Task { serverReachable = await sync.testHealth(urlString: serverURL) }
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 12)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .buttonStyle(.plain)
                    }
                }

                if mode == 1 {
                    TextField("Display name", text: $displayName)
                        .textContentType(.name)
                        .padding(12)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                TextField("Email", text: $email)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                SecureField("Password (8+ characters)", text: $password)
                    .textContentType(mode == 1 ? .newPassword : .password)
                    .padding(12)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if let err = errorText {
                Text(err)
                    .font(.footnote)
                    .foregroundStyle(Color.red)
            }

            Button {
                tap()
                Task { await submit() }
            } label: {
                HStack(spacing: 8) {
                    if busy { ProgressView().tint(.black) }
                    Text(mode == 0 ? "Sign in" : "Create account")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Theme.accent, in: Capsule())
                .foregroundStyle(Color.black)
            }
            .disabled(busy || serverURL.trimmingCharacters(in: .whitespaces).isEmpty || email.isEmpty || password.count < 8)
            .opacity(busy || serverURL.trimmingCharacters(in: .whitespaces).isEmpty || email.isEmpty || password.count < 8 ? 0.5 : 1)
            .buttonStyle(.plain)
        }
    }

    private func submit() async {
        busy = true
        errorText = nil
        do {
            if mode == 0 {
                try await sync.login(serverURL: serverURL, email: email, password: password)
                player.notify("Signed in & synced")
            } else {
                try await sync.register(serverURL: serverURL, email: email, password: password, displayName: displayName)
                player.notify("Account created & synced")
            }
            sync.startPolling()
            password = ""
        } catch {
            errorText = error.localizedDescription
        }
        busy = false
    }

    private func initials(for user: PulseSyncUser) -> String {
        let base = user.displayName.isEmpty ? user.email : user.displayName
        let parts = base.split(separator: " ").prefix(2)
        let chars = parts.compactMap { $0.first }.map(String.init).joined()
        return chars.isEmpty ? "P" : chars.uppercased()
    }
}
