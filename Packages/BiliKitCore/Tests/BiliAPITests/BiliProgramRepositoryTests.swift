import BiliApplication
import BiliModels
import BiliNetworking
import Foundation
import Testing

@testable import BiliAPI

/// 固定资料库反查、原生节目播放和服务端观看权限的契约。
struct BiliProgramRepositoryTests {
    private let episode = ProgramEpisode(
        id: 16_559,
        aid: 6_469_663,
        bvid: "BV1Ns411b7Eb",
        cid: 10_522_483,
        title: "第一集",
        durationSeconds: 1_420,
        badge: nil,
        shortTitle: "1"
    )

    @Test(arguments: [
        (
            #""//i0.hdslb.com/bfs/archive/episode.jpg""#,
            "https://i0.hdslb.com/bfs/archive/episode.jpg"
        ),
        (#""https://example.com/bfs/episode.jpg""#, nil),
        ("[]", nil)
    ])
    func episodeSurvivesWithoutATrustedStill(coverJSON: String, expected: String?) throws {
        let data = Data(#"{"id":16559,"title":"1","cover":\#(coverJSON)}"#.utf8)
        let episode = try #require(
            JSONDecoder().decode(ProgramEpisodePayload.self, from: data).model()
        )
        #expect(episode.id == 16_559)
        #expect(episode.coverURL?.absoluteString == expected)
    }

    @Test
    func archiveUsesOnlyTheOfficialEpisodeAndChecksItsCID() async throws {
        let archive = jsonResponse(
            #"{"code":0,"data":{"aid":6469663,"bvid":"BV1Ns411b7Eb","cid":10522483,"redirect_url":"https://www.bilibili.com/bangumi/play/ep16559?theme=movie"}}"#
        )
        let season = jsonResponse(
            #"{"code":0,"result":{"season_id":919,"type":1,"title":"测试作品","episodes":[{"id":16559,"aid":6469663,"bvid":"BV1Ns411b7Eb","cid":10522483,"title":"1","long_title":"第一集","duration":1420000}],"section":[{"episodes":[{"id":16558,"title":"预告"}]}]}}"#
        )
        let untrustedArchive = jsonResponse(
            #"{"code":0,"data":{"aid":6469663,"bvid":"BV1Ns411b7Eb","cid":10522483,"redirect_url":"https://www.bilibili.com.example.invalid/bangumi/play/ep16559"}}"#
        )
        let transport = StubTransport(
            responses: [archive, season, archive, untrustedArchive],
            answersWBINavOnce: true
        )
        let repository = BiliProgramRepository(client: BiliAPIClient(transport: transport))

        let selection = try await repository.resolve(
            .archive(bvid: "BV1Ns411b7Eb", cid: 10_522_483)
        )
        #expect(selection.episodeID == episode.id)
        #expect(selection.season.episodes == [episode])

        await #expect(throws: ContentApplicationError.invalidResponse) {
            try await repository.resolve(.archive(bvid: "BV1Ns411b7Eb", cid: 10_522_484))
        }
        await #expect(throws: ContentApplicationError.contentUnavailable) {
            try await repository.resolve(.archive(bvid: "BV1Ns411b7Eb", cid: 10_522_483))
        }
        let requests = transport.businessRequests()
        #expect(
            requests.map(\.url.path) == [
                BiliAccountReadPath.videoDetail, BiliAccountReadPath.programSeason,
                BiliAccountReadPath.videoDetail, BiliAccountReadPath.videoDetail
            ]
        )
        #expect(
            requests.first { $0.url.path == BiliAccountReadPath.programSeason }?.headers["Referer"]
                == "https://www.bilibili.com/bangumi/play/ep16559"
        )
    }

    @Test(arguments: [false, true])
    func wholeEpisodeUsesDASHAndOnlyAdoptsAuthenticatedProgress(authenticated: Bool) async throws {
        let ugc = try semanticAudioResponse(audioPath: "original.m4s")
        let ugcJSON = try #require(JSONSerialization.jsonObject(with: ugc.body) as? [String: Any])
        var video = try #require(ugcJSON["data"] as? [String: Any])
        video["is_drm"] = false
        video["is_preview"] = 0
        video["error_code"] = 0
        let transport = StubTransport(
            responses: [
                try streamResponse(playDetail: "PLAY_WHOLE", video: video),
                try streamResponse(playDetail: "PLAY_WHOLE", video: video, cid: 10_522_484)
            ]
        )
        let client = BiliAPIClient(
            transport: transport,
            requestAuthorizer: authenticated ? StubAuthorizer(.authorize) : nil
        )
        let repository = BiliProgramRepository(client: client)

        let playback = try await repository.playback(for: episode, seasonID: 919)
        let manifest = try #require(playback.dashManifest)
        #expect(manifest.videoRepresentations.count == 1)
        #expect(manifest.audioTracks.map(\.role) == [.original])
        #expect(playback.mediaHeaders["Referer"] == "https://www.bilibili.com/bangumi/play/ep16559")
        #expect(playback.mediaHeaders["Cookie"] == nil)
        #expect(!playback.isProgramPreview)
        #expect(
            playback.resumeMetadata
                == (authenticated
                    ? PlaybackResumeMetadata(
                        lastPlayedCID: 10_522_483,
                        positionMilliseconds: 46_250
                    )
                    : nil)
        )
        await #expect(throws: ContentApplicationError.invalidResponse) {
            try await repository.playback(for: episode, seasonID: 919)
        }
        let requests = transport.capturedRequests()
        #expect(
            requests.map(\.url.path)
                == Array(repeating: BiliAccountReadPath.programPlayURL, count: 2)
        )
        let request = try #require(requests.first)
        let query = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems
        #expect(query?.contains(URLQueryItem(name: "ep_id", value: "16559")) == true)
        #expect(query?.contains(URLQueryItem(name: "cid", value: "10522483")) == true)
    }

    @Test
    func onlyUsesAnAuthorizedIndependentPreviewWithASafeCDN() async throws {
        let previewMedia: [String: Any] = [
            "is_drm": false, "is_preview": 1, "error_code": -10_403, "status": 13,
            "timelength": 6_985_856, "format": "mp4",
            "durl": [
                [
                    "length": 360_109, "size": 45_700_536,
                    "url": "https://clip.fixture.bilivideo.com/preview.mp4"
                ]
            ]
        ]
        let drmMedia = previewMedia.merging(["drm_tech_type": 2]) { _, new in new }
        let fullLengthMedia = previewMedia.merging(["timelength": 360_109]) { _, new in new }
        let untrustedMedia = previewMedia.merging([
            "durl": [
                [
                    "length": 360_109, "size": 45_700_536,
                    "url": "https://media.example.invalid/preview.mp4"
                ]
            ]
        ]) { _, new in new }
        let transport = StubTransport(responses: [
            try streamResponse(playDetail: "PLAY_PREVIEW", video: previewMedia),
            try streamResponse(playDetail: "PLAY_PREVIEW", video: drmMedia),
            try streamResponse(playDetail: "PLAY_PREVIEW", video: fullLengthMedia),
            try streamResponse(playDetail: "PLAY_PREVIEW", video: untrustedMedia)
        ])
        let repository = BiliProgramRepository(
            client: BiliAPIClient(
                transport: transport,
                requestAuthorizer: StubAuthorizer(.authorize)
            )
        )

        let playback = try await repository.playback(for: episode, seasonID: 919)
        #expect(playback.isProgramPreview)
        #expect(playback.resumeMetadata == nil)
        guard case .progressive(let source) = playback.media else {
            Issue.record("预览应使用服务端下发的独立 MP4")
            return
        }
        #expect(source.durationMilliseconds == 360_109)
        #expect(source.primaryURL.host == "clip.fixture.bilivideo.com")
        await #expect(throws: ProgramPlaybackError.drmUnsupported) {
            try await repository.playback(for: episode, seasonID: 919)
        }
        await #expect(throws: ProgramPlaybackError.previewUnavailable) {
            try await repository.playback(for: episode, seasonID: 919)
        }
        await #expect(throws: ProgramPlaybackError.previewUnavailable) {
            try await repository.playback(for: episode, seasonID: 919)
        }
    }

    private func streamResponse(
        playDetail: String,
        video: [String: Any],
        cid: Int = 10_522_483
    ) throws -> HTTPResponse {
        let business: [String: Any] = [
            "episode_info": ["ep_id": 16_559, "aid": 6_469_663, "bvid": "BV1Ns411b7Eb", "cid": cid],
            "season_info": ["season_id": 919],
            "user_status": [
                "watch_progress": ["current_watch_progress": 46_250, "last_ep_id": 16_558]
            ]
        ]
        let result: [String: Any] = [
            "play_check": ["play_detail": playDetail],
            "video_info": video,
            "play_view_business_info": business
        ]
        return HTTPResponse(
            statusCode: 200,
            headers: ["Content-Type": "application/json"],
            body: try JSONSerialization.data(withJSONObject: ["code": 0, "result": result])
        )
    }
}
