import BiliApplication
import BiliModels

/// 番剧与影视的只读 adapter。
///
/// 借用窗口的 API client，不持有播放状态；共用内容错误映射，并传播取流已辨明的节目限制。
public struct BiliProgramRepository: ProgramRepository {
    private let client: BiliAPIClient

    public init(client: BiliAPIClient) {
        self.client = client
    }

    public func resolve(_ reference: ProgramReference) async throws -> ProgramSelection {
        do {
            return try await client.programSelection(for: reference)
        } catch let error as ContentApplicationError {
            throw error
        } catch {
            throw BiliAPIError.contentApplicationError(for: error)
        }
    }

    public func playback(for episode: ProgramEpisode, seasonID: Int64) async throws -> VideoPlayback
    {
        do {
            return try await client.programPlayback(for: episode, seasonID: seasonID)
        } catch let error as ProgramPlaybackError {
            throw error
        } catch {
            throw BiliAPIError.contentApplicationError(for: error)
        }
    }
}
