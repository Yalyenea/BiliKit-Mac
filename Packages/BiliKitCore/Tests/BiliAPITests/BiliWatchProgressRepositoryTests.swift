import BiliAPI
import BiliApplication
import BiliNetworking
import Foundation
import Testing

/// 固定观看进度心跳契约：投稿和正片都签 WBI，正片携带对应剧集身份，授权前不自带 Cookie 与 Origin。
///
/// 自然播完用 -1 哨兵，没有历史写授权器时不取 key 也不发请求，远端失败映射为 `WatchProgressError`。
@Suite(.timeLimit(.minutes(1)))
struct BiliWatchProgressRepositoryTests {
    @Test(arguments: [false, true])
    func buildsOnlyCurrentWBIHeartbeatContract(isPGC: Bool) async throws {
        let transport = try heartbeatTransport()
        let authorizer = StubAuthorizer()
        let client = BiliAPIClient(
            transport: transport,
            historyWriteAuthorizer: authorizer,
            timestampProvider: { 1_777_777_777 }
        )

        let pgc =
            isPGC
            ? WatchProgressPGCIdentity(seasonID: 45, episodeID: 67, seasonType: 2)
            : nil
        try await client.reportWatchProgress(try report(event: .paused, pgc: pgc))

        let request = try #require(await authorizer.capturedRequests().last)
        let components = try #require(
            URLComponents(url: request.url, resolvingAgainstBaseURL: false)
        )
        #expect(components.scheme == "https")
        #expect(components.host == "api.bilibili.com")
        #expect(components.path == "/x/click-interface/web/heartbeat")
        let query = queryFields(request)
        #expect(
            Set(query.keys) == [
                "w_start_ts", "w_aid", "w_dt", "w_realtime", "w_played_time",
                "w_real_played_time", "w_video_duration",
                "w_last_play_progress_time", "web_location", "wts", "w_rid"
            ]
        )
        #expect(query["w_start_ts"] == "1777777700")
        #expect(query["w_aid"] == "11")
        #expect(query["w_dt"] == "2")
        #expect(query["w_realtime"] == "20")
        #expect(query["w_played_time"] == "18")
        #expect(query["w_real_played_time"] == "17")
        #expect(query["w_video_duration"] == "120")
        #expect(query["w_last_play_progress_time"] == "18")
        #expect(query["web_location"] == "1315873")
        #expect(query["wts"] == "1777777777")
        #expect(query["w_rid"]?.count == 32)
        #expect(request.method == .post)
        #expect(request.headers["Content-Type"] == "application/x-www-form-urlencoded")
        let referer =
            isPGC
            ? "https://www.bilibili.com/bangumi/play/ep67"
            : "https://www.bilibili.com/video/BV1FIXTURE/"
        #expect(request.headers["Referer"] == referer)
        #expect(request.headers["Origin"] == nil)
        #expect(request.headers["Cookie"] == nil)
        let fields = formFields(request)
        var expectedFields: Set<String> = [
            "start_ts", "aid", "cid", "type", "sub_type", "dt", "play_type",
            "realtime", "played_time", "real_played_time", "refer_url",
            "video_duration", "last_play_progress_time", "max_play_progress_time",
            "outer", "mobi_app", "device", "platform", "session"
        ]
        if isPGC {
            expectedFields.formUnion(["sid", "epid"])
            #expect(fields["sid"] == "45")
            #expect(fields["epid"] == "67")
        }
        #expect(Set(fields.keys) == expectedFields)
        #expect(fields["type"] == (isPGC ? "4" : "3"))
        #expect(fields["sub_type"] == (isPGC ? "2" : "0"))
        #expect(fields["aid"] == "11")
        #expect(fields["cid"] == "22")
        #expect(fields["play_type"] == "2")
        #expect(fields["max_play_progress_time"] == "33")
        #expect(fields["refer_url"] == request.headers["Referer"])
        #expect(transport.businessRequests().count == 1)
    }

    @Test
    func naturalCompletionUsesFinishedSentinel() async throws {
        let authorizer = StubAuthorizer()
        let client = BiliAPIClient(
            transport: try heartbeatTransport(),
            historyWriteAuthorizer: authorizer,
            timestampProvider: { 1_777_777_777 }
        )

        try await client.reportWatchProgress(
            try report(event: .ended, completed: true)
        )

        let request = try #require(await authorizer.capturedRequests().last)
        #expect(formFields(request)["played_time"] == "-1")
        #expect(queryFields(request)["w_played_time"] == "-1")
    }

    @Test
    func missingAuthorizerDoesNotFetchWBIOrTouchTransport() async throws {
        let transport = StubTransport(responses: [])
        let client = BiliAPIClient(transport: transport)

        await #expect(throws: BiliAPIError.authorizationRequired) {
            try await client.reportWatchProgress(try report(event: .started))
        }
        #expect(transport.capturedRequests().isEmpty)
    }

    @Test(arguments: [
        (403, 0, WatchProgressError.requestRestricted),
        (412, 0, .requestRestricted),
        (200, -352, .requestRestricted),
        (200, -101, .authenticationInvalid),
        (200, -111, .authenticationInvalid),
        (200, -500, .serviceRejected(code: -500)),
        (500, 0, .unavailable)
    ])
    func mapsHeartbeatFailure(
        status: Int,
        code: Int,
        expected: WatchProgressError
    ) async throws {
        let repository = BiliWatchProgressRepository(
            client: BiliAPIClient(
                transport: try heartbeatTransport(status: status, code: code),
                historyWriteAuthorizer: StubAuthorizer(),
                timestampProvider: { 1_777_777_777 }
            )
        )

        await #expect(throws: expected) {
            try await repository.report(try report(event: .periodic))
        }
    }

    private func heartbeatTransport(
        status: Int = 200,
        code: Int = 0
    ) throws -> StubTransport {
        StubTransport(
            responses: [
                jsonResponse("{\"code\":\(code),\"message\":\"fixture\"}", statusCode: status)
            ],
            answersWBINavOnce: true
        )
    }

    private func report(
        event: WatchProgressEvent,
        completed: Bool = false,
        pgc: WatchProgressPGCIdentity? = nil
    ) throws -> WatchProgressReport {
        let identity = PlaybackItemIdentity(bvid: "BV1FIXTURE", cid: 22)
        let target = try #require(
            WatchProgressTarget(
                aid: 11,
                identity: identity,
                loadIntent: PlaybackLoadIntent(),
                pgc: pgc
            )
        )
        return try #require(
            WatchProgressReport(
                target: target,
                event: event,
                sessionStartTimestamp: 1_777_777_700,
                sessionID: "0123456789abcdef0123456789abcdef",
                generation: 1,
                sequence: 1,
                positionSeconds: 18,
                maximumPositionSeconds: 33,
                durationSeconds: 120,
                elapsedSeconds: 20,
                playedSeconds: 17,
                completed: completed
            )
        )
    }
}
