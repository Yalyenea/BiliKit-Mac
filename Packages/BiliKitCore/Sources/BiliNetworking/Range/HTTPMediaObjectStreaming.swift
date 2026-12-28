import Foundation

/// 直播清单和单个 HLS 分段的有界 GET，共用 Range 的取消、重定向拒绝和逐块背压。
///
/// 请求方先核对业务来源，提供小写 MIME 集合和正文上限。只有响应校验通过才回调长度，长度未知时按实际字节执行上限。
package protocol HTTPMediaObjectStreaming: Sendable {
    func streamObject(
        from url: URL,
        headers: [String: String],
        allowedTypes: Set<String>,
        maximumBytes: UInt64,
        onResponse: @escaping @Sendable (UInt64?) async throws -> Void,
        onChunk: @escaping @Sendable (Data) async throws -> Void
    ) async throws
}

extension HTTPRangeStreamingClient: HTTPMediaObjectStreaming {
    /// 请求的是短分段，长时间没有数据就让播放器重试，避免停留在已过期的直播窗口。
    private static let liveObjectTimeout: TimeInterval = 12

    package func streamObject(
        from url: URL,
        headers: [String: String],
        allowedTypes: Set<String>,
        maximumBytes: UInt64,
        onResponse: @escaping @Sendable (UInt64?) async throws -> Void,
        onChunk: @escaping @Sendable (Data) async throws -> Void
    ) async throws {
        // 完整对象不接受用户凭据、地址重写和部分响应，防止把任意 URL 当成可转发内容，见 SECURITY-MODEL §4。
        guard PublicHTTPSURLPolicy().allows(url), maximumBytes > 0 else {
            throw HTTPRangeResponseError.disallowedURL
        }
        var request = URLRequest.mediaGET(url, headers: headers)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.timeoutInterval = Self.liveObjectTimeout
        _ = try await transport.run(
            request,
            operation: HTTPBodyStreamingOperation<UInt64?>(
                maximumBytes: maximumBytes,
                validate: { response in
                    guard let http = response as? HTTPURLResponse, http.url == url else {
                        throw HTTPRangeResponseError.disallowedURL
                    }
                    guard http.statusCode == 200 else {
                        throw HTTPRangeResponseError.statusCode(http.statusCode)
                    }
                    _ = try HTTPRangeResponseValidator.validatedContentType(
                        http.value(forHTTPHeaderField: "Content-Type"),
                        allowedContentTypes: allowedTypes
                    )
                    guard let raw = http.value(forHTTPHeaderField: "Content-Length") else {
                        return (nil, nil)
                    }
                    guard let length = UInt64(raw), length > 0, length <= maximumBytes else {
                        throw HTTPRangeResponseError.invalidContentLength
                    }
                    return (length, length)
                },
                onResponse: onResponse,
                onChunk: onChunk
            )
        )
    }
}
