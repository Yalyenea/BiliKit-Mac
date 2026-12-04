import BiliModels
import BiliNetworking
import Foundation

/// 番剧与影视分类的单条搜索结果；只使用节目季度 ID 构建应用内导航，见 SECURITY-MODEL §4。
struct SearchProgramPayload: Decodable, Sendable {
    let seasonID: Int64
    let title: String
    let cover: String?
    let indexShow: String?
    let seasonTypeName: String?

    private enum CodingKeys: String, CodingKey {
        case seasonID = "pgc_season_id"
        case title, cover
        case indexShow = "index_show"
        case seasonTypeName = "season_type_name"
    }

    func model() -> ProgramCatalogItem? {
        let title = RemoteHTMLText.searchResult(title).trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard seasonID > 0, !title.isEmpty else { return nil }
        return ProgramCatalogItem(
            seasonID: seasonID,
            title: title,
            coverURL: cover.flatMap(WebImageURL.parse),
            subtitle: indexShow.flatMap { $0.isEmpty ? nil : $0 },
            badge: seasonTypeName.flatMap { $0.isEmpty ? nil : $0 }
        )
    }
}
