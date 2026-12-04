import BiliApplication
import BiliModels
import BiliNetworking
import Foundation
import Testing

@testable import BiliAPI

/// 番剧影视目录匿名读取分类页；海报按季度打开，失配的页码不能搅乱已加载结果。
struct ProgramCatalogAPIClientTests {
    @Test
    func catalogUsesTheCategoryAndRejectsAResponseForAnotherPage() async throws {
        let response = jsonResponse(
            """
            {"code":0,"data":{"num":2,"size":24,"has_next":1,"list":[
              {"season_id":17,"title":"甲 &amp; 乙","cover":"http://i0.hdslb.com/bfs/cover.png",
               "index_show":"全6集","badge":"大会员"}
            ]}}
            """
        )
        let transport = StubTransport(responses: [response, response])
        let client = BiliAPIClient(transport: transport)

        let page = try await client.programCatalog(category: .documentary, page: 2)

        let request = try #require(transport.businessRequests().first)
        #expect(request.url.path == "/pgc/season/index/result")
        let query = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems
        #expect(query?.contains(URLQueryItem(name: "season_type", value: "3")) == true)
        #expect(page.items.map(\.reference) == [.season(17)])
        #expect(page.items.first?.title == "甲 & 乙")
        #expect(page.items.first?.coverURL?.scheme == "https")
        #expect(page.hasMore)
        await #expect(throws: BiliAPIError.decodingFailed) {
            try await client.programCatalog(category: .documentary, page: 3)
        }
    }
}
