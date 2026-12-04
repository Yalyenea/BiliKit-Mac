import BiliApplication

/// 番剧影视索引 port 的 B 站实现，通过窗口的 API 客户端匿名读取并映射内容错误。
public struct BiliProgramCatalogRepository: ProgramCatalogRepository {
    private let client: BiliAPIClient

    public init(client: BiliAPIClient) {
        self.client = client
    }

    public func programCatalog(
        category: ProgramCatalogCategory,
        page: Int
    ) async throws -> ProgramCatalogPage {
        do {
            return try await client.programCatalog(category: category, page: page)
        } catch {
            throw BiliAPIError.contentApplicationError(for: error)
        }
    }
}
