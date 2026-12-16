import Foundation
@preconcurrency import Vision
import UIKit

/// 手写笔记 AI 处理：本机 OCR（Apple Vision，离线）+ 自定义大模型归纳整理。
/// 两条路径：
///  1) 对手写页面图片做本机文字识别（无需联网、无需模型）；
///  2) 把识别文本或录音转写文本交给 AIProvider 做主要内容归纳整理。
struct HandwritingAI: Sendable {

    // MARK: - 本机手写 OCR（Apple Vision）

    /// 对一张页面图片做文字识别，返回按位置排序的文本行。
    static func recognizeText(in image: UIImage, language: String = "zh-Hans") async throws -> [String] {
        guard let cgImage = image.cgImage else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = [language, "en-US"]
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try handler.perform([request])
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
        let observations = request.results ?? []
        let sorted = observations.sorted { a, b in
            // 按垂直位置（从上到下）排序，保持阅读顺序。
            a.boundingBox.midY > b.boundingBox.midY
        }
        return sorted.compactMap { $0.topCandidates(1).first?.string }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// 识别并把所有行拼成一段文本，供后续归纳。
    static func recognizeTextJoined(in image: UIImage, language: String = "zh-Hans") async throws -> String {
        let lines = try await recognizeText(in: image, language: language)
        return lines.joined(separator: "\n")
    }

    // MARK: - 自定义大模型归纳整理

    /// 对手写笔记（页面图片）先本机 OCR 再交给大模型归纳。
    static func summarize(handwriting image: UIImage, provider: AIProvider, settings: AISettings) async throws -> String {
        let text = try await recognizeTextJoined(in: image, language: settings.ocrLanguage)
        guard !text.isEmpty else { return "" }
        return try await provider.complete(system: settings.summaryPrompt, user: text)
    }

    /// 对录音的转写文本做一键归纳整理。
    static func summarize(transcript: String, provider: AIProvider, settings: AISettings) async throws -> String {
        guard !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        return try await provider.complete(system: settings.summaryPrompt, user: transcript)
    }

    /// 直接把页面图片发给支持视觉的大模型做识别 + 归纳（适合潦草手写，效果更好但需联网与视觉模型）。
    static func summarizeWithVision(handwriting image: UIImage, provider: AIProvider, settings: AISettings) async throws -> String {
        let jpeg = image.jpegData(compressionQuality: 0.8) ?? Data()
        return try await provider.complete(system: settings.summaryPrompt,
                                           userText: "请识别这张手写笔记图片，并整理为结构化要点与一句话摘要。",
                                           imageData: jpeg)
    }
}
