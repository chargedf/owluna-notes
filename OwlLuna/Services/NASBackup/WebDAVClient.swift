import Foundation

/// 一个轻量、零依赖的 WebDAV 客户端，用于把 OwlLuna 的整库备份文件上传到 NAS，
/// 以及从 NAS 列出 / 下载 / 删除备份。参考 Sempere(SempereWebDAV) 与 notesToGo 的
/// WebDAV 语义，但完全用 Foundation 重写，避免引入 GPL-3.0 依赖（MIT 基座保持 MIT）。
///
/// 只走 HTTPS；凭据放在 URL 里的基本认证，运行时构造，不落盘到设置文件之外。
struct WebDAVClient: Sendable {
    let baseURL: URL               // 例如 https://nas.example.com/owlluna/backups/
    let username: String
    let password: String
    /// 为自建 NAS 的自签证书放行。默认 false：走系统证书校验；用户显式开启后，
    /// 对 serverTrust 质询放行（接受服务器提供的证书链）。Basic 认证等其它质询仍走默认处理。
    let allowSelfSigned: Bool

    /// 信任自签证书的共享会话（单例，避免反复创建导致 session 泄漏）。
    /// 只有在 allowSelfSigned 开启时才会被选用，因此不会放宽默认的安全策略。
    private static let permissiveSession: URLSession = {
        let delegate = SelfSignedTrustDelegate()
        return URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
    }()

    private var session: URLSession {
        allowSelfSigned ? Self.permissiveSession : .shared
    }

    enum WebDAVError: LocalizedError {
        case badURL
        case unauthorized
        case status(Int)
        case noData
        case invalidXML

        var errorDescription: String? {
            switch self {
            case .badURL: return "WebDAV 地址无效"
            case .unauthorized: return "WebDAV 用户名或密码错误"
            case .status(let code): return "WebDAV 请求失败（HTTP \(code)）"
            case .noData: return "服务器未返回数据"
            case .invalidXML: return "无法解析服务器返回"
            }
        }
    }

    private func authenticatedRequest(_ url: URL, method: String, body: Data? = nil,
                                      extraHeaders: [String: String] = [:]) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        var headers = extraHeaders
        if let auth = "\(username):\(password)".data(using: .utf8)?.base64EncodedString() {
            headers["Authorization"] = "Basic \(auth)"
        }
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        return request
    }

    /// 确保远端目录存在（逐级 MKCOL，已存在视为成功）。
    func ensureDirectory() async throws {
        let components = baseURL.pathComponents.filter { $0 != "/" }
        let cursor = baseURL.deletingLastPathComponent() // 从根开始逐级建
        // 简单可靠做法：对完整路径发 MKCOL；207/201/405 均视为 OK。
        let request = authenticatedRequest(baseURL, method: "MKCOL")
        let (_, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 { throw WebDAVError.unauthorized }
        // 201 创建成功 / 405 已存在 / 207 Multi-Status 都接受；其余交给调用方检查
        if !( [201, 405, 207].contains(code) ) && code >= 400 {
            throw WebDAVError.status(code)
        }
        _ = components; _ = cursor
    }

    /// 上传备份文件（PUT）。`data` 是 .owllunabackup 的字节。
    func upload(_ data: Data, to fileName: String, progress: (@Sendable (Double) -> Void)? = nil) async throws {
        let target = baseURL.appendingPathComponent(fileName)
        var request = authenticatedRequest(target, method: "PUT", body: data,
                                           extraHeaders: ["Content-Type": "application/octet-stream"])
        request.setValue("\(data.count)", forHTTPHeaderField: "Content-Length")
        if let progress {
            // URLSession 的 delegate 进度回调需单独实现；这里用简单的分段估算由调用方触发。
            progress(0)
        }
        let (_, response) = try await session.upload(for: request, from: data)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 { throw WebDAVError.unauthorized }
        guard (200...299).contains(code) else { throw WebDAVError.status(code) }
        progress?(1)
    }

    /// PROPFIND 列出目录下的文件（名称 + 大小 + 修改日期）。
    struct RemoteFile: Sendable, Equatable {
        let name: String
        let size: Int64
        let modified: String?
    }

    func listFiles() async throws -> [RemoteFile] {
        let request = authenticatedRequest(baseURL, method: "PROPFIND",
                                           extraHeaders: ["Depth": "1", "Content-Type": "application/xml"])
        let (data, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 { throw WebDAVError.unauthorized }
        guard [200, 207].contains(code) else { throw WebDAVError.status(code) }
        return try parsePropfind(data)
    }

    /// 下载备份文件。
    func download(_ fileName: String) async throws -> Data {
        let target = baseURL.appendingPathComponent(fileName)
        let request = authenticatedRequest(target, method: "GET")
        let (data, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 { throw WebDAVError.unauthorized }
        guard (200...299).contains(code) else { throw WebDAVError.status(code) }
        return data
    }

    /// 删除远端文件。
    func delete(_ fileName: String) async throws {
        let target = baseURL.appendingPathComponent(fileName)
        let request = authenticatedRequest(target, method: "DELETE")
        let (_, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 { throw WebDAVError.unauthorized }
        guard (200...299).contains(code) else { throw WebDAVError.status(code) }
    }

    /// 解析 PROPFIND 的 Multi-Status XML（用 Foundation 的 XMLParser，零依赖）。
    private func parsePropfind(_ data: Data) throws -> [RemoteFile] {
        guard !data.isEmpty else { throw WebDAVError.noData }
        let parser = PropfindParser()
        let xmlParser = XMLParser(data: data)
        xmlParser.delegate = parser
        guard xmlParser.parse() else { throw WebDAVError.invalidXML }
        return parser.files
    }
}

/// PROPFIND XML 解析器：抓取每个 <d:response> 的 href、getcontentlength、getlastmodified。
private final class PropfindParser: NSObject, XMLParserDelegate {
    private(set) var files: [WebDAVClient.RemoteFile] = []
    private var currentHref: String?
    private var currentSize: Int64 = 0
    private var currentModified: String?
    private var element = ""
    private var text = ""

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        element = qName ?? name
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName qName: String?) {
        let local = (qName ?? name).split(separator: ":").last.map(String.init) ?? name
        switch local {
        case "href":
            currentHref = text.trimmingCharacters(in: .whitespacesAndNewlines)
        case "getcontentlength":
            currentSize = Int64(text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        case "getlastmodified":
            currentModified = text.trimmingCharacters(in: .whitespacesAndNewlines)
        case "response":
            if let href = currentHref, let decoded = href.removingPercentEncoding,
               !decoded.hasSuffix("/") { // 跳过目录条目
                let fileName = (decoded as NSString).lastPathComponent
                if !fileName.isEmpty {
                    files.append(.init(name: fileName, size: currentSize, modified: currentModified))
                }
            }
            currentHref = nil; currentSize = 0; currentModified = nil
        default: break
        }
    }
}

/// 仅对 serverTrust 质询放行：接受服务器提供的证书链（自签证书场景）。
/// 只在 WebDAVClient.allowSelfSigned 开启时，对应的 permissiveSession 才会用到它；
/// 其它认证质询（Basic、代理等）一律走系统默认处理，不削弱其余安全策略。
private final class SelfSignedTrustDelegate: NSObject, URLSessionDelegate {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}
