import SwiftUI
import UIKit
import PencilKit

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
