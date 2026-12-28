import BiliApplication
import BiliModels
import Observation

/// 动态页关注直播面板的单次读取。
///
/// 动态会话持有它，离开直播页、关闭未移交的面板、换号或关窗时取消并清空。
///
/// 请求由 LatestTask 隔离，关闭或重开后旧结果不得写回。只响应本面板发起的账户复核，不在后台读取名单。
@MainActor
@Observable
public final class FollowedLiveRoomsModel: AccountRevalidationParticipant {
    /// 仅在面板或直播页打开期间持有结果，加载失败和没有人开播分别呈现。
    enum State: Equatable {
        case closed
        case loading
        case loaded([FollowedLiveRoom])
        case failed(ContentApplicationError)
    }

    private var response = State.closed
    private var ended = Set<Int64>()

    var state: State {
        guard !ended.isEmpty, case .loaded(let rooms) = response else { return response }
        return .loaded(rooms.filter { !ended.contains($0.id) })
    }
    private(set) var revalidation = AccountRevalidationProgress()
    private let useCase: DynamicFeedUseCase
    private let request = LatestTask()

    init(useCase: DynamicFeedUseCase) {
        self.useCase = useCase
    }

    private var inSidebar = false
    var isPresented: Bool { !inSidebar && state != .closed }

    /// 从弹层进播放页时移交现有列表，不因工具栏消失再读一次。
    ///
    /// 由导航历史返回时才需要重新获取。
    func showSidebar() {
        inSidebar = true
        if state == .closed { load() }
    }

    func dismissPopover() {
        if !inSidebar { dismiss() }
    }

    /// 窗口在离开直播页时清空名单，收起右栏不影响正在播放的房间。
    public func leaveSidebar() {
        if inSidebar { dismiss() }
    }

    /// 播放器确认下播后，当前名单和迟到的同一轮结果都隐藏该房间，用户刷新时重新以接口为准。
    public func roomEnded(_ room: FollowedLiveRoom) {
        guard inSidebar else { return }
        ended.insert(room.id)
    }

    /// 只由已登录的动态页按钮、面板内刷新、历史返回和本次凭据复核调用。
    func load() {
        guard state != .loading, !revalidation.isAwaiting else { return }
        ended.removeAll()
        response = .loading
        request.replace { [weak self, useCase] isCurrent in
            guard isCurrent() else { return }
            do {
                let rooms = try await useCase.followedLiveRooms()
                guard let self, isCurrent() else { return }
                revalidation.loadSucceeded()
                response = .loaded(rooms)
            } catch is CancellationError {
                guard let self, isCurrent() else { return }
                dismiss()
            } catch {
                guard let self, isCurrent() else { return }
                let failure = error as? ContentApplicationError ?? .unavailable
                if LibraryAccountRevalidation.isCredentialFailure(failure) {
                    revalidation.request()
                }
                response = .failed(failure)
            }
        }
    }

    func dismiss() {
        request.cancel()
        revalidation.reset()
        inSidebar = false
        ended.removeAll()
        response = .closed
    }

    /// 仅凭据失效时递增；窗口按代次变化触发统一复核，关闭面板不会倒退代次。
    public var authenticationRevalidationGeneration: Int { revalidation.generation }

    public func authenticationRevalidationSucceeded() {
        if revalidation.concluded() { load() }
    }

    public func authenticationRevalidationFailed() {
        if revalidation.failed() { response = .failed(.authenticationUnavailable) }
    }

    public func authenticationRevalidationConfirmedSignedOut() {
        dismiss()
    }
}
