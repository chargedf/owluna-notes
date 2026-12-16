# OwlLuna 移植模块集成指南

本工程以 **OwlLuna**（MIT）为基座，新增了四个可移植模块。所有模块均为纯 Apple 框架 /
零第三方依赖（AI 与 WebDAV 用 Foundation，OCR 用 Vision），保持 MIT 兼容。

> **重要**：本目录中的代码在 Linux 沙箱中编写，**未经 Xcode 编译验证**。请在
> `macOS + Xcode 27` 或 GitHub Actions（见 `.github/workflows/build-unsigned-ipa.yml`）中编译，
> 先在模拟器跑通再上真机。以下是精确到文件与函数级的接线说明。

---

## 0. 构建未签名 IPA（最高优先级，先跑通这一步）

1. 把本仓库 push 到你自己的 GitHub（新建一个空仓库，`git remote add origin <你的地址>` 后 `git push`）。
2. Actions 会自动触发 `.github/workflows/build-unsigned-ipa.yml`（也可手动 `workflow_dispatch`）。
3. 它在 `macos-26` 虚拟机上用 `CODE_SIGNING_ALLOWED=NO` 归档，把 `.app`（含 Widget）打成标准 IPA：
   `Payload/OwlLuna.app` → zip → `OwlLuna-*.ipa`。
4. 在 Actions 页面下载 artifact `OwlLuna-unsigned-IPA` 及 `.sha256`。

**注意**：默认 entitlements 已切到不含 iCloud 的 `Config/OwlLuna.entitlements`，
因此 iCloud 同步在自签版本里显示不可用（预期行为）。WebDAV/NAS 备份不依赖 iCloud，可正常使用。

**自签安装**（任选其一，均在你自己的机器上）：AltStore / SideStore / Sideloadly / 爱思助手。
免费 Apple ID 签名 7 天到期，需定期刷新。本项目不提供也不分发任何签名。

> 若 `macos-26` 镜像上的 Xcode 版本低于 27，构建会失败。两种解法：
> (a) 把 runner 换成带 Xcode 27 的自托管 macOS runner（`runs-on: 你的标签`）；
> (b) 在 workflow 的 `Select latest Xcode` 步骤里改用具体版本。

---

## 1. WebDAV / NAS 备份恢复

**新增文件**：`OwlLuna/Services/NASBackup/WebDAVClient.swift`、`NASBackupService.swift`

**接线位置**：`OwlLuna/Settings/OwlLunaSettingsView.swift`（设置页增加一个 “NAS 备份” 分区）。

```swift
// 备份按钮的动作
let settings = NASBackupSettings(/* 从 UserDefaults 读取 */)
let key = /* 从 Keychain 读取密码 */
let client = try settings.client(password: key)
let svc = NASBackupService(client: client, root: storageRoot)
let name = try await svc.backupNow()     // 复用 LibraryBackup 整库备份
```

- `root: StorageRoot` 从 App 现有的存储环境取（参考 `LibraryBackup.create(root:)` 的调用处）。
- 恢复：`let files = try await svc.remoteBackups()`，选一个 `try await svc.restore(file: files[0])`。
- 自动清理：`try await svc.prune(keeping: 5)`。
- SMB：群晖/威联通等 NAS 都提供 WebDAV 服务，优先用 HTTPS WebDAV。若必须原生 SMB，
  引入 `AMSMB2`（LGPL）另起 target，避免污染 MIT 主工程。
- 密码请存 Keychain，不要写进 `NASBackupSettings` 的 Codable 字段（已按此设计）。

---

## 2. 自定义 AI 接口 + 手写识别 + 内容归纳

**新增文件**：`OwlLuna/Services/AI/AIProvider.swift`、`HandwritingAI.swift`

**接线位置 A**：设置页加 “AI 接口” 分区，填 baseURL / model / apiKey（密钥存 Keychain）。
**接线位置 B**：手写页面工具栏加一个 “AI 归纳” 按钮，把当前页渲染成 `UIImage` 后：

```swift
let provider = AIProvider(baseURL: s.baseURL, apiKey: keyFromKeychain, model: s.model)
let result = try await HandwritingAI.summarize(handwriting: pageImage, provider: provider, settings: s)
// 把 result 作为文本框插入当前页，或显示在弹窗中
```

- 潦草手写建议用视觉模型：`HandwritingAI.summarizeWithVision(...)`（需模型支持 image_url）。
- 录音一键转文字后归纳：OwlLuna 已有 `Transcription.swift` 生成转写文本，
  `try await HandwritingAI.summarize(transcript: transcript, provider: provider, settings: s)`。
- 兼容任何 OpenAI Chat Completions 端点：OpenAI / DeepSeek / 通义千问 / Ollama / vLLM / 自建。
- 本机 OCR（Vision）离线可用，无网络也能把手写变成可搜索文本。

---

## 3. doc(x) / txt / ceb 导入并批注

**新增文件**：`OwlLuna/Services/DocumentImport/TextToPDF.swift`、`DocumentImportService.swift`

**接线位置**：`OwlLuna/Library/IncomingPDFs.swift` 或导入入口，在接收 PDF 之前先做转换：

```swift
let importer = DocumentImportService(cebConverter: .default)
let pdfURL = try await importer.toPDF(url: pickedFileURL)   // docx/txt/ceb -> PDF
// 之后把 pdfURL 交给现有的 PDF 导入流程（PDFImportRun）
```

- **txt**：`TextToPDF` 直接排版成 A4/Letter PDF，离线可靠，开箱可用。
- **docx**：默认走文本提取回退。要保留图片/表格/版式，请在工程加入 `ZIPFoundation`（MIT）后，
  取消 `extractDocxText` 中的注释以解压 `word/document.xml`；精确版式仍建议先另存为 PDF。
- **ceb**：方正 Apabi 专有加密格式，无开源解析器。`CEBConverter.default` 沿用 filee
  的“先转 PDF 再导入”：从 App Group 共享目录读取转换好的同名 PDF。你需要：
  1. 提供转换后端（外部转换 App / 快捷指令 / 服务端），把 ceb 转成 PDF 后写入 App Group；
  2. 或在 share extension 里直接接收转换后的 PDF。
  3. 也可注入自定义 `CEBConverter { url in ... }` 接你自己的转换服务。

> **关于 filee**：本次环境未检索到你之前 filee 项目的具体实现。若你有那段 ceb 转换代码
> （大概率是外部工具或服务调用），把它填进 `CEBConverter.convert` 即可直接复用。

---

## 4. 折叠屏 iPhone（iPhone Duo）适配

**新增文件**：`OwlLuna/Services/FoldableSupport.swift`

**接线位置**：App 根视图加 `.foldAware()`，资料库/缩略图网格读 `onColumnCount`：

```swift
ContentView()
    .foldAware()

// 在网格所在视图
.onColumnCount { count in self.columns = count }
```

- 展开态（宽度 ≥ 700pt）：资料库用多列、编辑器可并排两页；折叠态回到单列。
- 画布在展开时可切换到“宽画布 / 双页”，折叠时自动回到连续滚动。
- 具体阈值与并排策略可按真机调试（`foldState(for:)` 中的 700）。

---

## 5. 建议的迭代顺序

1. **先构建 IPA**：push → Actions 跑通，确认基座能打成未签名 IPA 并能自签安装。
2. **再接 NAS 备份**（改动局限在设置页，风险最低，且验证整库备份格式兼容）。
3. **接文档导入**（txt 先验证，docx 加 ZIPFoundation，ceb 接你的转换后端）。
4. **最后接 AI**（密钥存 Keychain，注意隐私与费用提示）。
5. 折叠屏适配贯穿始终，随真机调整阈值。

每接一个模块后重新跑一次 Actions 构建，确保仍能产出 IPA，避免一次性集成过多导致定位困难。

---

## 附：iOS 16.6 深度降级说明（本仓库已应用）

基座原生要求 iOS 18 / SwiftData / @Observable。为兼容 iOS 16.6，已在源码层完成以下降级：

1. **SwiftData → 纯 Foundation 兼容层**（`OwlLuna/Compat/SwiftDataCompat.swift`）
   - 用内存数组实现 `ModelContainer / ModelContext / FetchDescriptor / SortDescriptor / @Query`。
   - 索引是「可从磁盘 manifest 重建的缓存」，故 `LibraryIndex.makeContainer` 每次返回新容器并由启动流程全量重建，不做磁盘持久化。
   - 全工程删除 `import SwiftData`、`#Predicate`、`@Model` 等宏；模型类改为遵循 `PersistentModel` 的普通 final class。
   - 反向关系 `folder.notebooks` 不再自动维护，删除文件夹处改为从索引按 `folder.id` 派生。

2. **@Observable → ObservableObject**
   - 25 个类改为 `ObservableObject`，存储属性加 `@Published`（`@ObservationIgnored` 的保持普通），`@Bindable` → `@ObservedObject`。
   - 已知限制：视图仍以 `@Environment(X.self)` 持有，改为 ObservableObject 后不自动订阅刷新；要完整响应式需改为 `@EnvironmentObject` + `.environmentObject()`（不影响编译安装）。

3. **iOS 17 API**
   - `onChange(of:initial:)` → iOS 16 单参数 `onChange(of:)`；依赖旧值的 3 处用 `@State` 保存前值。
   - Widget 移除 iOS 18 的 Control Widget，`containerBackground(for:)`/`widgetAccentedRenderingMode` 替换为 iOS 16 写法。

4. **构建**：部署目标 `IPHONEOS_DEPLOYMENT_TARGET=16.6`；流水线使用 runner 预装 Xcode（26.x），无需 Xcode 27。

验证方式：push 触发 `.github/workflows/build-unsigned-ipa.yml`，在 Actions 的 Artifacts 下载未签名 IPA，自签安装。
