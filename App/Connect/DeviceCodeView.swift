import SwiftUI
import UIKit

/// Sheet for device-code sign-in (GitHub Copilot).
///
/// Shows the one-time code first, so the user sees what they'll be asked for,
/// then copies it and opens the provider's code-entry page in Safari. The sheet
/// closes on its own once the provider issues a token.
struct DeviceCodeView: View {
    let provider: ProviderID

    @EnvironmentObject private var store: UsageStore
    @Environment(\.dismiss) private var dismiss
    @State private var pending: CopilotProvider.PendingLogin?
    @State private var waiting = false
    @State private var copied = false
    @State private var error: String?
    @State private var connector = ProviderConnector()

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                Image(systemName: provider.iconName)
                    .font(.system(size: 40))
                    .foregroundStyle(provider.tint)
                    .padding(.top, 24)

                Text("Enter this code on GitHub's sign-in page, then approve "
                   + "\u{201C}GitHub Copilot Plugin\u{201D}.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)

                Group {
                    if let pending {
                        Text(pending.userCode)
                            .font(.system(size: 38, weight: .semibold, design: .monospaced))
                            .textSelection(.enabled)
                            .accessibilityLabel("Code \(pending.userCode.map(String.init).joined(separator: " "))")
                    } else if error == nil {
                        ProgressView()
                    }
                }
                .frame(minHeight: 50)

                if let pending {
                    Button {
                        open(pending)
                    } label: {
                        Label(copied ? "Code copied — open GitHub again" : "Copy code and open GitHub",
                              systemImage: "arrow.up.right.square")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(waiting)
                    .padding(.horizontal)
                }

                if waiting {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Waiting for you to approve on GitHub…")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                if let error {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                    Button("Get a new code") { Task { await requestCode() } }
                }

                Spacer()

                Text("The token is kept in this device's Keychain and used only to "
                   + "read your Copilot quota from api.github.com.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .padding(.bottom)
            }
            .navigationTitle("Connect \(provider.displayName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .task { await requestCode() }
    }

    private var copilot: CopilotProvider? {
        ProviderRegistry.provider(provider) as? CopilotProvider
    }

    private func requestCode() async {
        error = nil
        pending = nil
        copied = false
        guard let copilot else { error = "This provider can't be connected this way."; return }
        do {
            pending = try await copilot.beginLogin()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func open(_ pending: CopilotProvider.PendingLogin) {
        UIPasteboard.general.string = pending.userCode
        copied = true
        waiting = true
        error = nil
        Task {
            do {
                try await connector.connectDeviceCode(
                    provider: ProviderRegistry.provider(provider), pending: pending)
                await store.didConnect(provider)
                dismiss()
            } catch {
                // Closing Safari before approving isn't an error worth showing;
                // the code stays valid, so the button can reopen the page.
                if !ProviderConnector.isUserCancellation(error) {
                    self.error = (error as? LocalizedError)?.errorDescription
                        ?? error.localizedDescription
                }
            }
            waiting = false
        }
    }
}
