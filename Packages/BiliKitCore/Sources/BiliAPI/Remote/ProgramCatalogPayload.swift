import BiliApplication
import BiliModels
import BiliNetworking
import Foundation

/// 公开节目索引的分页载荷；响应页码、页大小或下一页指示失配时，调用方重试同一页。
struct ProgramCatalogPayload: Decodable, Sendable {
    /// 索引中的一张海报；跳转由正数季度 ID 构建，远端链接不进入应用模型，见 SECURITY-MODEL §4。
    struct Item: Decodable, Sendable {
        let seasonID: Int64
        let title: String
        let cover: String?
        let indexShow: String?
        let badge: String?

        private enum CodingKeys: String, CodingKey {
            case seasonID = "season_id"
            case title, cover, badge
            case indexShow = "index_show"
        }

        func model() -> ProgramCatalogItem? {
            let title = RemoteHTMLText.plainText(title).trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            guard seasonID > 0, !title.isEmpty else { return nil }
            return ProgramCatalogItem(
                seasonID: seasonID,
                title: title,
                coverURL: cover.flatMap(WebImageURL.parse),
                subtitle: indexShow.flatMap { $0.isEmpty ? nil : $0 },
                badge: badge.flatMap { $0.isEmpty ? nil : $0 }
            )
        }
    }

    let list: [LossyDecodable<Item>]
    let page: Int
    let size: Int
    let hasNext: Int

    private enum CodingKeys: String, CodingKey {
        case list, size
        case page = "num"
        case hasNext = "has_next"
    }

    func model(requestedPage: Int, pageSize: Int) throws -> ProgramCatalogPage {
        guard page == requestedPage, size == pageSize, (0...1).contains(hasNext) else {
            throw BiliAPIError.decodingFailed
        }
        return ProgramCatalogPage(
            pageNumber: page,
            items: list.compactMap(\.value).compactMap { $0.model() },
            hasMore: hasNext == 1
        )
    }
}
