import SwiftUI
import UIKit
import PencilKit
import AVFoundation

// ============================================================================
// LegacySupport — iOS 16.6 运行期兼容层（部署目标 16.6，用 iOS 18 SDK 编译）
//
// 两件职责：
// 1. 同名遮蔽 SwiftUI 的 `AccessibilityNotification`（iOS 17+），让 23 个文件里
//    60 余处 `AccessibilityNotification.Announcement(text).post()` 原样编译通过，
//    iOS 16 上退回 UIAccessibility 公告。
// 2. 为 PencilKit 的 `PKStrokePoint` 提供 `wlCopy`，iOS 17+ 保留 secondaryScale，
//    iOS 16 改用 iOS 14 起就有的 7 参数构造器。
// ============================================================================

enum AccessibilityNotification {
    struct Announcement {
        let announcement: String

        init(_ announcement: String) {
            self.announcement = announcement
        }

        func post() {
            if #available(iOS 17.0, *) {
                SwiftUI.AccessibilityNotification.Announcement(announcement).post()
            } else {
                UIAccessibility.post(notification: .announcement, argument: announcement)
            }
        }
    }
}

/// iOS 17 的 `.numericText(value:)` 在 iOS 16 退回 `.numericText()`（不带滚动方向）。
func wlNumericText(_ value: Double) -> ContentTransition {
    if #available(iOS 17.0, *) {
        return .numericText(value: value)
    }
    return .numericText()
}

extension PKStrokePoint {
    /// 复制当前点，可替换位置 / 时间 / 大小 / 不透明度 / 力度 / 方位角 / 高度角。
    /// iOS 17+ 保留 secondaryScale；iOS 16 使用不带 secondaryScale 的构造器。
    func wlCopy(location: CGPoint? = nil,
                timeOffset: TimeInterval? = nil,
                size: CGSize? = nil,
                opacity: CGFloat? = nil,
                force: CGFloat? = nil,
                azimuth: CGFloat? = nil,
                altitude: CGFloat? = nil) -> PKStrokePoint {
        let place = location ?? self.location
        let time = timeOffset ?? self.timeOffset
        let nib = size ?? self.size
        let alpha = opacity ?? self.opacity
        let press = force ?? self.force
        let azimuthAngle = azimuth ?? self.azimuth
        let altitudeAngle = altitude ?? self.altitude
        if #available(iOS 17.0, *) {
            return PKStrokePoint(location: place, timeOffset: time, size: nib, opacity: alpha, force: press,
                                 azimuth: azimuthAngle, altitude: altitudeAngle, secondaryScale: secondaryScale)
        } else {
            return PKStrokePoint(location: place, timeOffset: time, size: nib, opacity: alpha, force: press,
                                 azimuth: azimuthAngle, altitude: altitudeAngle)
        }
    }
}

// MARK: - PencilKit 墨型（iOS 17 新增 monoline / fountainPen / crayon / watercolor）

extension PKInkingTool.InkType {
    /// iOS 17 才有的墨水类型；iOS 16 的 `PKInkingTool.InkType` 只有 pen / pencil / marker，恒为 false。
    var wlIsMonoline: Bool {
        if #available(iOS 17.0, *) { return self == .monoline }
        return false
    }

    var wlIsFountainPen: Bool {
        if #available(iOS 17.0, *) { return self == .fountainPen }
        return false
    }

    var wlIsCrayon: Bool {
        if #available(iOS 17.0, *) { return self == .crayon }
        return false
    }

    var wlIsWatercolor: Bool {
        if #available(iOS 17.0, *) { return self == .watercolor }
        return false
    }
}

// MARK: - 录音权限（iOS 17 的 AVAudioApplication → iOS 16 的 AVAudioSession）

func wlRequestRecordPermission() async -> Bool {
    if #available(iOS 17.0, *) {
        return await AVAudioApplication.requestRecordPermission()
    } else {
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }
}

// MARK: - 键盘焦点（focusable 在 iOS 上为 iOS 17+）

extension View {
    /// iOS 17+ 调用 `focusable(true)`；iOS 16 原样返回（无键盘焦点支持）。
    @ViewBuilder
    func wlFocusable() -> some View {
        if #available(iOS 17.0, *) {
            self.focusable(true)
        } else {
            self
        }
    }
}

// MARK: - 三次贝塞尔缓动（iOS 17 的 UnitCurve.bezier 的 iOS 16 等价实现）

enum WLCubicBezier {
    /// 与 CSS `cubic-bezier(x1, y1, x2, y2)` 一致：给定进度 x∈[0,1]，先反解参数 u 使 Bx(u)=x，再返回 By(u)。
    static func value(x1: Double, y1: Double, x2: Double, y2: Double, at x: Double) -> Double {
        let target = min(max(x, 0), 1)
        var lower = 0.0
        var upper = 1.0
        var u = target
        for _ in 0..<48 {
            let bx = curve(u, x1, x2)
            if abs(bx - target) < 1e-7 { break }
            if bx < target { lower = u } else { upper = u }
            u = (lower + upper) / 2
        }
        return curve(u, y1, y2)
    }

    private static func curve(_ u: Double, _ a: Double, _ b: Double) -> Double {
        let v = 1 - u
        return 3 * v * v * u * a + 3 * v * u * u * b + u * u * u
    }
}
