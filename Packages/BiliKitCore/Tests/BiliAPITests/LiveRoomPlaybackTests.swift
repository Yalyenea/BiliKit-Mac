import BiliModels
import BiliNetworking
import Foundation
import Testing

@testable import BiliAPI

/// 直播取流不带凭据，只能选择同一房间、当前获准的官方 HLS 线路。
struct LiveRoomPlaybackTests {
    @Test(arguments: [
        ("/live/show.m3u8", "?quality=80&sig=a%2Bb"),
        ("/live/show.m3u8?", "quality=80&sig=a%2Bb"),
        ("/live/show.m3u8?quality=80", "&sig=a%2Bb"),
        ("/live/show.m3u8?quality=80&", "sig=a%2Bb"),
        ("/live/show.m3u8?quality=80&sig=a%2Bb", "")
    ])
    func publicPlaybackDoesNotCarryCredentialsOrChangeSignedMediaParameters(
        base: String,
        extra: String
    ) async throws {
        let transport = StubTransport(responses: [response(base: base, extra: extra)])
        let client = BiliAPIClient(
            transport: transport,
            requestAuthorizer: StubAuthorizer(),
            deviceCookies: StubDeviceCookies()
        )
        let result = try await client.liveRoomPlayback(roomID: 8)
        let request = try #require(transport.capturedRequests().first)
        #expect(request.url.host == "api.live.bilibili.com")
        #expect(request.url.path == "/xlive/web-room/v2/index/getRoomPlayInfo")
        #expect(queryFields(request)["room_id"] == "8")
        #expect(request.headers["Cookie"] == nil)
        #expect(request.headers["Authorization"] == nil)
        guard case .streams(let streams) = result, let stream = streams.first else {
            Issue.record("公开直播缺少 HLS 线路")
            return
        }
        #expect(
            stream.playlist.absoluteString
                == "https://edge.bilivideo.com/live/show.m3u8?quality=80&sig=a%2Bb"
        )
        #expect(streams.map(\.playlist.host) == ["edge.bilivideo.com", "second.bilivideo.cn"])
        #expect(!String(reflecting: result).contains("sig="))
    }

    @Test(arguments: [
        (0, false, "http_hls", LiveRoomPlayback.ended),
        (2, false, "http_hls", .ended),
        (1, true, "http_hls", .restricted),
        (1, false, "http_stream", .unsupported)
    ])
    func onlyActiveOpenHLSRoomsCanPlay(
        status: Int,
        locked: Bool,
        name: String,
        expected: LiveRoomPlayback
    ) async throws {
        let transport = StubTransport(responses: [
            response(status: status, locked: locked, protocolName: name)
        ])
        let client = BiliAPIClient(transport: transport)
        #expect(try await client.liveRoomPlayback(roomID: 800) == expected)
    }

    @Test
    func wrongRoomAndUntrustedCDNAreNotPlayable() async throws {
        let transport = StubTransport(responses: [
            response(), response(hosts: ["https://edge.bilivideo.com.test"])
        ])
        let client = BiliAPIClient(transport: transport)
        await #expect(throws: BiliAPIError.decodingFailed) {
            try await client.liveRoomPlayback(roomID: 99)
        }
        #expect(try await client.liveRoomPlayback(roomID: 8) == .unsupported)
    }

    private func response(
        status: Int = 1,
        locked: Bool = false,
        protocolName: String = "http_hls",
        hosts: [String] = [
            "https://edge.bilivideo.com", "https://edge.bilivideo.com",
            "https://second.bilivideo.cn/"
        ],
        base: String = "/live/show.m3u8",
        extra: String = "?quality=80&sig=a%2Bb"
    ) -> HTTPResponse {
        let endpoints = hosts.map { host in
            #"{"host":"\#(host)","extra":"\#(extra)"}"#
        }.joined(separator: ",")
        return jsonResponse(
            """
            {"code":0,"data":{"room_id":800,"short_id":8,"live_status":\(status),
            "is_locked":\(locked),"is_hidden":false,"encrypted":false,
            "playurl_info":{"playurl":{"stream":[{"protocol_name":"\(protocolName)","format":[
            {"format_name":"ts","codec":[{"codec_name":"avc","base_url":"\(base)","url_info":[
            {"host":"https://not.example","extra":"?x=1"},\(endpoints)
            ]}]}]}]}}}}
            """
        )
    }
}
