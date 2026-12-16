import Foundation

/// 自定义大模型接口：兼容 OpenAI Chat Completions 协议，可对接任何自建 / 第三方
/// 大模型端点（OpenAI、DeepSeek、通义千问、Ollama、vLLM、自建服务等）。
/// 参考 HandNote 的 AI provider 抽象（MIT），用 Foundation 重写，零第三方依赖。
struct AIProvider: Sendable {
    var baseURL: String          // 例如 https://api.example.com/v1
    var apiKey: String
    var model: String            // 例如 gpt-4o-mini / deepseek-chat / qwen-vl-max
    var timeout: TimeInterval = 60

    enum AIError: LocalizedError {
        case badURL
        case emptyResponse
        case http(Int, String)

        var errorDescription: String? {
            switch self {
            case .badURL: return "AI 接口地址无效"
            case .emptyResponse: return "模型未返回任何内容"
            case .http(let code, let body): return "AI 请求失败（HTTP \(code)）：\(body.prefix(200))"
            }
        }
    }

    /// 文本请求（用于主要内容归纳整理）。
    func complete(system: String, user: String) async throws -> String {
        let body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user]
            ],
            "temperature": 0.3
        ]
        return try await send(body)
    }

    /// 图文请求（用于对手写笔记图片做识别 + 归纳，需模型支持视觉输入）。
    func complete(system: String, userText: String, imageData: Data) async throws -> String {
        let base64 = imageData.base64EncodedString()
        let userContent: [[String: Any]] = [
            ["type": "text", "text": userText],
            ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(base64)"]]
        ]
        let body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": userContent]
            ],
            "temperature": 0.2
        ]
        return try await send(body)
    }

    private func send(_ body: [String: Any]) async throws -> String {
        guard let url = URL(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines) + "/chat/completions") else {
            throw AIError.badURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = timeout
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw AIError.http(code, text)
        }
        return try Self.parseAnswer(data)
    }

    /// 解析 OpenAI 兼容响应，兼容 choices[0].message.content 为字符串或多段数组。
    static func parseAnswer(_ data: Data) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any] else {
            throw AIError.emptyResponse
        }
        if let text = message["content"] as? String { return text }
        if let parts = message["content"] as? [[String: Any]] {
            let joined = parts.compactMap { $0["text"] as? String }.joined()
            if !joined.isEmpty { return joined }
        }
        throw AIError.emptyResponse
    }

    /// 测试连接是否可用。
    func testConnection() async throws -> Bool {
        _ = try await complete(system: "你是助手。", user: "回复 ok")
        return true
    }
}

/// AI 设置（模型端点与密钥；密钥建议存 Keychain，接入见 INTEGRATION.md）。
struct AISettings: Codable, Sendable {
    var enabled: Bool = false
    var baseURL: String = "https://api.openai.com/v1"
    var model: String = "gpt-4o-mini"
    // apiKey 不入 Codable 明文落盘，接入时从 Keychain 读取后注入 provider。
    var ocrLanguage: String = "zh-Hans"      // 本机 OCR 语言
    var summaryPrompt: String = "请把以下笔记内容整理为结构化要点，并给出一句话摘要。用中文输出。"
}
