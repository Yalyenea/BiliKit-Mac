import BiliApplication
import Testing

@testable import BiliAuthFeature

/// 账号 sheet 进入落定的状态时通告它的标题，失败连同原因；进度态不通告。
struct AuthenticationStatusTextTests {
    @Test(arguments: [
        AuthenticationState.restoring, .requestingQRCode, .finalizing, .signingOut
    ])
    func progressStatesAreNotAnnounced(_ state: AuthenticationState) {
        #expect(AuthenticationStatusText.announcement(for: state, operation: .login) == nil)
    }

    @Test(arguments: [
        AuthenticationState.signedOut, .awaitingScan, .awaitingConfirmation, .signedIn(nil),
        .expired
    ])
    func settledStatesAnnounceTheirTitle(_ state: AuthenticationState) {
        #expect(
            AuthenticationStatusText.announcement(for: state, operation: .login)
                == AuthenticationStatusText.title(for: state, operation: .login)
        )
    }

    @Test
    func failureAnnouncementCarriesTheReason() throws {
        let announcement = try #require(
            AuthenticationStatusText.announcement(for: .failed(.network), operation: .login)
        )
        let reason = AuthenticationStatusText.detail(for: .network, operation: .login)
        #expect(announcement.contains(reason))
        #expect(announcement != reason)
    }
}
