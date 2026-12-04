import BiliModels
import BiliNetworking
import Foundation

/// 节目作品详情的公开字段，只保留正片 `episodes` 的顺序；预告及花絮位于独立 `section`。
struct ProgramSeasonPayload: Decodable, Sendable {
    let seasonID: Int64
    let type: Int
    let title: String
    let evaluate: String?
    let cover: String?
    let episodes: [LossyDecodable<ProgramEpisodePayload>]?

    private enum CodingKeys: String, CodingKey {
        case seasonID = "season_id"
        case type, title, evaluate, cover, episodes
    }

    func model() throws -> ProgramSeason {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // heartbeat 使用服务端作品分类；异常值不能冒充已知类型写回进度。
        guard seasonID > 0, (1...7).contains(type), !title.isEmpty else {
            throw BiliAPIError.decodingFailed
        }
        let episodes = (episodes ?? []).compactMap { $0.value?.model() }
        // 重复 ep 无法无歧义定位正片与续播记录，不能交给播放器任取其一。
        guard Set(episodes.map(\.id)).count == episodes.count else {
            throw BiliAPIError.decodingFailed
        }
        return ProgramSeason(
            id: seasonID,
            title: title,
            synopsis: evaluate ?? "",
            coverURL: cover.flatMap(WebImageURL.parse),
            episodes: episodes,
            type: type
        )
    }
}

/// 正片的一条服务端元数据；下架或暂未发布时可能只有 ep 和标题。
struct ProgramEpisodePayload: Decodable, Sendable {
    let id: Int64
    let aid: Int64?
    let bvid: String?
    let cid: Int64?
    let title: String
    let longTitle: String?
    let duration: Int64?
    let badge: String?
    let cover: LossyDecodable<String>?

    private enum CodingKeys: String, CodingKey {
        case id, aid, bvid, cid, title, duration, badge, cover
        case longTitle = "long_title"
    }

    func model() -> ProgramEpisode? {
        guard id > 0 else { return nil }
        let shortTitle = Self.nonEmptyText(title)
        guard let displayTitle = Self.nonEmptyText(longTitle) ?? shortTitle else { return nil }
        let aid = aid.flatMap { $0 > 0 ? $0 : nil }
        let bvid = bvid.flatMap { BVID.isValid($0) ? $0 : nil }
        // 稿件标识冲突时保留选集信息，但禁止用该记录取流或写进度。
        let suppliedAID = bvid.flatMap(BiliVideoAID.aid(fromBVID:))
        let identityMatches = aid == nil || suppliedAID == nil || aid == suppliedAID
        // 剧照在进入选集时即可加载，限制为 B 站图床并保留没有合规图片的条目，见 SECURITY-MODEL §4。
        let coverURL = cover?.value.flatMap(WebImageURL.parse)
            .flatMap { BiliBFSImageURLPolicy.allows($0) ? $0 : nil }
        return ProgramEpisode(
            id: id,
            aid: identityMatches ? aid : nil,
            bvid: identityMatches ? bvid : nil,
            cid: identityMatches ? cid.flatMap { $0 > 0 ? $0 : nil } : nil,
            title: displayTitle,
            durationSeconds: duration.flatMap { $0 > 0 ? Int(($0 - 1) / 1_000 + 1) : nil },
            badge: Self.nonEmptyText(badge),
            shortTitle: shortTitle == displayTitle ? nil : shortTitle,
            coverURL: coverURL
        )
    }

    private static func nonEmptyText(_ raw: String?) -> String? {
        guard let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        return text
    }
}

/// 用签名稿件详情将资料库已有的 BV/CID 与官方节目剧集关联；跳转地址只作为身份线索。
struct ProgramArchivePayload: Decodable, Sendable {
    let aid: Int64
    let bvid: String
    let cid: Int64
    let redirectURL: String?

    private enum CodingKeys: String, CodingKey {
        case aid, bvid, cid
        case redirectURL = "redirect_url"
    }
}
