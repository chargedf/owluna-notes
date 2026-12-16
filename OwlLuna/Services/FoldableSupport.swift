import SwiftUI

/// 折叠屏 iPhone（用户所称 “iPhone Duo”）适配辅助。
/// 折叠屏在展开 / 折叠时窗口尺寸与 size class 会动态变化，UIKit 会触发
/// `traitCollectionDidChange` / SwiftUI 的 `horizontalSizeClass` 更新。
/// 这里提供：
///  1) 一个环境键 `FoldableLayout`，让视图感知“展开/折叠/常规”状态；
///  2) 一个 ViewModifier，在宽度变化时给内容不同的列数与工具栏布局；
///  3) 一个页面重排建议函数，供画布在展开时切换到“双页并排 / 宽画布”。
///
/// 接入方式见 INTEGRATION.md 的“折叠屏适配”一节。

enum FoldState: Sendable, Equatable {
    case compact     // 折叠态 / 常规 iPhone：单列
    case expanded    // 展开态 / 大屏：双列或宽画布
}

/// 依据水平尺寸判断当前形态。阈值可调：展开态一般 ≥ 700pt。
func foldState(for width: CGFloat) -> FoldState {
    width >= 700 ? .expanded : .compact
}

private struct FoldStateKey: EnvironmentKey {
    static let defaultValue: FoldState = .compact
}

extension EnvironmentValues {
    var foldState: FoldState {
        get { self[FoldStateKey.self] }
        set { self[FoldStateKey.self] = newValue }
    }
}

/// 用 GeometryReader 监听容器宽度，把 foldState 注入环境，供子树自适应。
struct FoldAwareContainer<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { geo in
            content
                .environment(\.foldState, foldState(for: geo.size.width))
                .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

/// 在展开态使用多列网格，折叠态使用单列列表。用于资料库卡片、页面缩略图等。
struct AdaptiveColumns: ViewModifier {
    @Environment(\.foldState) private var fold
    let compact: Int
    let expanded: Int

    func body(content: Content) -> some View {
        let count = fold == .expanded ? expanded : compact
        content
        // 调用方把 count 传给自己的 LazyVGrid / 布局，例如：
        //   LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: count))
        // 这里用一个透明偏好值把列数向上传递。
            .preference(key: ColumnCountPreference.self, value: count)
    }
}

struct ColumnCountPreference: PreferenceKey {
    static let defaultValue: Int = 1
    static func reduce(value: inout Int, nextValue: () -> Int) { value = max(value, nextValue()) }
}

extension View {
    /// 包裹在根视图外层以启用折叠屏感知。
    func foldAware() -> some View { FoldAwareContainer(content: { self }) }

    /// 读取由 AdaptiveColumns 传递的列数。
    func onColumnCount(_ perform: @escaping (Int) -> Void) -> some View {
        onPreferenceChange(ColumnCountPreference.self, perform: perform)
    }
}
