import BiliApplication
import BiliModels
import Foundation

/// 节目 Web 取流的 `result`，先检查服务端观看权限再读取 `video_info` 的媒体。
///
/// 只有明确允许的正片或提供独立媒体的试看才进入共用的 DASH／MP4 映射。
struct ProgramPlayURLPayload: Decodable, Sendable {
    private let access: Access
    private let mediaPayload: PlayURLPayload?
    private let fullDurationMilliseconds: Int64?
    private let identity: StreamIdentity?

    var isPreview: Bool { access == .preview }

    /// 调用方只在已带凭据且流身份已核对后采用账户对该 CID 的毫秒断点。
    var resumeMetadata: PlaybackResumeMetadata? {
        guard access == .whole, let identity,
            let position = identity.userStatus?.watchProgress?.current, position > 0
        else { return nil }
        return PlaybackResumeMetadata(
            lastPlayedCID: identity.episode.cid,
            positionMilliseconds: position
        )
    }

    private enum Access: Sendable, Equatable {
        case whole
        case preview
        case drm
        case membershipRequired
        case paymentRequired
        case restricted
        case unavailable
    }

    private enum CodingKeys: String, CodingKey {
        case videoInfo = "video_info"
        case playCheck = "play_check"
        case viewInfo = "view_info"
        case businessInfo = "play_view_business_info"
    }

    private enum PlayCheckKeys: String, CodingKey {
        case playDetail = "play_detail"
    }

    private enum VideoInfoKeys: String, CodingKey {
        case isDRM = "is_drm"
        case drmTechnology = "drm_tech_type"
        case isPreview = "is_preview"
        case errorCode = "error_code"
        case timeLength = "timelength"
        case status
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let check = try? container.nestedContainer(keyedBy: PlayCheckKeys.self, forKey: .playCheck)
        let playDetail = check?.decodeLossyIfPresent(String.self, forKey: .playDetail)
        let videoInfoDecoder = try container.superDecoder(forKey: .videoInfo)
        let videoInfo = try? videoInfoDecoder.container(keyedBy: VideoInfoKeys.self)
        let errorCode = videoInfo?.decodeLossyIfPresent(Int.self, forKey: .errorCode)
        let isDRM = videoInfo?.decodeLossyBool(forKey: .isDRM)
        let drmTechnology = try videoInfo?.decodeIfPresent(Int.self, forKey: .drmTechnology)
        let isPreview = videoInfo?.decodeLossyBool(forKey: .isPreview)
        let status = videoInfo?.decodeLossyIfPresent(Int.self, forKey: .status)
        let membership =
            container.decodeLossyIfPresent(ViewInfo.self, forKey: .viewInfo)?
            .payTip?.isMembershipOffer == true

        if isDRM == true || drmTechnology.map({ $0 != 0 }) == true {
            access = .drm
        } else if isDRM == false, playDetail == "PLAY_WHOLE", isPreview == false, errorCode == 0 {
            access = .whole
        } else if isDRM == false, playDetail == "PLAY_PREVIEW", isPreview == true,
            errorCode == 0 || errorCode == -10_403
        {
            access = .preview
        } else if errorCode == -10_403 || playDetail == "PLAY_NONE" {
            // 付费与会员都可能提示开大会员；提示只有与该剧集的观看权限状态一致时才作依据。
            switch status {
            case 8: access = .paymentRequired
            case 13 where membership: access = .membershipRequired
            default: access = .restricted
            }
        } else {
            access = .unavailable
        }
        switch access {
        case .whole, .preview:
            mediaPayload = try PlayURLPayload(from: videoInfoDecoder)
            fullDurationMilliseconds = videoInfo?.decodeLossyIfPresent(
                Int64.self,
                forKey: .timeLength
            )
            identity = try container.decodeIfPresent(StreamIdentity.self, forKey: .businessInfo)
        case .drm, .membershipRequired, .paymentRequired, .restricted, .unavailable:
            mediaPayload = nil
            fullDurationMilliseconds = nil
            identity = nil
        }
    }

    func media(for episode: ProgramEpisode, seasonID: Int64) throws -> PlaybackMedia {
        switch access {
        case .drm:
            throw ProgramPlaybackError.drmUnsupported
        case .membershipRequired:
            throw ProgramPlaybackError.membershipRequired
        case .paymentRequired:
            throw ProgramPlaybackError.paymentRequired
        case .restricted:
            throw ProgramPlaybackError.accessRestricted
        case .unavailable:
            throw BiliAPIError.noPlayableMedia
        case .whole, .preview:
            break
        }
        // 服务端给出的身份必须与请求匹配，防止使用另一集的流或续播条件（见 SECURITY-MODEL §4）。
        guard let mediaPayload, let identity,
            identity.season.id == seasonID,
            identity.episode.id == episode.id,
            identity.episode.cid > 0,
            identity.episode.cid == episode.cid,
            identity.episode.aid > 0,
            BVID.isValid(identity.episode.bvid),
            episode.aid.map({ $0 == identity.episode.aid }) != false,
            episode.bvid.map({ $0 == identity.episode.bvid }) != false
        else { throw BiliAPIError.decodingFailed }
        if isPreview {
            // 已验证的试看形状为独立 MP4，长度必须短于正片；不能把返回的其他表示当作完整播放。
            guard mediaPayload.dash == nil,
                let source = try? mediaPayload.progressiveSource(),
                let fullDurationMilliseconds,
                source.durationMilliseconds < fullDurationMilliseconds
            else { throw ProgramPlaybackError.previewUnavailable }
            return .progressive(source)
        }
        if let dash = mediaPayload.dash {
            let video = try DASHVideoLadder(dash.video)
            let audioTracks = try dash.originalAudioTrack().map { [$0] } ?? []
            return .dash(video.manifest(audioTracks: audioTracks))
        }
        return .progressive(try mediaPayload.progressiveSource())
    }

    private struct StreamIdentity: Decodable, Sendable {
        let episode: Episode
        let season: Season
        let userStatus: UserStatus?

        private enum CodingKeys: String, CodingKey {
            case episode = "episode_info"
            case season = "season_info"
            case userStatus = "user_status"
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            episode = try container.decode(Episode.self, forKey: .episode)
            season = try container.decode(Season.self, forKey: .season)
            userStatus = container.decodeLossyIfPresent(UserStatus.self, forKey: .userStatus)
        }

        struct Episode: Decodable, Sendable {
            let id: Int64
            let aid: Int64
            let bvid: String
            let cid: Int64

            private enum CodingKeys: String, CodingKey {
                case id = "ep_id"
                case aid, bvid, cid
            }
        }

        struct Season: Decodable, Sendable {
            let id: Int64

            private enum CodingKeys: String, CodingKey {
                case id = "season_id"
            }
        }

        struct UserStatus: Decodable, Sendable {
            let watchProgress: WatchProgress?

            private enum CodingKeys: String, CodingKey {
                case watchProgress = "watch_progress"
            }

            struct WatchProgress: Decodable, Sendable {
                let current: Int64?

                private enum CodingKeys: String, CodingKey {
                    case current = "current_watch_progress"
                }
            }
        }
    }

    private struct ViewInfo: Decodable, Sendable {
        let payTip: PayTip?

        private enum CodingKeys: String, CodingKey {
            case payTip = "pay_tip"
        }

        struct PayTip: Decodable, Sendable {
            let link: String?

            /// 只识别官方大会员开通页的信号，不保留或打开服务端地址（见 SECURITY-MODEL §4）。
            var isMembershipOffer: Bool {
                guard let link, let url = URLComponents(string: link) else { return false }
                return url.scheme == "https"
                    && url.percentEncodedHost == "big.bilibili.com"
                    && url.percentEncodedPath == "/mobile/index"
                    && (url.port == nil || url.port == 443)
                    && url.user == nil
                    && url.password == nil
            }
        }
    }
}
