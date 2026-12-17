import SwiftUI
import UniformTypeIdentifiers

/// NAS / WebDAV 备份分区。设置存 UserDefaults，密码存 Keychain，不落明文。
/// 复用 `NASBackupService` + `WebDAVClient` + 基座的 `LibraryBackup`。
struct NASBackupSection: View {
    @AppStorage("nasBackup.serverURL") private var serverURL: String = ""
    @AppStorage("nasBackup.username") private var username: String = ""
    @AppStorage("nasBackup.autoBackup") private var autoBackup = false
    @AppStorage("nasBackup.keepCount") private var keepCount = 5
    @AppStorage("nasBackup.allowSelfSigned") private var allowSelfSigned = false

    @State private var password: String = ""
    @State private var remoteFiles: [WebDAVClient.RemoteFile] = []
    @State private var busy = false
    @State private var message: String?
    @State private var confirmingRestore: WebDAVClient.RemoteFile?
    @State private var didLoadPassword = false

    private let store: LibraryStore

    init(store: LibraryStore) {
        self.store = store
    }

    var body: some View {
        SettingsSection("NAS Backup", note: "Back up the whole library to your own NAS over HTTPS WebDAV (Synology, QNAP, etc.). Restoring never replaces a notebook: it adds back what is missing and keeps a differing copy beside yours.") {
            HStack {
                Text("Server URL").font(.subheadline)
                Spacer(minLength: 0)
                TextField("https://nas.example.com/backups/", text: $serverURL)
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .multilineTextAlignment(.trailing)
                    .font(.subheadline)
                    .foregroundStyle(Color.textSecondary)
            }
            .settingsRow()

            HStack {
                Text("Username").font(.subheadline)
                Spacer(minLength: 0)
                TextField("Username", text: $username)
                    .textContentType(.username)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .multilineTextAlignment(.trailing)
                    .font(.subheadline)
                    .foregroundStyle(Color.textSecondary)
            }
            .settingsRow()

            HStack {
                Text("Password").font(.subheadline)
                Spacer(minLength: 0)
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .multilineTextAlignment(.trailing)
                    .font(.subheadline)
                    .foregroundStyle(Color.textSecondary)
            }
            .settingsRow()

            Toggle("Auto-backup on exit", isOn: $autoBackup).settingsRow()

            Toggle("Trust self-signed HTTPS certificate", isOn: $allowSelfSigned).settingsRow()

            SettingsActionRow(title: "Back Up to NAS", systemImage: "externaldrive.badge.icloud", isBusy: busy) {
                run { try await makeService().backupNow() }
            }
            SettingsActionRow(title: "List Backups on NAS", systemImage: "list.bullet", isBusy: busy) {
                run { remoteFiles = try await makeService().remoteBackups() }
            }
            ForEach(remoteFiles, id: \.name) { file in
                Button {
                    confirmingRestore = file
                } label: {
                    HStack(spacing: Space.x3) {
                        Label("Restore \(file.name)", systemImage: "arrow.counterclockwise")
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(.settingsRow)
            }
        }
        .disabled(busy)
        .onAppear { loadPassword() }
        .alert("Restore from NAS", isPresented: Binding(get: { confirmingRestore != nil }, set: { if !$0 { confirmingRestore = nil } })) {
            Button("Cancel", role: .cancel) { confirmingRestore = nil }
            Button("Restore", role: .destructive) {
                if let file = confirmingRestore { restoreAndReport(file) }
                confirmingRestore = nil
            }
        } message: {
            Text("Restore adds the notebooks from this backup into your library without replacing existing ones. Continue?")
        }
        .notice("NAS Backup", message: $message)
    }

    private func makeService() throws -> NASBackupService {
        savePassword()
        let settings = NASBackupSettings(
            enabled: true,
            serverURL: serverURL,
            username: username,
            autoBackup: autoBackup,
            keepCount: keepCount,
            allowSelfSigned: allowSelfSigned
        )
        let client = try settings.client(password: password)
        return NASBackupService(client: client, root: store.root)
    }

    private func run(_ work: @escaping () async throws -> Void) {
        busy = true
        Task {
            defer { busy = false }
            do { try await work() }
            catch { message = error.localizedDescription }
        }
    }

    /// 恢复完成后把结果摘要显示出来，让"恢复了几本、哪些从最近删除取回"可见。
    private func restoreAndReport(_ file: WebDAVClient.RemoteFile) {
        busy = true
        Task {
            defer { busy = false }
            do {
                let summary = try await makeService().restore(file: file)
                message = summary.message.isEmpty ? String(localized: "Restore finished.") : summary.message
            } catch {
                message = error.localizedDescription
            }
        }
    }

    /// 密码存 Keychain（accoun=服务名）。读取仅在首次出现时进行。
    private func loadPassword() {
        guard !didLoadPassword else { return }
        didLoadPassword = true
        password = (try? Keychain.string(service: "OwlLuna.NASBackup", account: username)) ?? ""
    }


    private func savePassword() {
        try? Keychain.set(password, service: "OwlLuna.NASBackup", account: username)
    }
}

/// 轻量 Keychain 封装（仅字符串，零依赖）。
private enum Keychain {
    static func string(service: String, account: String) throws -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else { return "" }
        return value
    }

    static func set(_ value: String, service: String, account: String) throws {
        let data = Data(value.utf8)
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let update: [String: Any] = [kSecValueData as String: data]
        if SecItemUpdate(base as CFDictionary, update as CFDictionary) == errSecItemNotFound {
            var add = base
            add[kSecValueData as String] = data
            SecItemAdd(add as CFDictionary, nil)
        }
    }
}
