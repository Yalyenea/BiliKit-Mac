import BiliApplication
import Foundation

/// 账号 sheet 各状态的标题、失败说明与读屏通告，界面与通告共用同一份文案。
enum AuthenticationStatusText {
    static func title(
        for state: AuthenticationState,
        operation: AuthenticationOperation
    ) -> String {
        switch state {
        case .signedOut: AuthFeatureStrings.localized("尚未登录")
        case .restoring: AuthFeatureStrings.localized("正在检查本机登录状态…")
        case .requestingQRCode: AuthFeatureStrings.localized("正在获取登录二维码…")
        case .awaitingScan: AuthFeatureStrings.localized("请扫码登录")
        case .awaitingConfirmation: AuthFeatureStrings.localized("请在手机上确认")
        case .finalizing: AuthFeatureStrings.localized("正在确认登录…")
        case .signedIn: AuthFeatureStrings.localized("已登录")
        case .signingOut: AuthFeatureStrings.localized("正在清除本机登录状态…")
        case .expired: AuthFeatureStrings.localized("二维码已过期")
        case .failed:
            switch operation {
            case .restore: AuthFeatureStrings.localized("暂时无法确认登录状态")
            case .login: AuthFeatureStrings.localized("登录未完成")
            case .logout: AuthFeatureStrings.localized("无法退出登录")
            }
        }
    }

    static func detail(
        for failure: AuthenticationFailure,
        operation: AuthenticationOperation
    ) -> String {
        switch (operation, failure) {
        case (_, .network):
            AuthFeatureStrings.localized("网络暂时不可用，请稍后重试。")
        case (.login, .serviceUnavailable):
            AuthFeatureStrings.localized("登录服务未接受本次请求，请重新扫码。")
        case (_, .serviceUnavailable):
            AuthFeatureStrings.localized("登录服务暂时不可用，请稍后重试。")
        case (_, .invalidResponse):
            AuthFeatureStrings.localized("暂时无法处理登录服务的响应，请稍后重试。")
        case (.logout, .credentialUnavailable):
            AuthFeatureStrings.localized("无法清除本机钥匙串中的登录信息，请重试退出。")
        case (_, .credentialUnavailable):
            AuthFeatureStrings.localized("无法访问这台 Mac 的钥匙串。请解锁 Mac 后重试。")
        }
    }

    /// 进入这个状态时要通告给读屏的一句话；为 nil 时不通告。
    ///
    /// 扫码确认、过期与恢复由手机或网络推动，落定后通告标题，失败同时说明原因。
    /// 过渡中的进度会很快被结果取代，避免通告接连打断。
    static func announcement(
        for state: AuthenticationState,
        operation: AuthenticationOperation
    ) -> String? {
        switch state {
        case .restoring, .requestingQRCode, .finalizing, .signingOut:
            nil
        case .failed(let failure):
            AuthFeatureStrings.localized(
                "\(title(for: state, operation: operation))。\(detail(for: failure, operation: operation))"
            )
        case .signedOut, .awaitingScan, .awaitingConfirmation, .signedIn, .expired:
            title(for: state, operation: operation)
        }
    }
}
