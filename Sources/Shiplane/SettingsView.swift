import SwiftUI

struct SettingsView: View {
    @ObservedObject var monitor: Monitor
    @State private var token = ""
    @State private var bitbucketUsername = ""
    @State private var bitbucketSecret = ""

    var body: some View {
        Form {
            accountsSection
            bitbucketSection
            foldersSection
            releaseSection
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .frame(minHeight: 420)
        // A menu bar app isn't frontmost when the window opens, so the window would land behind others.
        .onAppear { NSApp.activate() }
    }

    // MARK: - Accounts

    private var accountsSection: some View {
        Section {
            ForEach(monitor.config.accounts) { account in
                HStack {
                    Image(systemName: account.kind == .githubCLI ? "terminal" : "key")
                    VStack(alignment: .leading) {
                        Text(account.login ?? account.username ?? account.kind.hostName)
                        Text(description(of: account))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Kaldır", role: .destructive) { remove(account) }
                }
            }
            if Shell.hasGitHubCLI, !monitor.config.accounts.contains(where: { $0.kind == .githubCLI }) {
                Button("Bu Mac'teki GitHub CLI ile bağlan") {
                    monitor.updateConfig { $0.accounts.append(Account(kind: .githubCLI)) }
                }
            }
            HStack {
                SecureField("GitHub erişim anahtarı", text: $token)
                Button("Ekle") { addToken() }.disabled(token.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } header: {
            Text("Hesaplar")
        } footer: {
            Text("GitHub CLI olmayan bir Mac'te repo okuma izni olan bir erişim anahtarı ekleyin.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func description(of account: Account) -> String {
        switch account.kind {
        case .githubCLI: "Bu Mac'teki GitHub CLI"
        case .githubToken: "Erişim anahtarı (Anahtar Zinciri)"
        case .bitbucket: "Bitbucket · API token (Anahtar Zinciri)"
        }
    }

    private func addToken() {
        let account = Account(kind: .githubToken)
        Keychain.setToken(token.trimmingCharacters(in: .whitespaces), for: account.id)
        token = ""
        monitor.updateConfig { $0.accounts.append(account) }
    }

    private func remove(_ account: Account) {
        if account.kind != .githubCLI { Keychain.setToken(nil, for: account.id) }
        monitor.updateConfig { $0.accounts.removeAll { $0.id == account.id } }
    }

    // MARK: - Bitbucket

    private var bitbucketSection: some View {
        Section {
            TextField("Atlassian e-postası ya da kullanıcı adı", text: $bitbucketUsername)
                .textContentType(.username)
            HStack {
                SecureField("API token ya da uygulama parolası", text: $bitbucketSecret)
                Button("Ekle") { addBitbucket() }
                    .disabled(trimmed(bitbucketUsername).isEmpty || trimmed(bitbucketSecret).isEmpty)
            }
        } header: {
            Text("Bitbucket")
        } footer: {
            Text("Atlassian hesabınızda read:user, read:workspace, read:repository ve read:pullrequest izinli bir API token oluşturun; yanına Atlassian e-postanızı yazın. Uygulama parolasıyla Bitbucket kullanıcı adı kullanılır.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func addBitbucket() {
        let account = Account(kind: .bitbucket, username: trimmed(bitbucketUsername))
        Keychain.setToken(trimmed(bitbucketSecret), for: account.id)
        bitbucketUsername = ""
        bitbucketSecret = ""
        monitor.updateConfig { $0.accounts.append(account) }
    }

    private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    // MARK: - Folders

    private var foldersSection: some View {
        Section {
            ForEach(monitor.config.scanFolders, id: \.self) { folder in
                HStack {
                    Image(systemName: "folder")
                    Text(folder)
                    Spacer()
                    Button("Kaldır", role: .destructive) { monitor.updateConfig { $0.scanFolders.removeAll { $0 == folder } } }
                }
            }
            Button("Klasör ekle…") {
                guard let url = choose(directories: true) else { return }
                let path = url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
                monitor.updateConfig { if !$0.scanFolders.contains(path) { $0.scanFolders.append(path) } }
            }
        } header: {
            Text("Yerel klasörler")
        } footer: {
            Text("Bu klasörlerdeki klonlar commit edilmemiş işi ve çalışan oturumları göstermek için okunur.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: - Release targets

    private var releaseSection: some View {
        Section {
            ForEach(monitor.config.releaseTargets) { target in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: "shippingbox")
                        Text(target.name).fontWeight(.medium)
                        Spacer()
                        Button("Kaldır", role: .destructive) { monitor.updateConfig { $0.releaseTargets.removeAll { $0.id == target.id } } }
                    }
                    Text(target.appPath).font(.caption).foregroundStyle(.secondary)
                    HStack {
                        ForEach(target.repos, id: \.self) { repo in
                            Button { toggle(repo, in: target) } label: {
                                Label(repo, systemImage: "xmark").font(.caption)
                            }
                            .buttonStyle(.bordered)
                        }
                        Menu("Repo ekle") {
                            ForEach(monitor.repos.filter { !target.includes($0.summary.ref) }) { state in
                                Button(state.summary.ref.id) { toggle(state.summary.ref.id, in: target) }
                            }
                        }
                        .fixedSize()
                    }
                }
            }
            Button("Uygulama seç…") {
                guard let url = choose(directories: false) else { return }
                let path = url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
                let target = ReleaseTarget(name: url.deletingPathExtension().lastPathComponent, appPath: path, repos: [])
                monitor.updateConfig { $0.releaseTargets.append(target) }
            }
        } header: {
            Text("Paket takibi")
        } footer: {
            Text("Kurulu bir uygulamayı repolarıyla eşleyin; merge edilen kod pakete girmediyse uyarı çıkar.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func toggle(_ repo: String, in target: ReleaseTarget) {
        monitor.updateConfig { config in
            guard let index = config.releaseTargets.firstIndex(where: { $0.id == target.id }) else { return }
            if let existing = config.releaseTargets[index].repos.firstIndex(of: repo) {
                config.releaseTargets[index].repos.remove(at: existing)
            } else {
                config.releaseTargets[index].repos.append(repo)
            }
        }
    }

    private func choose(directories: Bool) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = directories
        panel.canChooseFiles = !directories
        panel.allowedContentTypes = directories ? [] : [.application]
        panel.directoryURL = URL(fileURLWithPath: directories ? NSHomeDirectory() : "/Applications")
        return panel.runModal() == .OK ? panel.url : nil
    }
}
