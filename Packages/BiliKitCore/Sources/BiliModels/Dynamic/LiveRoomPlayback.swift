import Foundation

/// 一次房间检查的播放许可，只有明确开播且可访问的房间才带播放源。
public enum LiveRoomPlayback: Sendable, Equatable {
    /// 同一次房间许可下的候选线路，按起播顺序排列，禁止跨房间复用。
    case streams([LiveHLSStream])
    case ended
    case restricted
    case unsupported
}

/// 仅交给播放器的短期 HLS 地址，不保存在导航、持久化或诊断中。
public struct LiveHLSStream: Sendable, Equatable, CustomStringConvertible,
    CustomDebugStringConvertible
{
    public let playlist: URL

    public init(playlist: URL) {
        self.playlist = playlist
    }

    public var description: String { "LiveHLSStream(redacted)" }
    public var debugDescription: String { description }
}
