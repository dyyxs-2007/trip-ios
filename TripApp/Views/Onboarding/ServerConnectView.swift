import SwiftUI

struct ServerConnectView: View {
    @Environment(AppState.self) private var appState

    @State private var serverURL = ""
    @State private var authMethod: AuthMode = .jwt
    @State private var username = ""
    @State private var password = ""
    @State private var apiToken = ""

    @State private var serverVersion: String?
    @State private var oidcEnabled = false
    @State private var pendingTOTP: PendingTOTP?
    @State private var totpCode = ""

    @State private var isCheckingServer = false
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    headerSection
                    serverCard
                    credentialsCard
                    signInButton
                    ethosFooter
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 24)
            }
            .background(Color(.systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $pendingTOTP) { pending in
                totpSheet(pending)
            }
        }
    }

    private var headerSection: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(width: 72, height: 72)
                Image(systemName: "map.fill")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            Text("TRIP")
                .font(.system(size: 30, weight: .bold, design: .rounded))
            Text("Connect to your self-hosted TRIP instance")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 8)
    }

    private var serverCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Server Address", systemImage: "server.rack")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if let serverVersion {
                    Label("v\(serverVersion)", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.green)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.12), in: Capsule())
                }
            }

            HStack(spacing: 8) {
                TextField("https://trip.yourdomain.com", text: $serverURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(12)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                Button {
                    Task { await checkServer() }
                } label: {
                    if isCheckingServer {
                        ProgressView().frame(width: 44, height: 44)
                    } else {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 44, height: 44)
                    }
                }
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .foregroundStyle(Color.accentColor)
                .accessibilityLabel("Check server connection")
            }

            if oidcEnabled {
                Label("OIDC is configured on this server. Use a TRIP API Key from Web Settings → API Key to sign in.", systemImage: "key.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(16)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var credentialsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Sign-in Method", selection: $authMethod) {
                Text("Password").tag(AuthMode.jwt)
                Text("API Key (OIDC)").tag(AuthMode.apiToken)
            }
            .pickerStyle(.segmented)

            if authMethod == .jwt {
                VStack(spacing: 10) {
                    TextField("Username", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.username)
                        .padding(12)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .padding(12)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    SecureField("Paste TRIP X-Api-Token", text: $apiToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(12)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    Text("Generate in your TRIP web UI under Settings → API Key. Works seamlessly with OIDC & TOTP accounts.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
        .padding(16)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var signInButton: some View {
        Button {
            Task { await signIn() }
        } label: {
            HStack {
                if isSubmitting {
                    ProgressView().tint(.white)
                } else {
                    Text("Connect & Sign In")
                        .font(.headline)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 52)
        }
        .buttonStyle(.borderedProminent)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .disabled(isSubmitting || !canSubmit)
    }

    private var ethosFooter: some View {
        VStack(spacing: 4) {
            Text("Self-hosted · Open Source (MIT) · Zero Telemetry")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Text("Credentials are stored locally in iOS Keychain and sent only to your server.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 4)
    }

    private var canSubmit: Bool {
        guard TripURLResolver.normalizeServerURL(serverURL) != nil else { return false }
        switch authMethod {
        case .jwt: return !username.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty
        case .apiToken: return !apiToken.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    private func checkServer() async {
        isCheckingServer = true
        errorMessage = nil
        defer { isCheckingServer = false }
        do {
            let info = try await appState.api.fetchServerInfo(serverURL: serverURL)
            serverVersion = info.version
            let params = try? await appState.api.fetchAuthParams(serverURL: serverURL)
            oidcEnabled = (params?.oidc != nil)
            if oidcEnabled {
                authMethod = .apiToken
            }
        } catch {
            serverVersion = nil
            errorMessage = error.localizedDescription
        }
    }

    private func signIn() async {
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }

        do {
            let version = (try? await appState.api.fetchServerInfo(serverURL: serverURL).version) ?? serverVersion
            switch authMethod {
            case .jwt:
                let outcome = try await appState.api.login(serverURL: serverURL, username: username.trimmingCharacters(in: .whitespaces), password: password)
                switch outcome {
                case .authenticated(let tokens):
                    let session = ServerSession(
                        serverURL: serverURL,
                        authMode: .jwt,
                        username: username.trimmingCharacters(in: .whitespaces),
                        accessToken: tokens.accessToken,
                        refreshToken: tokens.refreshToken,
                        serverVersion: version
                    )
                    await appState.completeLogin(session: session)
                case .requiresTOTP(let pending):
                    pendingTOTP = pending
                }
            case .apiToken:
                let cleaned = apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
                let settings = try await appState.api.verifyAPIToken(serverURL: serverURL, apiToken: cleaned)
                let session = ServerSession(
                    serverURL: serverURL,
                    authMode: .apiToken,
                    username: settings.username,
                    apiToken: cleaned,
                    serverVersion: version
                )
                await appState.completeLogin(session: session)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func totpSheet(_ pending: PendingTOTP) -> some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(Color.accentColor)
                Text("Two-Factor Authentication")
                    .font(.title3.bold())
                Text("Enter the 6-digit code from your authenticator app for @\(pending.username).")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                TextField("000000", text: $totpCode)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.center)
                    .font(.title2.monospacedDigit().bold())
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                Button("Verify") {
                    Task {
                        do {
                            let tokens = try await appState.api.verifyTOTP(
                                serverURL: serverURL,
                                username: pending.username,
                                pendingCode: pending.pendingCode,
                                code: totpCode.trimmingCharacters(in: .whitespaces)
                            )
                            let session = ServerSession(
                                serverURL: serverURL,
                                authMode: .jwt,
                                username: pending.username,
                                accessToken: tokens.accessToken,
                                refreshToken: tokens.refreshToken,
                                serverVersion: serverVersion
                            )
                            pendingTOTP = nil
                            await appState.completeLogin(session: session)
                        } catch {
                            errorMessage = error.localizedDescription
                            pendingTOTP = nil
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(totpCode.count < 6)
                Spacer()
            }
            .padding(24)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { pendingTOTP = nil }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

extension PendingTOTP: Identifiable {
    public var id: String { pendingCode }
}
