import BiliApplication
import BiliModels
import Foundation

/// 番剧与影视的详情、稿件反查及 Web 取流；复用窗口 client 的凭据与媒体安全边界。
extension BiliAPIClient {
    /// 请求 Web 播放页支持的 DASH 与清晰度档，采用已验证的 PGC 网页取流参数。
    private static let programPlaybackParameters = [
        URLQueryItem(name: "fnval", value: "4048"),
        URLQueryItem(name: "qn", value: "80"),
        URLQueryItem(name: "fourk", value: "1")
    ]

    /// 只在节目详情能核对身份时返回精确剧集；跨请求时不组合不同认证 epoch 的结果。
    func programSelection(for reference: ProgramReference) async throws -> ProgramSelection {
        let sessionEpoch = authenticatedSessionEpoch
        switch reference {
        case .season(let id):
            let season = try await programSeason(
                reference: reference,
                parameter: URLQueryItem(name: "season_id", value: String(id)),
                sessionEpoch: sessionEpoch
            )
            guard season.id == id else { throw BiliAPIError.decodingFailed }
            return ProgramSelection(season: season, episodeID: nil)
        case .episode(let id):
            return try await programEpisodeSelection(id: id, sessionEpoch: sessionEpoch)
        case .archive(let bvid, let requestedCID):
            guard BVID.isValid(bvid), requestedCID.map({ $0 > 0 }) != false else {
                throw BiliAPIError.invalidRequest
            }
            let archive: ProgramArchivePayload = try await signedVideoDetail(
                bvid: bvid,
                access: .accountRead(missingCredential: .useAnonymousRequest)
            )
            try requireAuthenticatedSessionEpoch(sessionEpoch)
            guard archive.bvid == bvid, archive.aid > 0, archive.cid > 0,
                requestedCID.map({ $0 == archive.cid }) != false
            else { throw BiliAPIError.decodingFailed }

            // redirect_url 只提供官方 ep 身份；既不跟随跳转，也不把远端 URL 带进 Referer。见 SECURITY-MODEL §4。
            guard let raw = archive.redirectURL, let url = URL(string: raw),
                let reference = ProgramReference.bangumiWebPage(url),
                case .episode(let id) = reference
            else { throw ContentApplicationError.contentUnavailable }
            let selection = try await programEpisodeSelection(id: id, sessionEpoch: sessionEpoch)
            guard
                selection.season.episodes.contains(where: {
                    $0.id == id && $0.bvid == bvid && $0.aid == archive.aid && $0.cid == archive.cid
                })
            else {
                throw BiliAPIError.decodingFailed
            }
            return selection
        }
    }

    private func programEpisodeSelection(
        id: Int64,
        sessionEpoch: UInt64
    ) async throws -> ProgramSelection {
        let season = try await programSeason(
            reference: .episode(id),
            parameter: URLQueryItem(name: "ep_id", value: String(id)),
            sessionEpoch: sessionEpoch
        )
        // 即使服务端返回了合法作品，也不能把预告、花絮或未知 ep 换成该作的第一集。
        guard season.episodes.contains(where: { $0.id == id }) else {
            throw ContentApplicationError.contentUnavailable
        }
        return ProgramSelection(season: season, episodeID: id)
    }

    private func programSeason(
        reference: ProgramReference,
        parameter: URLQueryItem,
        sessionEpoch: UInt64
    ) async throws -> ProgramSeason {
        guard let referer = reference.webPageURL else { throw BiliAPIError.invalidRequest }
        let payload: ProgramSeasonPayload = try await get(
            url: endpoint(path: BiliAccountReadPath.programSeason, queryItems: [parameter]),
            referer: referer.absoluteString,
            access: .accountRead(missingCredential: .useAnonymousRequest),
            payloadKey: .result
        )
        try requireAuthenticatedSessionEpoch(sessionEpoch)
        return try payload.model()
    }

    /// 只消费对应 ep/CID 的 Web 取流响应；不请求普通投稿的 playurl、AI 配音或游客增强参数。
    func programPlayback(for episode: ProgramEpisode, seasonID: Int64) async throws -> VideoPlayback
    {
        guard seasonID > 0,
            let referer = ProgramReference.episode(episode.id).webPageURL,
            let cid = episode.cid, cid > 0
        else { throw BiliAPIError.invalidRequest }
        let sessionEpoch = authenticatedSessionEpoch
        let queryItems =
            [
                URLQueryItem(name: "ep_id", value: String(episode.id)),
                URLQueryItem(name: "cid", value: String(cid))
            ] + Self.programPlaybackParameters
        let response: AuthorizedResponse<ProgramPlayURLPayload>
        do {
            response = try await getWithAuthorizationProvenance(
                url: endpoint(path: BiliAccountReadPath.programPlayURL, queryItems: queryItems),
                referer: referer.absoluteString,
                access: .accountRead(missingCredential: .useAnonymousRequest),
                payloadKey: .result
            )
        } catch BiliAPIError.apiRejected(code: -10_403, let message) {
            // 同一拒绝码也用于会员与付费限制，只有服务端明确说明地区时才提示地区限制。
            if message == "抱歉您所在地区不可观看！" {
                throw ProgramPlaybackError.regionRestricted
            }
            throw ProgramPlaybackError.accessRestricted
        }
        try requireAuthenticatedSessionEpoch(sessionEpoch)
        let payload = response.payload
        let media = try payload.media(for: episode, seasonID: seasonID)
        return playbackResult(
            media: media,
            referer: referer.absoluteString,
            resumeMetadata: response.authorizationProvenance == .authenticated
                ? payload.resumeMetadata : nil,
            programAccess: payload.isPreview ? .preview : .full
        )
    }
}
