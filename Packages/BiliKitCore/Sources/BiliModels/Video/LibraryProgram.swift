/// 资料库里可打开的番剧或影视。
///
/// BiliAPI 提供定位标识与接口分类名，卡片据此打开节目并将分类告知读屏。
public struct LibraryProgram: Sendable, Equatable {
    public let reference: ProgramReference
    public let label: String?

    public init(reference: ProgramReference, label: String?) {
        self.reference = reference
        self.label = label
    }
}
