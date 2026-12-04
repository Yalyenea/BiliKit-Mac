import BiliModels

/// 资料库接口中的节目定位字段，由稍后再看的 `bangumi` 或收藏夹的 `ogv` 提供。
///
/// 只提取声明用途明确的字段；稿件与节目并用同类数字 ID，不能把任意 `id` 当作剧集号。
struct LibraryProgramPayload: Decodable, Sendable {
    let episodeID: Int64?
    let seasonID: Int64?
    let typeName: String?

    private enum CodingKeys: String, CodingKey {
        case episodeID = "ep_id"
        case seasonID = "season_id"
        case typeName = "type_name"
        case season
    }

    private struct Season: Decodable, Sendable {
        let seasonID: FlexibleInt64?

        private enum CodingKeys: String, CodingKey {
            case seasonID = "season_id"
        }
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        episodeID = container.decodeLossyIfPresent(FlexibleInt64.self, forKey: .episodeID)?.value
        seasonID =
            container.decodeLossyIfPresent(FlexibleInt64.self, forKey: .seasonID)?.value
            ?? container.decodeLossyIfPresent(Season.self, forKey: .season)?.seasonID?.value
        typeName = container.decodeLossyIfPresent(String.self, forKey: .typeName)
    }
}

/// 将已标明为番剧或影视的资料库行映射成节目入口。
///
/// 剧集号优先；BV 与 CID 同时已知时可由节目接口复核到具体剧集。只找到季度或 BV 时，再打开对应的入口。
func libraryProgram(
    episodeID: Int64?,
    seasonID: Int64? = nil,
    bvid: String?,
    cid: Int64?,
    label: String?
) -> LibraryProgram? {
    let validBVID = bvid.flatMap { BVID.isValid($0) ? $0 : nil }
    let reference: ProgramReference
    if let episodeID, episodeID > 0 {
        reference = .episode(episodeID)
    } else if let validBVID, let cid, cid > 0 {
        reference = .archive(bvid: validBVID, cid: cid)
    } else if let seasonID, seasonID > 0 {
        reference = .season(seasonID)
    } else if let validBVID {
        reference = .archive(bvid: validBVID, cid: nil)
    } else {
        return nil
    }
    return LibraryProgram(reference: reference, label: label)
}
