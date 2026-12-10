import GitHubAPI
import RevueCore
import SwiftUI

struct AddAccountView: View {
    private enum Phase: Equatable {
        case editing
        case checking
        case checked(TokenReport)
    }

    @Environment(AccountStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let isOnboarding: Bool

    @ViewState private var token = ""
    @ViewState private var apiAddress = GitHubClient.defaultBaseURL.absoluteString
    @ViewState private var phase = Phase.editing
    @ViewState private var errorMessage: String?

    private var baseURL: URL? {
        guard let url = URL(string: apiAddress.trimmingCharacters(in: .whitespaces)), url.scheme == "https", url.host() != nil else {
            return nil
        }
        return url
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(isOnboarding ? "Connect a GitHub account" : "Add account")
                .font(.title2)
            Text("Paste a personal access token, classic or fine-grained. It is stored in the Keychain.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let page = URL(string: "https://github.com/settings/tokens") {
                Link("Create a token on GitHub", destination: page)
                    .font(.callout)
            }

            SecureField("Token", text: $token, prompt: Text(verbatim: "ghp_... / github_pat_..."))
                .textFieldStyle(.roundedBorder)
                .onSubmit(check)
            DisclosureGroup("Advanced") {
                TextField("API address", text: $apiAddress)
                    .textFieldStyle(.roundedBorder)
                    .padding(.top, 4)
            }
            .onChange(of: token) { phase = .editing }
            .onChange(of: apiAddress) { phase = .editing }

            if case .checked(let report) = phase {
                TokenReportView(report: report)
            }
            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if phase == .checking { ProgressView().controlSize(.small) }
                Spacer()
                if !isOnboarding {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                if case .checked(let report) = phase {
                    Button("Add account") { add(report) }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Check token", action: check)
                        .keyboardShortcut(.defaultAction)
                        .disabled(phase == .checking)
                }
            }
        }
        .padding(24)
        .frame(width: 460)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func check() {
        guard phase != .checking else { return }
        guard !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Enter a token first."
            return
        }
        guard let baseURL else {
            errorMessage = "The API address must be an https URL."
            return
        }
        errorMessage = nil
        phase = .checking
        Task {
            do {
                phase = .checked(try await store.inspect(token: token, baseURL: baseURL))
            } catch {
                phase = .editing
                errorMessage = ErrorText.describe(error)
            }
        }
    }

    private func add(_ report: TokenReport) {
        guard let baseURL else { return }
        do {
            try store.add(token: token, baseURL: baseURL, report: report)
            if !isOnboarding { dismiss() }
        } catch {
            errorMessage = ErrorText.describe(error)
        }
    }
}

struct TokenReportView: View {
    let report: TokenReport

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                AvatarView(url: report.user.avatarUrl, size: 32)
                VStack(alignment: .leading) {
                    Text(report.user.name ?? report.user.login)
                    Text("@\(report.user.login)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(report.kind.title)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if let scopes = report.scopes, !scopes.isEmpty {
                Text("Scopes: \(scopes.joined(separator: ", "))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if let expiresAt = report.expiresAt {
                Text("Expires \(expiresAt.formatted(date: .abbreviated, time: .omitted))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(Color.caution)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .cardStyle()
    }

    private var warnings: [String] {
        var result: [String] = []
        if !report.missingScopes.isEmpty {
            result.append("Missing scopes: \(report.missingScopes.joined(separator: ", ")). Some features will not work.")
        }
        switch report.sso {
        case .authorized:
            break
        case .partial(let count):
            result.append("Not authorized for single sign-on in \(count) organization(s). Their repositories stay hidden until you authorize the token on GitHub.")
        case .required:
            result.append("Single sign-on authorization is required. Authorize the token for the organization on GitHub.")
        }
        if report.kind == .fineGrained {
            result.append("A fine-grained token only sees the repositories and permissions selected when it was created.")
        }
        return result
    }
}
