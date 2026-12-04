import BiliApplication
import Foundation

extension BiliAPIClient {
    /// 一次取 24 张海报，给宽窗口留出数行滚动空间，目录响应大小也保持有界。
    private static let programCatalogPageSize = 24

    /// 读取公开节目索引，按播放量降序展示；索引对游客与登录用户开放，始终匿名，见 SECURITY-MODEL §3。
    func programCatalog(
        category: ProgramCatalogCategory,
        page: Int
    ) async throws -> ProgramCatalogPage {
        guard page > 0 else { throw BiliAPIError.invalidRequest }
        let payload: ProgramCatalogPayload = try await get(
            url: try endpoint(
                path: "/pgc/season/index/result",
                queryItems: [
                    URLQueryItem(name: "season_type", value: category.indexType),
                    URLQueryItem(name: "page", value: String(page)),
                    URLQueryItem(name: "pagesize", value: String(Self.programCatalogPageSize)),
                    URLQueryItem(name: "order", value: "2"),
                    URLQueryItem(name: "sort", value: "0"),
                    URLQueryItem(name: "type", value: "1")
                ]
            ),
            referer: "https://www.bilibili.com/"
        )
        return try payload.model(requestedPage: page, pageSize: Self.programCatalogPageSize)
    }
}

extension ProgramCatalogCategory {
    /// 分类在 B 站节目索引 `season_type` 参数里的取值。
    fileprivate var indexType: String {
        switch self {
        case .anime: "1"
        case .chineseAnimation: "4"
        case .movie: "2"
        case .television: "5"
        case .documentary: "3"
        case .variety: "7"
        }
    }
}
