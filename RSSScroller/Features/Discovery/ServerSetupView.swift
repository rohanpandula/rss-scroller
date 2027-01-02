import RSSScrollerCore
import SwiftUI

struct ServerSetupView: View {
    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var provider: BackendProvider = .miniflux
    @State private var baseURLString: String = AppDefaults.rssServerURL
    @State private var authMethod: AuthMethod = .apiKey
    @State private var username: String = ""
    @State private var secret: String = ""
    @State private var aiURLString: String = AppDefaults.aiServerURL
    @State private var aiToken: String = ""
    @State private var isTesting = false
    @State private var errorMessage: String?
    @State private var isShowingQRScanner = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(palette.accent)
                                .frame(width: 54, height: 54)
                            Image(systemName: "chevron.up")
                                .font(.system(size: 22, weight: .black))
                                .foregroundStyle(.white)
                                .offset(y: -5)
                            Image(systemName: "chevron.up")
                                .font(.system(size: 16, weight: .black))
                                .foregroundStyle(.white.opacity(0.92))
                                .offset(y: 8)
                        }
                        Text("RSS Scroller")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(palette.titleUnread)
                        Text("Fast, dense, Classic high-density reading with quiet intelligence on top.")
                            .font(.system(size: 15))
                            .foregroundStyle(palette.snippet)
                    }
                    .padding(.top, 6)
                    .editorialStagger(index: 0)

                    // Zero-typing QR code quick setup
                    VStack(alignment: .leading, spacing: 10) {
                        Button {
                            isShowingQRScanner = true
                        } label: {
                            HStack(spacing: 8) {
                                #if os(iOS)
                                Image(systemName: "qrcode.viewfinder")
                                    .font(.system(size: 18, weight: .semibold))
                                Text("Scan Setup QR Code")
                                    .font(.system(size: 16, weight: .bold))
                                #else
                                Image(systemName: "qrcode")
                                    .font(.system(size: 18, weight: .semibold))
                                Text("Scan or Paste Setup QR")
                                    .font(.system(size: 16, weight: .bold))
                                #endif
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(palette.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(EditorialPrimaryCTAButtonStyle(cornerRadius: 12))
                        .disabled(store.isPairingInProgress || isTesting)

                        #if os(iOS)
                        Button {
                            pasteAndRedeem()
                        } label: {
                            Label("Paste Pairing Link", systemImage: "doc.on.clipboard")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(palette.accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(store.isPairingInProgress || isTesting)
                        #endif

                        if store.isPairingInProgress {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("Pairing with server…")
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(palette.snippet)
                            }
                        } else if let pairingError = store.pairingError {
                            Text(pairingError)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.red)
                        }
                    }
                    .editorialStagger(index: 1)

                    HStack(spacing: 10) {
                        Rectangle().fill(palette.metadata.opacity(0.25)).frame(height: 1)
                        Text("OR ENTER MANUALLY")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(0.8)
                            .foregroundStyle(palette.metadata)
                            .lineLimit(1)
                            .fixedSize()
                        Rectangle().fill(palette.metadata.opacity(0.25)).frame(height: 1)
                    }
                    .padding(.vertical, 2)

                    Picker("Account", selection: Binding(
                        get: { provider },
                        set: { newProvider in
                            provider = newProvider
                            baseURLString = newProvider.defaultBaseURL
                            authMethod = .apiKey
                            secret = ""
                        }
                    )) {
                        ForEach(BackendProvider.allCases) { p in
                            Text(p.label).tag(p)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)

                    VStack(alignment: .leading, spacing: 12) {
                        labeledField("SERVER URL", text: $baseURLString, placeholder: provider.defaultBaseURL)

                        if provider == .miniflux {
                            Picker("Auth Method", selection: $authMethod) {
                                ForEach(AuthMethod.allCases) { method in
                                    Text(method.label).tag(method)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)

                            if authMethod == .basic {
                                labeledField("USERNAME", text: $username, placeholder: "Username")
                            }
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            Text(secretLabel)
                                .font(.system(size: 11, weight: .bold))
                                .tracking(0.6)
                                .foregroundStyle(palette.metadata)
                            SecureField(secretPlaceholder, text: $secret)
                                .noAutocapitalization()
                                .autocorrectionDisabled()
                                .padding(12)
                                .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        Divider().padding(.vertical, 4)

                        Text("INTELLIGENCE SERVER (OPTIONAL)")
                            .font(.system(size: 11, weight: .bold))
                            .tracking(0.6)
                            .foregroundStyle(palette.accent)
                        labeledField("AI URL", text: $aiURLString, placeholder: AppDefaults.aiServerURL)
                        SecureField("AI Bearer Token (dedupe, triage, ask, discovery, YouTube & alerts)", text: $aiToken)
                            .noAutocapitalization()
                            .autocorrectionDisabled()
                            .padding(12)
                            .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                        if let errorMessage {
                            Text(errorMessage)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.red)
                        }

                        Button {
                            connect()
                        } label: {
                            HStack {
                                if isTesting {
                                    ProgressView().tint(.white)
                                } else {
                                    Text("Connect \(provider.label)")
                                        .font(.system(size: 16, weight: .bold))
                                }
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(palette.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(EditorialPrimaryCTAButtonStyle(cornerRadius: 12))
                        .disabled(isTesting || secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Button {
                            store.enterDemoMode()
                            dismiss()
                        } label: {
                            Text("Explore Offline Demo Mode")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(palette.accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(palette.accent.opacity(0.45), lineWidth: 1)
                                }
                        }
                        .buttonStyle(.plain)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Self-hosting locally with Docker:")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.metadata)
                            Text("cd server && docker compose up -d --build")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(palette.snippet)
                                .textSelection(.enabled)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
                .padding(20)
            }
            .background(palette.background)
            .inlineNavigationBarTitle()
            .toolbar {
                if store.accountConfig != nil || store.isDemoMode {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { dismiss() }
                    }
                }
            }
            .onAppear {
                if let existing = store.accountConfig {
                    provider = existing.provider
                    baseURLString = existing.baseURLString
                    authMethod = existing.authMethod
                    username = existing.username
                    aiURLString = existing.aiServerURLString
                }
                if let savedAI = KeychainService.loadAIToken() {
                    aiToken = savedAI
                }
            }
            .onChange(of: store.accountConfig != nil) { _, hasAccount in
                if hasAccount && !store.isShowingServerSetup {
                    dismiss()
                }
            }
            .sheet(isPresented: $isShowingQRScanner) {
                QRScannerSheet { scanned in
                    redeemScannedCode(scanned)
                }
                .environment(\.classicPalette, palette)
                .preferredColorScheme(palette.isDark ? .dark : .light)
            }
        }
    }

    private func pasteAndRedeem() {
        guard let pasted = PairingClipboard.pasteString()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !pasted.isEmpty else {
            store.pairingError = "Clipboard doesn’t contain a pairing link or code."
            return
        }
        redeemScannedCode(pasted)
    }

    private func redeemScannedCode(_ raw: String) {
        errorMessage = nil
        store.pairingError = nil
        Task {
            do {
                try await store.redeemPairingLink(raw, fallbackServerURL: baseURLString)
                Haptics.markAllSuccess()
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func labeledField(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 11, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(palette.metadata)
            TextField(placeholder, text: text)
                .urlTextInputBehavior()
                .autocorrectionDisabled()
                .padding(12)
                .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private var secretLabel: String {
        switch provider {
        case .miniflux: authMethod == .apiKey ? "API KEY" : "PASSWORD"
        case .feedly: "FEEDLY ACCESS TOKEN"
        case .inoreader: "INOREADER BEARER TOKEN"
        }
    }

    private var secretPlaceholder: String {
        switch provider {
        case .miniflux: authMethod == .apiKey ? "Paste Miniflux X-Auth-Token" : "Password"
        case .feedly: "Paste Feedly developer / OAuth token"
        case .inoreader: "Paste Inoreader OAuth bearer token"
        }
    }

    private func connect() {
        isTesting = true
        errorMessage = nil
        let cfg = ServerAccountConfig(
            provider: provider,
            baseURLString: baseURLString.trimmingCharacters(in: .whitespacesAndNewlines),
            authMethod: authMethod,
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            aiServerURLString: aiURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        let trimmedSecret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAI = aiToken.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            defer { isTesting = false }
            do {
                _ = try await store.connect(config: cfg, secret: trimmedSecret, aiToken: trimmedAI)
                Haptics.markAllSuccess()
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
