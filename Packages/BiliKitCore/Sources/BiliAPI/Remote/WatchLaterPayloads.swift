import BiliApplication
import BiliModels
import BiliNetworking
import Foundation

/// 稍后再看（`/x/v2/history/toview/web`）的 `data`，由 `BiliAPIClient.watchLater` 映射为 `WatchLaterPage`。
///
/// 只按账户读取（见 SECURITY-MODEL §3）。按 BVID 去重交给分页列表 `PagedVideoList`；本页有条目且已请求的条数
/// 少于总条数 `count` 时才有下一页。`count` 的口径（有筛选时是否为筛选后的条数）未经证实，只用它推出下一页与
/// 显示总数，不用它否定本页内容。
struct WatchLaterPayload: Decodable, Sendable {
    let count: Int
    /// 列表为空时接口可能给 null。
    let list: [WatchLaterItemPayload]?

    /// 总条数为负或本页条数超过每页条数时整页按解码失败：这样的响应不可能属于所请求的页。
    ///
    /// 本页有条目而总条数不多于前面各页的条数时，按最后一页接受（没有下一页），不判失败：`count` 不精确时不能让
    /// 稳定的“无效响应”挡住真实内容。
    func model(pageNumber: Int, pageSize: Int) throws -> WatchLaterPage {
        let rows = list ?? []
        guard count >= 0, rows.count <= pageSize else {
            throw BiliAPIError.decodingFailed
        }
        let items = try rows.compactMap { try $0.model() }
        let (requestedCount, requestedOverflow) = pageNumber.multipliedReportingOverflow(
            by: pageSize
        )
        let hasNextPage = !rows.isEmpty && !requestedOverflow && requestedCount < count
        return WatchLaterPage(
            items: items,
            pageNumber: pageNumber,
            nextPageNumber: hasNextPage ? pageNumber + 1 : nil,
            totalCount: count
        )
    }
}

/// 稍后再看的一行，映射为 `WatchLaterItem`。
///
/// 字段在解码时都按可缺省处理：`aid <= 0` 或 BVID 不合规的行是没有可用 BVID 的分组占位行，映射时丢弃（返回
/// nil），不让整页失败。普通视频的标题、作者、加入时间或时长不合规时整页失败；番剧、影视及不可用行的这些字段
/// 缺失时由卡片省略。只带 `redirect_url` 的条目按接口标记分类。
struct WatchLaterItemPayload: Decodable, Sendable {
    let aid: Int64?
    let bvid: String?
    let title: String?
    let cover: String?
    let duration: Int?
    let owner: WatchLaterOwnerPayload?
    let progress: Int?
    let addedAt: Int64?
    let state: Int?
    let isPGC: Bool?
    let pgcLabel: String?
    let isPUGV: Bool?
    let cid: Int64?
    let bangumi: LibraryProgramPayload?

    private enum CodingKeys: String, CodingKey {
        case aid, bvid, title, duration, owner, progress, state, bangumi
        case cover = "pic"
        case addedAt = "add_at"
        case isPGC = "is_pgc"
        case pgcLabel = "pgc_label"
        case isPUGV = "is_pugv"
        case cid
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        aid = container.decodeLossyIfPresent(Int64.self, forKey: .aid)
        bvid = container.decodeLossyIfPresent(String.self, forKey: .bvid)
        title = container.decodeLossyIfPresent(String.self, forKey: .title)
        cover = container.decodeLossyIfPresent(String.self, forKey: .cover)
        duration = container.decodeLossyIfPresent(Int.self, forKey: .duration)
        owner = container.decodeLossyIfPresent(WatchLaterOwnerPayload.self, forKey: .owner)
        progress = container.decodeLossyIfPresent(Int.self, forKey: .progress)
        addedAt = container.decodeLossyIfPresent(Int64.self, forKey: .addedAt)
        state = container.decodeLossyIfPresent(Int.self, forKey: .state)
        isPGC = container.decodeLossyBool(forKey: .isPGC)
        pgcLabel = container.decodeLossyIfPresent(String.self, forKey: .pgcLabel)
        isPUGV = container.decodeLossyBool(forKey: .isPUGV)
        cid = container.decodeLossyIfPresent(Int64.self, forKey: .cid)
        bangumi = container.decodeLossyIfPresent(LibraryProgramPayload.self, forKey: .bangumi)
    }

    func model() throws -> WatchLaterItem? {
        guard let aid, aid > 0, let bvid, BVID.isValid(bvid) else { return nil }
        if let reason = fallbackUnavailability {
            let program: LibraryProgram? =
                if case .pgc(let label) = reason {
                    libraryProgram(
                        episodeID: bangumi?.episodeID,
                        seasonID: bangumi?.seasonID,
                        bvid: bvid,
                        cid: cid,
                        label: label
                    )
                } else {
                    nil
                }
            return supplementalModel(
                bvid: bvid,
                unavailability: program == nil ? reason : nil,
                program: program
            )
        }
        guard let title, !title.isEmpty,
            let owner, let ownerName = owner.name, !ownerName.isEmpty,
            let ownerID = owner.mid, ownerID >= 0,
            let addedAt, addedAt > 0,
            let duration, duration >= 0
        else {
            throw BiliAPIError.decodingFailed
        }
        return WatchLaterItem(
            bvid: bvid,
            title: RemoteHTMLText.plainText(title),
            coverURL: cover.flatMap(WebImageURL.parse),
            owner: VideoOwner(
                id: ownerID,
                name: ownerName,
                avatarURL: owner.face.flatMap(WebImageURL.parse)
            ),
            durationSeconds: duration,
            progress: Self.progress(progress, durationSeconds: duration),
            addedAt: Date(timeIntervalSince1970: TimeInterval(addedAt)),
            unavailability: nil,
            firstPageCID: firstPageCIDHint(cid)
        )
    }

    /// 节目与不可用行的宽松映射：缺失或不合规的标题、作者、加入时间与时长都留空。
    private func supplementalModel(
        bvid: String,
        unavailability: LibraryItemUnavailability?,
        program: LibraryProgram?
    ) -> WatchLaterItem {
        let owner: VideoOwner? =
            if let owner, let name = owner.name, !name.isEmpty, let mid = owner.mid, mid >= 0 {
                VideoOwner(id: mid, name: name, avatarURL: owner.face.flatMap(WebImageURL.parse))
            } else {
                nil
            }
        // 这些行的时长常为 0 或缺失，都按未知处理。
        let duration = duration.flatMap { $0 > 0 ? $0 : nil }
        return WatchLaterItem(
            bvid: bvid,
            title: title.flatMap { $0.isEmpty ? nil : RemoteHTMLText.plainText($0) },
            coverURL: cover.flatMap(WebImageURL.parse),
            owner: owner,
            durationSeconds: duration,
            progress: Self.progress(progress, durationSeconds: duration ?? 0),
            addedAt: addedAt.flatMap {
                $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil
            },
            unavailability: unavailability,
            program: program
        )
    }

    /// 失效优先，节目即使有定位标识也不能打开；其次识别番剧与影视（没有定位标识时显示分类），最后课程。
    ///
    /// 充电专属不算不可用，由播放页处理。
    private var fallbackUnavailability: LibraryItemUnavailability? {
        if let state, state < 0 {
            return .invalid
        }
        let label = pgcLabel.flatMap { $0.isEmpty ? nil : $0 }
        if isPGC == true || label != nil {
            return .pgc(label: label)
        }
        if isPUGV == true {
            return .course
        }
        return nil
    }

    /// `-1` 是已看完；正数是已看到的秒数，截到时长以内（时长未知为 0 时不截）；其余取值按没看过。
    private static func progress(_ value: Int?, durationSeconds: Int) -> WatchLaterProgress {
        guard let value else { return .notStarted }
        if value == -1 {
            return .finished
        }
        guard value > 0 else { return .notStarted }
        return .watched(seconds: durationSeconds > 0 ? min(value, durationSeconds) : value)
    }
}

/// 稍后再看条目的 `owner`。
struct WatchLaterOwnerPayload: Decodable, Sendable {
    let mid: Int64?
    let name: String?
    let face: String?

    private enum CodingKeys: String, CodingKey {
        case mid, name, face
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        mid = container.decodeLossyIfPresent(Int64.self, forKey: .mid)
        name = container.decodeLossyIfPresent(String.self, forKey: .name)
        face = container.decodeLossyIfPresent(String.self, forKey: .face)
    }
}
