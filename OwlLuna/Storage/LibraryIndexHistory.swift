import Foundation

/// 历史索引 schema（V1–V5）与 SwiftData 迁移计划已随 iOS 16.6 降级移除。
///
/// 原来的索引是 SwiftData store，需要保留旧 schema 以便迁移。降级后索引改为
/// 「每次启动从 notebook manifest 全量重建的纯内存缓存」（见 SwiftDataCompat.swift
/// 与 LibraryIndex.makeContainer），不再有持久化 store，因此无需版本化 schema 或迁移计划。
/// 此文件保留仅为占位，避免破坏引用结构；不含任何代码。
