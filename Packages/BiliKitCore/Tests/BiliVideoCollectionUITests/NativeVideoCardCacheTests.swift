import Foundation
import Testing

@testable import BiliVideoCollectionUI

/// 网格只为新增、变化或失效的条目生成卡片，跨页复用不能把别的列表、语言或账号的展示值带回来。
@MainActor
@Suite
struct NativeVideoCardCacheTests {
    @Test
    func onlyAppendedOrChangedSourcesAreRebuilt() {
        let cache = NativeGridCardCache<String, NativeVideoCardPresentation>()
        var built: [String] = []
        func cards(_ sources: [String]) -> [String] {
            cache.cards(for: sources) { source in
                built.append(source)
                return NativeVideoCardPresentation(
                    id: source,
                    title: source,
                    coverURL: nil,
                    avatarURL: nil,
                    showsAvatar: false,
                    footerLeadingText: "",
                    accessibilityLabel: source
                )
            }
            .map(\.id)
        }

        #expect(cards(["a", "b"]) == ["a", "b"])
        #expect(cards(["a", "b", "c", "d"]) == ["a", "b", "c", "d"])
        #expect(cards(["a", "x", "c", "d"]) == ["a", "x", "c", "d"])
        #expect(cards(["a"]) == ["a"])
        #expect(cards(["a", "x"]) == ["a", "x"])

        #expect(built == ["a", "b", "c", "d", "x", "x"])
    }

    @Test
    func retainedCardsAreScopedToContentAndLocaleAndReleasedWithTheGrid() {
        let owner = NativeVideoGridRetainer()
        func read(_ folder: Int, _ language: String, _ title: String) -> [String] {
            let position = NativeVideoGridRetention(
                retainer: owner,
                key: "favorites",
                contentIdentity: folder
            )
            let cache: NativeGridCardCache<Int, String> = owner.cardCache(
                for: position,
                locale: Locale(identifier: language)
            )
            return cache.cards(for: [1]) { _ in title }
        }
        #expect(read(1, "zh", "今天") == ["今天"])
        #expect(read(1, "en", "Today") == ["Today"])
        #expect(read(2, "en", "Yesterday") == ["Yesterday"])
        owner.discardAll()
        #expect(read(2, "en", "New") == ["New"])
        owner.releaseCachedResources()
        #expect(read(2, "en", "Updated") == ["Updated"])
    }
}
