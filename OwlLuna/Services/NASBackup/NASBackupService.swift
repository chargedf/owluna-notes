import Foundation

/// 把 OwlLuna 内置的整库备份能力（LibraryBackup，AppleArchive 单文件）通过 WebDAV
/// 对接到 NAS。备份与恢复都复用基座已有实现，保证与 App 的备份格式 100% 兼容。
///
/// 用法（在 Settings 里接入，见 INTEGRATION.md）：
///   let svc = NASBackupService(client: client, root: storageRoot)
///   try await svc.backupNow()      // 生成本地备份 -> PUT 到 NAS
///   let files = try await svc.remoteBackups()
///   try await svc.restore(file: files[0])  // GET 到本地 -> LibraryBackup.restore
struct NASBackupService: Sendable {
    let client: WebDAVClient
    let root: StorageRoot

    enum ServiceError: LocalizedError {
        case restoreFailed(String)

        var errorDescription: String? {
            switch self {
            case .restoreFailed(let msg): return "恢复失败：\(msg)"
            }
        }
    }

    /// 立即备份：调用基座的整库备份，然后把结果上传到 NAS。
    @discardableResult
    func backupNow(now: Date = .now) async throws -> String {
        // LibraryBackup.create 是同步的，放到后台线程避免阻塞 UI。
        let backupURL = try await Task.detached(priority: .userInitiated) {
            try LibraryBackup.create(root: self.root, now: now)
        }.value
        let data = try Data(contentsOf: backupURL)
        let name = backupURL.lastPathComponent
        try await client.ensureDirectory()
        try await client.upload(data, to: name)
        return name
    }

    /// 列出 NAS 上的备份文件。
    func remoteBackups() async throws -> [WebDAVClient.RemoteFile] {
        try await client.ensureDirectory()
        let all = try await client.listFiles()
        return all.filter { $0.name.hasSuffix(".\(LibraryBackup.fileExtension)") }
                  .sorted { ($0.modified ?? "") > ($1.modified ?? "") }
    }

    /// 从 NAS 下载一个备份并恢复到资料库。恢复逻辑完全复用 LibraryBackup.restore，
    /// 因此与 App 内“从文件恢复”行为一致（不覆盖、冲突另存副本、回收站状态保留）。
    @discardableResult
    func restore(file: WebDAVClient.RemoteFile, progress: @escaping LibraryBackup.Report = { _ in }) async throws -> LibraryBackup.Summary {
        let data = try await client.download(file.name)
        let temp = FileManager.default.temporaryDirectory
            .appending(path: "nas-restore-\(UUID().uuidString).\(LibraryBackup.fileExtension)")
        try data.write(to: temp)
        defer { try? FileManager.default.removeItem(at: temp) }
        do {
            return try await LibraryBackup.restore(from: temp, into: root, progress: progress)
        } catch {
            throw ServiceError.restoreFailed(error.localizedDescription)
        }
    }

    /// 自动备份：保留最近 N 个，删除更旧的（防止 NAS 空间被占满）。
    func prune(keeping newest: Int = 5) async throws {
        let files = try await remoteBackups()
        guard files.count > newest else { return }
        for old in files.dropFirst(newest) {
            try await client.delete(old.name)
        }
    }
}

/// NAS 备份设置项（存到 UserDefaults；密码建议放 Keychain，这里给出结构，接入时可换成 Keychain 封装）。
struct NASBackupSettings: Codable, Sendable {
    var enabled: Bool = false
    var serverURL: String = ""     // https://nas.example.com/owlluna/backups/
    var username: String = ""
    // password 不入 Codable，避免明文落到 UserDefaults / iCloud。
    var autoBackup: Bool = false
    var keepCount: Int = 5
    var allowSelfSigned: Bool = false

    func client(password: String) throws -> WebDAVClient {
        guard let url = URL(string: serverURL), url.scheme?.lowercased() == "https" else {
            throw WebDAVClient.WebDAVError.badURL
        }
        return WebDAVClient(baseURL: url, username: username, password: password,
                            allowSelfSigned: allowSelfSigned)
    }
}
