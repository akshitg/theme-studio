import StoreKit
import SwiftUI

struct SettingsView: View {
    @AppStorage("com.themestudio.backend_url") private var backendURLString = "http://127.0.0.1:8000"

    @StateObject private var storeManager = StoreManager()
    @State private var byokEnabled = KeychainStore.shared.isBYOKEnabled
    @State private var apiKeyInput = KeychainStore.shared.loadGeminiAPIKey() ?? ""
    @State private var quota: AccountQuota?
    @State private var verifyStatus: String?
    @State private var isVerifying = false

    private var apiClient: ThemeAPIClient {
        ThemeAPIClient(baseURL: URL(string: backendURLString) ?? URL(string: "http://127.0.0.1:8000")!)
    }

    var body: some View {
        Form {
            // Section 1: Live Hybrid Quota Status
            Section("Active AI Quota") {
                HStack {
                    Label(
                        byokEnabled ? "Your Gemini API Key (BYOK)" : "Managed Studio Credits",
                        systemImage: byokEnabled ? "key.fill" : "sparkles"
                    )
                    .font(.subheadline.weight(.semibold))
                    Spacer()
                    if byokEnabled {
                        Text("Your Quota")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                    } else if let quota {
                        Text("\(quota.creditsRemaining) credits")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(quota.creditsRemaining > 0 ? .orange : .red)
                    } else {
                        ProgressView()
                    }
                }

                Text("Personal Upload-Only themes always build 100% on-device for free with zero credits used.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // Section 2: Bring Your Own Gemini API Key (BYOK)
            Section {
                Toggle("Use My Own Gemini API Key", isOn: $byokEnabled)
                    .onChange(of: byokEnabled) { _, enabled in
                        KeychainStore.shared.isBYOKEnabled = enabled
                        Task { await refreshQuota() }
                    }

                SecureField("Paste Gemini API key (AIza…)", text: $apiKeyInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                HStack {
                    Button("Save & Verify Key") {
                        Task { await saveAndVerifyKey() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isVerifying)

                    if KeychainStore.shared.loadGeminiAPIKey() != nil {
                        Button("Remove", role: .destructive) {
                            KeychainStore.shared.deleteGeminiAPIKey()
                            apiKeyInput = ""
                            byokEnabled = false
                            verifyStatus = "Key removed from Keychain."
                            Task { await refreshQuota() }
                        }
                    }
                }

                if let verifyStatus {
                    Text(verifyStatus)
                        .font(.caption)
                        .foregroundStyle(verifyStatus.contains("Connected") ? .green : .secondary)
                }

                Link(destination: URL(string: "https://aistudio.google.com/apikey")!) {
                    Label("Get a Gemini API Key in Google AI Studio", systemImage: "arrow.up.right.square")
                        .font(.caption)
                }
            } header: {
                Text("Bring Your Own Key (BYOK)")
            } footer: {
                Text("Stored securely in your device's iOS Keychain and forwarded ephemerally per request—never saved on Theme Studio servers. Note: paid models like Lyria 4 require billing enabled on your Google AI Studio project.")
            }

            // Section 3: Managed Credit Packs (StoreKit 2)
            Section {
                if storeManager.products.isEmpty {
                    Text("Configure StoreKit products in Xcode (`com.themestudio.credits.10`, `com.themestudio.credits.30`, `com.themestudio.pro.monthly`) to enable in-app top-ups.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(storeManager.products) { product in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(product.displayName)
                                    .font(.subheadline.weight(.semibold))
                                Text(product.description)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(product.displayPrice) {
                                Task {
                                    if await storeManager.purchase(product, apiClient: apiClient) != nil {
                                        await refreshQuota()
                                    }
                                }
                            }
                            .buttonStyle(.bordered)
                            .disabled(storeManager.isPurchasing)
                        }
                    }
                }
            } header: {
                Text("Managed AI Credits (StoreKit 2)")
            }

            // Section 4: Backend Server Configuration
            Section("Backend Server") {
                TextField("Backend URL", text: $backendURLString)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
            }
        }
        .navigationTitle("Account & Quota")
        .task {
            await refreshQuota()
            await storeManager.loadProducts()
        }
    }

    private func refreshQuota() async {
        quota = try? await apiClient.fetchQuota()
    }

    private func saveAndVerifyKey() async {
        isVerifying = true
        defer { isVerifying = false }
        do {
            try KeychainStore.shared.saveGeminiAPIKey(apiKeyInput)
            byokEnabled = true
            let result = try await apiClient.verifyAPIKey(apiKeyInput)
            verifyStatus = result.message
            await refreshQuota()
        } catch {
            verifyStatus = error.localizedDescription
        }
    }
}
