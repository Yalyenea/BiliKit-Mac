import BiliCommentsUI
import BiliLibraryFeature
import BiliVideoCollectionUI
import BiliVideoDetailFeature
import SwiftUI

/// 动态详情页的主区：Library 的 `DynamicDetailView` 铺上历史页底色。
///
/// 独立成 View 结构体，在自己的 `body` 里读模型，打开另一条动态时只刷新这一页。
struct DynamicDetailDestinationView: View {
    let model: DynamicDetailModel
    /// 专栏正文字号；在本视图的 body 里读，改字号只刷新这一页。
    let articleFontSize: ArticleReaderFontSizeStore
    let gridHost: NativeVideoGridHostContext
    let onSelectVideo: (String) -> Void
    let onOpenSpace: DynamicFeedView.OpenSpace
    let onOpenLink: DynamicFeedView.OpenLink
    let onOpenPictures: DynamicFeedView.OpenPictures
    /// 与列表共用的本地点赞状态（`DynamicFeedSession.likes`）与点赞入口（写入协调者）。
    let likes: DynamicLikeStore
    let onSetLiked: DynamicFeedView.SetLiked

    var body: some View {
        DynamicDetailView(
            model: model,
            likes: likes,
            gridHost: gridHost,
            articleBodyFontSize: articleFontSize.bodyFontSize,
            onSelectVideo: onSelectVideo,
            onOpenSpace: onOpenSpace,
            onOpenLink: onOpenLink,
            onOpenPictures: onOpenPictures,
            onSetLiked: onSetLiked
        )
        .historyPageBackground()
        .navigationTitle(model.isShowingArticle ? Text("专栏") : Text("动态"))
        .toolbar {
            if model.hasReadableArticle {
                ToolbarItem(placement: .primaryAction) {
                    ArticleReaderFontSizeControl(fontSize: articleFontSize)
                        .id(model.itemID)
                }
            }
        }
    }
}

/// 专栏工具栏里的字号入口；只持有浮层状态，菜单命令与按钮共用进程级字号偏好。
private struct ArticleReaderFontSizeControl: View {
    @Environment(\.locale) private var locale
    @State private var isPresented = false
    let fontSize: ArticleReaderFontSizeStore

    private static let inset: CGFloat = 12
    private static let spacing: CGFloat = 8
    private static let valueMinimumWidth: CGFloat = 52

    var body: some View {
        let title = AppStrings.localized("字号", locale: locale)
        let number = Double(fontSize.bodyFontSize).formatted(
            .number.precision(.fractionLength(0...1)).locale(locale)
        )
        let value = AppStrings.localized("\(number) pt", locale: locale)
        Button {
            isPresented = true
        } label: {
            ViewThatFits(in: .horizontal) {
                Label(value, systemImage: "textformat.size")
                    .labelStyle(.titleAndIcon)
                    .monospacedDigit()
                    .fixedSize(horizontal: true, vertical: false)
                Label(title, systemImage: "textformat.size")
                    .labelStyle(.iconOnly)
            }
        }
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .help(Text(verbatim: "\(title) · \(value)"))
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: Self.spacing) {
                Text(title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: Self.spacing) {
                    Button("缩小", systemImage: "minus") { fontSize.decrease() }
                        .labelStyle(.iconOnly)
                        .help(Text("缩小"))
                        .disabled(!fontSize.canDecrease)

                    Text(value)
                        .font(.callout.weight(.semibold).monospacedDigit())
                        .frame(minWidth: Self.valueMinimumWidth)

                    Button("放大", systemImage: "plus") { fontSize.increase() }
                        .labelStyle(.iconOnly)
                        .help(Text("放大"))
                        .disabled(!fontSize.canIncrease)
                }
                .buttonStyle(.bordered)

                Button("实际大小") { fontSize.reset() }
                    .buttonStyle(.borderless)
                    .disabled(fontSize.isDefault)
            }
            .controlSize(.small)
            .padding(Self.inset)
        }
    }
}

/// 动态详情页的侧栏：VideoDetail 的 `ContentCommentsSidebarView`，作者与评论区取自 Library 的详情模型。
///
/// App 在这里把两个 Feature 配成一页（Feature 之间不 import）。模型还没打开任何动态时（换页的同一次更新里）不显示。
struct DynamicDetailSidebar: View {
    let model: DynamicDetailModel
    /// 栈顶这一页的历史项；用作阅读位置的标识。
    let entryID: UInt64?
    let commentAssetURLResolver: CommentAssetURLResolver
    let commentImagePipeline: any VideoDetailImageLoading
    let onOpenCommentLink: DynamicFeedView.OpenLink
    let onOpenCommentPictures: DynamicFeedView.OpenPictures
    let onOpenUserSpace: DynamicFeedView.OpenSpace
    let isObscured: Bool
    let readingPosition: NativePlaybackSidebarReadingPosition
    /// 详情评论区的写入（窗口的 `dynamicCommentWrite`）。
    let commentWrite: PlaybackCommentWriteModel

    var body: some View {
        if let itemID = model.itemID, let author = model.author {
            ContentCommentsSidebarView(
                contextID: .dynamic(id: itemID),
                author: author,
                authorIsVIP: model.authorIsVIP,
                commentSubject: model.commentSubject,
                commentsModel: model.comments,
                commentAssetURLResolver: commentAssetURLResolver,
                commentImagePipeline: commentImagePipeline,
                onOpenCommentLink: onOpenCommentLink,
                onOpenCommentPictures: onOpenCommentPictures,
                onOpenUserSpace: onOpenUserSpace,
                isObscured: isObscured,
                readingPosition: readingPosition,
                readingPositionPlacement: entryID,
                commentWrite: commentWrite
            )
            .ignoresSafeArea(.container, edges: .top)
        }
    }
}
