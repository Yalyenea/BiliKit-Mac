@preconcurrency import AVFoundation
import BiliApplication
import BiliModels
import BiliNetworking
import Foundation
import Testing

@testable import BiliPlayback

extension AVPlayerEngineSuites {
    /// 固定原生字幕接入契约：字幕 reset 跨 A→B→A 的 load 串行且旧 generation 被拒，
    /// 不可用的字幕目录或不配合的 repository 都退回只含媒体的 master playlist；
    /// 可用目录按来源写出 rendition 的语言、特征与各界面语言的显示名。
    @Suite(.serialized, .timeLimit(.minutes(2)))
    struct AVPlayerEngineSubtitleTests {
        @Test(arguments: [false, true])
        @MainActor
        func remembersNativeMenuSubtitleWhenReenabled(refreshesSource: Bool) async throws {
            let fixture = try makeFourSecondMedia(host: "subtitle-selection.fixture.bilivideo.com")
            let repository = FixtureSubtitleRepository(
                catalog: .tracks([
                    SubtitleTrack(
                        id: "zh",
                        languageCode: "zh-CN",
                        displayName: "Fixture Chinese",
                        kind: .standard
                    ),
                    SubtitleTrack(
                        id: "en",
                        languageCode: "en",
                        displayName: "Fixture English",
                        kind: .standard
                    )
                ])
            )
            let engine = makeFixtureEngine(
                bridge: makeFixtureBridge(FixtureRangeTransport(media: fixture.media)),
                subtitleRepository: repository
            )
            engine.player.isMuted = true
            defer { engine.stop() }
            let identity = PlaybackItemIdentity(bvid: "BV1SubtitleSelection", cid: 306)
            let intent = PlaybackLoadIntent()
            let playback = VideoPlayback(
                media: .dash(
                    PlaybackManifest(
                        videoRepresentations: [fixture.video],
                        audioTracks: [.original(representations: [fixture.audio])]
                    )
                ),
                mediaHeaders: [:]
            )
            try await engine.load(
                playback,
                identity: identity,
                intent: intent,
                startPositionSeconds: nil
            )
            let item = try #require(engine.player.currentItem)
            let group = try #require(try await item.asset.loadMediaSelectionGroup(for: .legible))
            try await waitForAppliedMediaSelection {
                let enabled =
                    switch await engine.toggleNativeSubtitles() {
                    case .enabled: true
                    default: false
                    }
                try #require(enabled)
            } where: {
                $0 === item && $0.currentMediaSelection.selectedMediaOption(in: group) != nil
            }
            let initialChoice = try #require(
                item.currentMediaSelection.selectedMediaOption(in: group)
            )
            let menuChoice = try #require(
                group.options.first { option in
                    let language = option.extendedLanguageTag?.lowercased()
                    return option != initialChoice && (language == "zh-cn" || language == "en")
                }
            )
            // 系统菜单写 AVPlayerItem；分别等两次通知，保证验证关闭前实际选中的轨。
            try await waitForAppliedMediaSelection {
                item.select(menuChoice, in: group)
            } where: {
                $0 === item && $0.currentMediaSelection.selectedMediaOption(in: group) == menuChoice
            }
            try await waitForAppliedMediaSelection {
                item.select(nil, in: group)
            } where: {
                $0 === item && $0.currentMediaSelection.selectedMediaOption(in: group) == nil
            }

            if refreshesSource {
                try await engine.refreshSource(playback, identity: identity, intent: intent)
            }
            let currentItem = try #require(engine.player.currentItem)
            let currentGroup = try #require(
                try await currentItem.asset.loadMediaSelectionGroup(for: .legible)
            )
            #expect(currentItem.currentMediaSelection.selectedMediaOption(in: currentGroup) == nil)
            try await waitForAppliedMediaSelection {
                let result = await engine.toggleNativeSubtitles()
                #expect(result == .enabled(label: menuChoice.displayName))
            } where: {
                $0 === currentItem
                    && $0.currentMediaSelection.selectedMediaOption(in: currentGroup) != nil
            }
            #expect(
                currentItem.currentMediaSelection.selectedMediaOption(in: currentGroup)?
                    .extendedLanguageTag
                    == menuChoice.extendedLanguageTag
            )
        }

        @Test
        @MainActor
        func onlyAnInstalledItemCanReportThatItHasNoSubtitleTracks() async throws {
            let fixture = try makeSimpleMedia(host: "subtitle-no-tracks.fixture.bilivideo.com")
            let engine = makeFixtureEngine(
                bridge: makeFixtureBridge(FixtureRangeTransport(media: fixture.media))
            )
            defer { engine.stop() }
            #expect(await engine.toggleNativeSubtitles() == .superseded)

            try await engine.load(
                PlaybackRequest(
                    media: .dash(
                        PlaybackManifest(
                            videoRepresentations: [fixture.video],
                            audioTracks: [.original(representations: [fixture.audio])]
                        )
                    )
                ),
                identity: PlaybackItemIdentity(bvid: "BV1SubtitleNoTracks", cid: 307)
            )
            #expect(await engine.toggleNativeSubtitles() == .noTracks)
        }

        @Test
        @MainActor
        func engineSerializesSubtitleResetAcrossABALoads() async throws {
            let fixture = try makeSimpleMedia(host: "native-subtitle.fixture.bilivideo.com")
            let subtitleRepository = FixtureSubtitleRepository(
                catalog: .tracks([
                    SubtitleTrack(
                        id: "standard-zh",
                        languageCode: "zh",
                        displayName: "中文",
                        kind: .standard
                    )
                ]),
                holdsReset: true
            )
            let engine = makeFixtureEngine(
                bridge: makeFixtureBridge(FixtureRangeTransport(media: fixture.media)),
                subtitleRepository: subtitleRepository
            )
            engine.player.isMuted = true
            let request = PlaybackRequest(
                media: .dash(
                    PlaybackManifest(
                        videoRepresentations: [fixture.video],
                        audioTracks: [
                            .original(representations: [fixture.audio])
                        ]
                    )
                )
            )
            let firstA = PlaybackItemIdentity(bvid: "BV1NativeA", cid: 101)
            let itemB = PlaybackItemIdentity(bvid: "BV1NativeB", cid: 202)

            try await engine.load(request, identity: firstA)

            let blockedBLoad = Task {
                try await engine.load(request, identity: itemB)
            }
            await subtitleRepository.waitForResetCalls(1)
            let replacementALoad = Task {
                try await engine.load(request, identity: firstA)
            }
            #expect(await subtitleRepository.trackRequests == [firstA])

            await subtitleRepository.releaseReset()
            // 旧 reset 返回后，较新的 A generation 必须拒绝 B。
            await #expect(throws: CancellationError.self) {
                try await blockedBLoad.value
            }
            try await replacementALoad.value
            #expect(await subtitleRepository.trackRequests == [firstA, firstA])

            let stoppedBLoad = Task {
                try await engine.load(request, identity: itemB)
            }
            await subtitleRepository.waitForResetCalls(2)
            engine.stop()
            await subtitleRepository.releaseReset()
            // stop 在字幕准备前让排队中的 load 失效。
            await #expect(throws: CancellationError.self) {
                try await stoppedBLoad.value
            }
            #expect(await subtitleRepository.trackRequests == [firstA, firstA])
            #expect(await subtitleRepository.resetCalls == [firstA, firstA])
            #expect(engine.player.currentItem == nil)
        }

        @Test(arguments: UnusableNativeSubtitleCatalog.allCases)
        func unusableSubtitleCatalogFallsBackToMediaOnly(
            _ catalog: UnusableNativeSubtitleCatalog
        ) async throws {
            let fixture = try makeSimpleMedia(host: "media-only.fixture.bilivideo.com")
            let bridge = makeFixtureBridge(
                FixtureRangeTransport(
                    media: fixture.media
                )
            )

            let prepared = try await bridge.prepare(
                videos: [fixture.video],
                audioTracks: [makeSelectedAudioTrack(representation: fixture.audio)],
                headers: [:],
                subtitleSource: NativeSubtitleSource(
                    useCase: SubtitleUseCase(
                        repository: catalog.repository,
                        reportAuthenticationInvalidation: {}
                    ),
                    identity: PlaybackItemIdentity(bvid: "BV1MediaOnly", cid: 303)
                )
            )
            defer { prepared.stop() }
            let master = try await fetchText(prepared.url)
            let localizedNames = try await localizedRenditionNames(
                besideMaster: prepared.url
            )

            #expect(master.contains("#EXT-X-STREAM-INF:"))
            #expect(!master.contains("TYPE=SUBTITLES"))
            #expect(localizedNames["原声"]?["en"] == "Original audio")
        }

        @Test
        func subtitleRenditionsCarrySourceCharacteristicsAndLocalizedNames() async throws {
            let fixture = try makeSimpleMedia(host: "subtitle-names.fixture.bilivideo.com")
            let bridge = makeFixtureBridge(FixtureRangeTransport(media: fixture.media))
            let repository = FixtureSubtitleRepository(
                catalog: .tracks([
                    SubtitleTrack(
                        id: "standard-zh",
                        languageCode: "zh-CN",
                        displayName: "中文（简体）",
                        kind: .standard
                    ),
                    SubtitleTrack(
                        id: "transcription-zh",
                        languageCode: "ai-zh",
                        displayName: "中文",
                        kind: .automaticTranscription
                    ),
                    SubtitleTrack(
                        id: "translation-en",
                        languageCode: "ai-en",
                        displayName: "English",
                        kind: .automaticTranslation
                    )
                ])
            )

            let prepared = try await bridge.prepare(
                videos: [fixture.video],
                audioTracks: [makeSelectedAudioTrack(representation: fixture.audio)],
                headers: [:],
                subtitleSource: NativeSubtitleSource(
                    useCase: SubtitleUseCase(
                        repository: repository,
                        reportAuthenticationInvalidation: {}
                    ),
                    identity: PlaybackItemIdentity(bvid: "BV1SubtitleNames", cid: 304)
                )
            )
            defer { prepared.stop() }
            let master = try await fetchText(prepared.url)
            let localizedNames = try await localizedRenditionNames(
                besideMaster: prepared.url
            )

            #expect(master.contains(#"NAME="中文（简体）",LANGUAGE="zh-cn",DEFAULT=NO"#))
            #expect(
                master.contains(
                    #"NAME="中文（AI）",LANGUAGE="zh",CHARACTERISTICS="public.machine-generated",DEFAULT=NO"#
                )
            )
            #expect(
                master.contains(
                    #"NAME="English（AI）",LANGUAGE="en",CHARACTERISTICS="public.machine-generated,public.translation",DEFAULT=NO"#
                )
            )
            #expect(localizedNames["中文（简体）"] == nil)
            #expect(
                localizedNames["中文（AI）"] == [
                    "en": "Chinese", "ja": "中国語", "zh": "中文",
                    "zh-Hans": "中文", "zh-Hant": "中文"
                ]
            )
            #expect(
                localizedNames["English（AI）"] == [
                    "en": "English", "ja": "英語", "zh": "英语",
                    "zh-Hans": "英语", "zh-Hant": "英文"
                ]
            )
        }

        @Test
        func subtitleCatalogGraceDoesNotWaitForNoncooperativeRepository() async throws {
            let fixture = try makeSimpleMedia(host: "subtitle-timeout.fixture.bilivideo.com")
            let repository = FixtureSubtitleRepository(
                catalog: .heldUntilReleased([
                    SubtitleTrack(
                        id: "late",
                        languageCode: "zh",
                        displayName: "中文",
                        kind: .standard
                    )
                ])
            )
            let bridge = makeFixtureBridge(FixtureRangeTransport(media: fixture.media))
            let source = NativeSubtitleSource(
                useCase: SubtitleUseCase(
                    repository: repository,
                    reportAuthenticationInvalidation: {}
                ),
                identity: PlaybackItemIdentity(
                    bvid: "BV1SubtitleTimeout",
                    cid: 305
                )
            )
            let prepareTask = Task {
                try await bridge.prepare(
                    videos: [fixture.video],
                    audioTracks: [makeSelectedAudioTrack(representation: fixture.audio)],
                    headers: [:],
                    subtitleSource: source
                )
            }
            await repository.waitForTrackRequests(1)
            let prepared = try await prepareTask.value
            defer { prepared.stop() }
            await repository.releaseTracks()

            let master = try await fetchText(prepared.url)
            #expect(!master.contains("TYPE=SUBTITLES"))
        }
    }
}

/// 两种不可用的原生字幕目录：拉取失败，或标签不安全／归一化后重名。
enum UnusableNativeSubtitleCatalog: CaseIterable, Sendable {
    case failing
    case unsafeLabels

    var repository: any SubtitleRepository {
        switch self {
        case .failing:
            FixtureSubtitleRepository(catalog: .failure)
        case .unsafeLabels:
            FixtureSubtitleRepository(
                catalog: .tracks([
                    SubtitleTrack(
                        id: "unsafe",
                        languageCode: "unknown",
                        displayName: "unsafe\\label",
                        kind: .unknown
                    ),
                    SubtitleTrack(
                        id: "authored-duplicate-label",
                        languageCode: "zh",
                        displayName: "中文（AI）",
                        kind: .standard
                    ),
                    SubtitleTrack(
                        id: "automatic-duplicate-label",
                        languageCode: "ai-zh",
                        displayName: "中文",
                        kind: .automaticTranscription
                    )
                ])
            )
        }
    }
}
