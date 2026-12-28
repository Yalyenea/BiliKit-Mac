import BiliApplication
import BiliUI
import SwiftUI

/// 账号窗口的状态与操作栏；认证流程归模型，界面只持有本机凭据删除的待确认意图。
///
/// 打开时触发启动恢复；消失时经 `cancelPresentedLoginWork` 仅取消登录挑战。恢复、确认和登出仍由模型继续。
public struct AuthenticationView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var removal: CredentialRemoval?
    private let model: AuthenticationViewModel

    public init(model: AuthenticationViewModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: Layout.titleSpacing) {
                Text(text("账号"))
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)

                stage
                    .frame(maxWidth: .infinity, minHeight: stageHeight)
            }
            .padding(Layout.contentInset)

            Divider()
            actionBar
                .padding(.horizontal, Layout.contentInset)
                .padding(.vertical, Layout.footerInset)
        }
        .frame(width: Layout.sheetWidth)
        .accessibilityAnnouncement(model.statusAnnouncement, trigger: model.statusAnnouncement)
        .alert(
            text("移除本机登录状态？"),
            isPresented: removingCredentials,
            presenting: removal
        ) { confirmation in
            Button(confirmation.actionTitle, role: .destructive) {
                confirmRemoval(confirmation)
            }
            Button(text("取消"), role: .cancel) {}
        } message: { _ in
            Text(text("这台 Mac 上保存的登录信息将被移除。下次使用账号时需重新扫码。"))
        }
        .task {
            model.restoreIfNeeded()
            await model.waitForCurrentTask()
        }
        .onChange(of: model.state) { _, _ in removal = nil }
        .onDisappear {
            model.cancelPresentedLoginWork()
        }
    }

    private var stageHeight: CGFloat {
        if case .signedIn = model.state { return Layout.signedInStageHeight }
        return Layout.stageHeight
    }

    @ViewBuilder private var stage: some View {
        switch model.state {
        case .signedOut:
            status(
                "qrcode.viewfinder",
                tone: .accent,
                detail: text("用哔哩哔哩 App 扫码，访问你的收藏和观看记录。")
            )
        case .restoring, .requestingQRCode, .finalizing, .signingOut:
            progress
        case .awaitingScan:
            scanStage
        case .awaitingConfirmation:
            status(
                "iphone.gen3",
                tone: .accent,
                detail: text("已扫码。在手机上的哔哩哔哩 App 中点「确认登录」。")
            )
        case .signedIn:
            status(
                "person.crop.circle.badge.checkmark",
                tone: .accent,
                title: model.accountPresentationState.displayName,
                detail: text("登录凭据仅保存在这台 Mac 的钥匙串中。")
            )
        case .expired:
            status("clock.badge.exclamationmark", tone: .notice)
        case .failed(let failure):
            status(
                "exclamationmark.circle",
                tone: .notice,
                detail: model.failureDetail(for: failure)
            )
        }
    }

    private var scanStage: some View {
        VStack(spacing: Layout.statusSpacing) {
            if let image = model.qrCodeImage {
                Image(
                    image,
                    scale: 1,
                    orientation: .up,
                    label: Text(text("哔哩哔哩登录二维码"))
                )
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .frame(width: Layout.codeSize, height: Layout.codeSize)
                // 亮暗外观都保留二维码四周的白色空白，手机取景时可以分辨码的边界。
                .padding(Layout.codeQuietZone)
                .background(.white, in: RoundedRectangle(cornerRadius: Layout.codeCornerRadius))
                .overlay {
                    RoundedRectangle(cornerRadius: Layout.codeCornerRadius)
                        .strokeBorder(.secondary.opacity(0.24))
                }
                .accessibilityHint(text("使用手机客户端扫描"))
            } else {
                ProgressView()
                    .revealsAfterLoadingDelay()
                    .frame(width: Layout.codeTileSize, height: Layout.codeTileSize)
            }

            statusText(
                title: model.statusTitle,
                detail: text("打开哔哩哔哩 App，用「扫一扫」扫描二维码。")
            )
        }
    }

    private var progress: some View {
        VStack(spacing: Layout.statusSpacing) {
            ProgressView()
                .controlSize(.large)
            statusText(
                title: model.statusTitle,
                detail: continuesAfterClosing
                    ? text("关闭后，此操作仍会在后台继续。") : nil
            )
        }
        .revealsAfterLoadingDelay()
    }

    private func status(
        _ symbol: String,
        tone: StatusTone,
        title: String? = nil,
        detail: String? = nil
    ) -> some View {
        VStack(spacing: Layout.statusSpacing) {
            Image(systemName: symbol)
                .font(.system(size: Layout.statusSymbolSize, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(tone == .accent ? Color.accentColor : .secondary)
                .accessibilityHidden(true)

            statusText(title: title ?? model.statusTitle, detail: detail)
        }
    }

    private func statusText(title: String, detail: String?) -> some View {
        VStack(spacing: Layout.detailSpacing) {
            Text(title)
                .font(.title3.weight(.semibold))
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .multilineTextAlignment(.center)
    }

    private var actionBar: some View {
        HStack(spacing: Layout.actionSpacing) {
            if model.canClearLocalCredentials {
                removalButton(clearsUnverifiedCredentials: true)
            } else if case .signedIn = model.state {
                removalButton(clearsUnverifiedCredentials: false)
            }

            Spacer(minLength: 0)
            Button(text(closingCancelsLogin ? "取消登录" : "关闭"), role: .cancel) {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            primaryAction
        }
    }

    @ViewBuilder private var primaryAction: some View {
        switch model.state {
        case .signedOut:
            Button(text("显示登录二维码"), action: model.startLogin)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        case .failed where !model.canClearLocalCredentials && !model.canCancelFailure:
            // 退出重试会移除本机凭据，必须明确选择，按 Return 不能触发。
            Button(model.retryButtonTitle, role: .destructive, action: model.retry)
        case .expired, .failed:
            Button(model.retryButtonTitle, action: model.retry)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        case .restoring, .requestingQRCode, .awaitingScan, .awaitingConfirmation,
            .finalizing, .signedIn, .signingOut:
            EmptyView()
        }
    }

    private func removalButton(clearsUnverifiedCredentials: Bool) -> some View {
        let confirmation = CredentialRemoval(
            state: model.state,
            scope: model.sessionScope,
            clearsUnverifiedCredentials: clearsUnverifiedCredentials
        )
        return Button(confirmation.actionTitle, role: .destructive) {
            removal = confirmation
        }
    }

    private var removingCredentials: Binding<Bool> {
        Binding(
            get: { removal != nil },
            set: { if !$0 { removal = nil } }
        )
    }

    private func confirmRemoval(_ confirmation: CredentialRemoval) {
        // 确认框打开期间其他窗口可能换号；保留发起确认时的会话，防止清除另一账号。
        guard model.state == confirmation.state, model.sessionScope == confirmation.scope else {
            return
        }
        if confirmation.clearsUnverifiedCredentials {
            model.clearLocalCredentials()
        } else {
            model.logout()
        }
    }

    private var closingCancelsLogin: Bool {
        switch model.state {
        case .requestingQRCode, .awaitingScan, .awaitingConfirmation: true
        case .failed: model.canCancelFailure
        default: false
        }
    }

    private var continuesAfterClosing: Bool {
        switch model.state {
        case .restoring, .finalizing, .signingOut: true
        default: false
        }
    }

    private func text(_ key: String.LocalizationValue) -> String {
        AuthFeatureStrings.localized(key)
    }
}

private enum StatusTone {
    case accent
    case notice
}

/// 本机凭据删除的发起状态和会话，只在等待用户确认时持有。
private struct CredentialRemoval {
    let state: AuthenticationState
    let scope: AccountSessionScope
    let clearsUnverifiedCredentials: Bool

    var actionTitle: String {
        clearsUnverifiedCredentials
            ? AuthFeatureStrings.localized("清除本机登录状态")
            : AuthFeatureStrings.localized("退出登录")
    }
}

/// 账号窗口共用的边距与状态区高度，让扫码和确认使用同一窗口尺寸。
private enum Layout {
    static let sheetWidth: CGFloat = 448
    static let stageHeight: CGFloat = 328
    static let signedInStageHeight: CGFloat = 180
    static let contentInset: CGFloat = 24
    static let footerInset: CGFloat = 14
    static let titleSpacing: CGFloat = 8
    static let actionSpacing: CGFloat = 10
    static let statusSpacing: CGFloat = 16
    static let detailSpacing: CGFloat = 6
    static let statusSymbolSize: CGFloat = 44
    static let codeSize: CGFloat = 192
    static let codeQuietZone: CGFloat = 20
    static let codeCornerRadius: CGFloat = 12
    static let codeTileSize = codeSize + 2 * codeQuietZone
}
