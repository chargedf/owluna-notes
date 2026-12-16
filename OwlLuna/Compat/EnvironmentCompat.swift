import SwiftUI

// iOS 16 兼容层：OwlLuna 原项目用 `@Environment(SomeClass.self)`（iOS 17 Observation 注入）。
// 深度降级后这些类都是 ObservableObject，iOS 16 下该写法无法编译。
// 这里为每种被注入的类提供 EnvironmentKey + subscript（keypath 形式，iOS 13+ 支持），
// 分「非可选」与「可选」两套：可选版保留原 `app?` / `window?` 语义，默认 nil。

// MARK: - 非可选注入

private struct AppModelKey: EnvironmentKey {
    static let defaultValue: AppModel = fatalError("AppModel 未注入环境")
}
private struct LibraryStoreKey: EnvironmentKey {
    static let defaultValue: LibraryStore = fatalError("LibraryStore 未注入环境")
}
private struct WritingActivityKey: EnvironmentKey {
    static let defaultValue: WritingActivity = fatalError("WritingActivity 未注入环境")
}
private struct FlashcardLibraryKey: EnvironmentKey {
    static let defaultValue: FlashcardLibrary = fatalError("FlashcardLibrary 未注入环境")
}
private struct EditorWindowKey: EnvironmentKey {
    static let defaultValue: EditorWindow = fatalError("EditorWindow 未注入环境")
}
private struct ShelfRequestsKey: EnvironmentKey {
    static let defaultValue: ShelfRequests = fatalError("ShelfRequests 未注入环境")
}
private struct LibraryChangeCenterKey: EnvironmentKey {
    static let defaultValue: LibraryChangeCenter = fatalError("LibraryChangeCenter 未注入环境")
}

// MARK: - 可选注入

private struct AppModelOptKey: EnvironmentKey {
    static let defaultValue: AppModel? = nil
}
private struct EditorWindowOptKey: EnvironmentKey {
    static let defaultValue: EditorWindow? = nil
}
private struct ShelfRequestsOptKey: EnvironmentKey {
    static let defaultValue: ShelfRequests? = nil
}
private struct LaunchCurtainOptKey: EnvironmentKey {
    static let defaultValue: LaunchCurtain? = nil
}

extension EnvironmentValues {
    var appModel: AppModel {
        get { self[AppModelKey.self] }
        set { self[AppModelKey.self] = newValue }
    }
    var libraryStore: LibraryStore {
        get { self[LibraryStoreKey.self] }
        set { self[LibraryStoreKey.self] = newValue }
    }
    var writingActivity: WritingActivity {
        get { self[WritingActivityKey.self] }
        set { self[WritingActivityKey.self] = newValue }
    }
    var flashcardLibrary: FlashcardLibrary {
        get { self[FlashcardLibraryKey.self] }
        set { self[FlashcardLibraryKey.self] = newValue }
    }
    var editorWindow: EditorWindow {
        get { self[EditorWindowKey.self] }
        set { self[EditorWindowKey.self] = newValue }
    }
    var shelfRequests: ShelfRequests {
        get { self[ShelfRequestsKey.self] }
        set { self[ShelfRequestsKey.self] = newValue }
    }
    var libraryChangeCenter: LibraryChangeCenter {
        get { self[LibraryChangeCenterKey.self] }
        set { self[LibraryChangeCenterKey.self] = newValue }
    }

    var appModelOpt: AppModel? {
        get { self[AppModelOptKey.self] }
        set { self[AppModelOptKey.self] = newValue }
    }
    var editorWindowOpt: EditorWindow? {
        get { self[EditorWindowOptKey.self] }
        set { self[EditorWindowOptKey.self] = newValue }
    }
    var shelfRequestsOpt: ShelfRequests? {
        get { self[ShelfRequestsOptKey.self] }
        set { self[ShelfRequestsOptKey.self] = newValue }
    }
    var launchCurtainOpt: LaunchCurtain? {
        get { self[LaunchCurtainOptKey.self] }
        set { self[LaunchCurtainOptKey.self] = newValue }
    }
}
