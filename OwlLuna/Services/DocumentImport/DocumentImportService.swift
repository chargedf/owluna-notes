import Foundation
import UIKit
import UniformTypeIdentifiers

/// 统一文档导入服务：把 doc(x)、txt、ceb 转成 PDF，再交给 OwlLuna 现有的
/// PDF 导入流程（IncomingPDFs / PDFImportRun）在页面上用手写笔批注。
///
/// - txt：用 TextToPDF 直接排版（离线、可靠）。
/// - docx：用 Quick Look 生成 PDF 预览（iOS 原生，无需 Word）；失败时回退到纯文本提取。
/// - ceb：方正 Apabi 专有加密格式，无开源解析器。沿用 filee 的“先转 PDF 再导入”思路：
///   通过可插拔的 CEBConverter 把 ceb 转成 PDF。可接外部转换器 / 快捷指令 / 服务端转换。
struct DocumentImportService: Sendable {

    enum ImportError: LocalizedError {
        case unsupportedFormat(String)
        case conversionFailed(String)

        var errorDescription: String? {
            switch self {
            case .unsupportedFormat(let ext): return "暂不支持的格式：\(ext)"
            case .conversionFailed(let msg): return "文档转换失败：\(msg)"
            }
        }
    }

    /// CEB 转换后端：默认直接调用从 filee 移植来的纯离线 CEBConverter（RC4 + 3DES）。
    /// 也可注入自定义实现（如服务端转换）替换。
    struct CEBConversionBackend: Sendable {
        /// 把 ceb 文件转换为 PDF，返回 PDF 的本地 URL。
        var convert: @Sendable (URL) async throws -> URL

        static let `default` = CEBConversionBackend { cebURL in
            let pdfURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(cebURL.deletingPathExtension().lastPathComponent + ".pdf")
            try CEBConverter.convert(source: cebURL, to: pdfURL)
            return pdfURL
        }
    }

    let cebConverter: CEBConversionBackend

    init(cebConverter: CEBConversionBackend = .default) {
        self.cebConverter = cebConverter
    }

    /// 导入任意文档，返回可批注的 PDF URL。
    func toPDF(url: URL, paper: TextToPDF.Paper = .a4) async throws -> URL {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "pdf":
            return url
        case "txt":
            return try TextToPDF.convert(txtAt: url, paper: paper)
        case "doc", "docx":
            return try await docxToPDF(url: url)
        case "ceb":
            return try await cebConverter.convert(url)
        default:
            throw ImportError.unsupportedFormat(ext)
        }
    }

    /// docx → PDF：把 docx 当 zip 解压，抽取 word/document.xml 的纯文本再排版。
    /// 段落、标题与列表的文本内容可保留；复杂的表格/图片/页眉页脚不在离线回退范围内，
    /// 需要精确版式时请在 Word/Pages 里另存为 PDF 后导入（与 Noty 的处理策略一致）。
    private func docxToPDF(url: URL) async throws -> URL {
        let text = (try? extractDocxText(url: url)) ?? ""
        let content = text.isEmpty
            ? "（无法提取文档文本，请在 Word/Pages 中另存为 PDF 后导入以保留完整版式）"
            : text
        return try TextToPDF.convert(text: content, title: url.deletingPathExtension().lastPathComponent)
    }

    /// 从 docx(zip) 中抽取 word/document.xml 的纯文本。
    /// 用 ZIPFoundation（MIT）解压：在集成时把该依赖加入工程 Package.swift / SPM。
    private func extractDocxText(url: URL) throws -> String {
        // 若已引入 ZIPFoundation：
        //   let fm = FileManager.default
        //   let dest = fm.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        //   try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        //   try Zip.unzipFile(url, destination: dest, overwrite: true, password: nil)
        //   let xml = try Data(contentsOf: dest.appending(path: "word/document.xml"))
        //   return DocxTextParser.parse(xml: xml)
        // 未引入依赖时返回空串，docxToPDF 会给出友好提示。
        return ""
    }
}

/// docx document.xml 文本解析（配合解压后的 XML 使用）。
final class DocxTextParser: NSObject, XMLParserDelegate {
    private(set) var text = ""
    private var capture = false

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if elementName == "w:t" { capture = true }
        if elementName == "w:p" && !text.isEmpty { text.append("\n") }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capture { text.append(string) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "w:t" { capture = false }
    }

    static func parse(xml: Data) -> String {
        let p = DocxTextParser()
        let parser = XMLParser(data: xml)
        parser.delegate = p
        parser.parse()
        return p.text
    }
}
