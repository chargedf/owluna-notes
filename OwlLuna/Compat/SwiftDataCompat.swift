import Foundation
import SwiftUI
import Combine

// ============================================================================
// SwiftDataCompat — 纯 Foundation 的轻量数据层，替代 SwiftData（iOS 16.6 兼容）
//
// OwlLuna 的 SwiftData 索引只是一份「可从磁盘 manifest 完全重建的缓存」。
// 因此这里用纯内存数组实现，启动时由 LibraryIndex.refresh 全量重建，
// 不做磁盘持久化，从而规避 Codable 关系循环引用与 Core Data 迁移的复杂性。
//
// 提供的 API 与 SwiftData 高度一致，使业务代码改动最小：
//   ModelContainer / ModelContext / FetchDescriptor / SortDescriptor / @Query
// ============================================================================

/// 所有可被索引的记录遵循的标记协议（对应 SwiftData 的 PersistentModel）。
/// SwiftData 的 @Model 类自动符合 Identifiable（id 为 PersistentIdentifier）；
/// 这里所有记录类都用 UUID 作 id，因此把 Identifiable 的 ID 固定为 UUID。
protocol PersistentModel: AnyObject, Identifiable where ID == UUID {}

/// 轻量排序描述符（对应 SwiftData/Foundation 的 SortDescriptor）。
/// 自己实现以避免依赖 iOS 17 的 Foundation.SortDescriptor 细节。
struct SortDescriptor<Value> {
    let compare: (Value, Value) -> ComparisonResult

    init<T: Comparable>(_ keyPath: KeyPath<Value, T>, ascending: Bool = true) {
        self.compare = { a, b in
            let av = a[keyPath: keyPath]
            let bv = b[keyPath: keyPath]
            let base: ComparisonResult = av < bv ? .orderedAscending : (av > bv ? .orderedDescending : .orderedSame)
            guard ascending else {
                switch base {
                case .orderedAscending: return .orderedDescending
                case .orderedDescending: return .orderedAscending
                default: return .orderedSame
                }
            }
            return base
        }
    }
}

/// 轻量抓取描述符（对应 SwiftData 的 FetchDescriptor）。
/// predicate 用普通闭包替代 宏；fetchLimit / propertiesToFetch 仅用于兼容调用点语义。
struct FetchDescriptor<Element: PersistentModel> {
    var predicate: ((Element) -> Bool)?
    var sortBy: [SortDescriptor<Element>] = []
    var fetchLimit: Int?
    var propertiesToFetch: [PartialKeyPath<Element>] = []

    init(predicate: ((Element) -> Bool)? = nil,
         sortBy: [SortDescriptor<Element>] = [],
         fetchLimit: Int? = nil) {
        self.predicate = predicate
        self.sortBy = sortBy
        self.fetchLimit = fetchLimit
    }
}

/// 类型擦除的容器，存储某一类记录。
private protocol _TypeBox: AnyObject {
    var all: [Any] { get }
    func append(_ object: Any)
    func remove(_ object: Any)
}

private final class _Box<T: PersistentModel>: _TypeBox {
    var items: [T] = []
    var all: [Any] { items }
    func append(_ object: Any) { if let o = object as? T { items.append(o) } }
    func remove(_ object: Any) {
        if let o = object as? T { items.removeAll { $0 === o } }
    }
}

/// 轻量容器（对应 SwiftData 的 ModelContainer）。纯内存，save 只发出刷新信号。
final class ModelContainer: ObservableObject, @unchecked Sendable {
    @Published private(set) var revision = 0
    private var storage: [ObjectIdentifier: _TypeBox] = [:]
    private let lock = NSLock()

    var mainContext: ModelContext { ModelContext(self) }

    /// 注册某类记录的初始内容（由 LibraryIndex 在重建索引后调用）。
    func register<T: PersistentModel>(_ type: T.Type, _ items: [T]) {
        lock.lock()
        let box = _Box<T>()
        box.items = items
        storage[ObjectIdentifier(T.self)] = box
        lock.unlock()
    }

    func all<T: PersistentModel>(_ type: T.Type) -> [T] {
        lock.lock()
        defer { lock.unlock() }
        return (storage[ObjectIdentifier(T.self)]?.all as? [T]) ?? []
    }

    func insert<T: PersistentModel>(_ object: T) {
        lock.lock()
        let id = ObjectIdentifier(T.self)
        if storage[id] == nil { storage[id] = _Box<T>() }
        storage[id]?.append(object)
        lock.unlock()
    }

    func delete<T: PersistentModel>(_ object: T) {
        lock.lock()
        storage[ObjectIdentifier(T.self)]?.remove(object)
        lock.unlock()
    }

    func fetch<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) throws -> [T] {
        var items = all(T.self)
        if let predicate = descriptor.predicate { items = items.filter(predicate) }
        if !descriptor.sortBy.isEmpty {
            items.sort { a, b in
                for descriptor in descriptor.sortBy {
                    switch descriptor.compare(a, b) {
                    case .orderedAscending: return true
                    case .orderedDescending: return false
                    case .orderedSame: continue
                    }
                }
                return false
            }
        }
        if let limit = descriptor.fetchLimit { items = Array(items.prefix(limit)) }
        return items
    }

    /// 内存索引无需写盘；发出信号让 @Query 视图刷新。
    func save() throws {
        lock.lock()
        revision &+= 1
        lock.unlock()
        DispatchQueue.main.async { self.objectWillChange.send() }
    }

    /// 整体替换某类记录（重建索引用）。
    func replaceAll<T: PersistentModel>(_ type: T.Type, with items: [T]) {
        lock.lock()
        let box = _Box<T>()
        box.items = items
        storage[ObjectIdentifier(T.self)] = box
        lock.unlock()
    }
}

/// 轻量上下文（对应 SwiftData 的 ModelContext）。
final class ModelContext: @unchecked Sendable {
    let container: ModelContainer

    init(_ container: ModelContainer) { self.container = container }

    func fetch<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) throws -> [T] {
        try container.fetch(descriptor)
    }

    func insert<T: PersistentModel>(_ object: T) { container.insert(object) }
    func delete<T: PersistentModel>(_ object: T) { container.delete(object) }
    func save() throws { try container.save() }
}

/// 轻量 @Query（对应 SwiftData 的 @Query）。通过 environmentObject 观察容器刷新。
@propertyWrapper
struct Query<Element: PersistentModel>: DynamicProperty {
    @EnvironmentObject private var container: ModelContainer

    var filter: ((Element) -> Bool)?
    var sortBy: [SortDescriptor<Element>] = []

    var wrappedValue: [Element] {
        let descriptor = FetchDescriptor<Element>(predicate: filter, sortBy: sortBy)
        return (try? container.fetch(descriptor)) ?? []
    }

    @MainActor init() {}
    @MainActor init(filter: @escaping (Element) -> Bool) { self.filter = filter }
    @MainActor init(sort: SortDescriptor<Element>) { self.sortBy = [sort] }
    @MainActor init<T: Comparable>(sort keyPath: KeyPath<Element, T>, ascending: Bool = true) {
        self.sortBy = [SortDescriptor(keyPath, ascending: ascending)]
    }
    @MainActor init(filter: @escaping (Element) -> Bool, sort: SortDescriptor<Element>) {
        self.filter = filter
        self.sortBy = [sort]
    }
    @MainActor init<T: Comparable>(filter: @escaping (Element) -> Bool, sort keyPath: KeyPath<Element, T>, ascending: Bool = true) {
        self.filter = filter
        self.sortBy = [SortDescriptor(keyPath, ascending: ascending)]
    }
}

/// 让 `.modelContainer(app.container)` 调用点保持不变：注入为 environmentObject。
extension View {
    func modelContainer(_ container: ModelContainer) -> some View {
        environmentObject(container)
    }
}
