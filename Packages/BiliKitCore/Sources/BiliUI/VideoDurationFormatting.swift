import Foundation

/// 视频时长文字与未看完时的进度比例；供视频卡片在同一时间轴上表达时长与位置。
///
/// 调用方保证时长非负，负数触发 precondition。
public enum VideoDurationFormatting {
    public static func string(
        seconds: Int,
        locale: Locale = InterfaceLocale.current
    ) -> String {
        precondition(seconds >= 0, "Video duration must be nonnegative")

        let pattern: Duration.TimeFormatStyle.Pattern =
            if seconds < 3_600 {
                .minuteSecond(padMinuteToLength: 1)
            } else {
                .hourMinuteSecond(padHourToLength: 1)
            }
        return Duration.seconds(seconds).formatted(
            .time(pattern: pattern).locale(locale)
        )
    }

    /// 只有确定时长且开播后、到片尾前才有进度条；完成和未开始由卡片自己的文案表达。
    package static func inProgressFraction(positionSeconds: Int, durationSeconds: Int) -> Double? {
        guard positionSeconds > 0, positionSeconds < durationSeconds else { return nil }
        return Double(positionSeconds) / Double(durationSeconds)
    }
}
