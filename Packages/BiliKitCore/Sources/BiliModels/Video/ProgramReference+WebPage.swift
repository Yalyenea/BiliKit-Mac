import Foundation

extension ProgramReference {
    /// 从官方节目网页取作品或剧集身份；远端跳转地址只用于提取身份，调用方不得跟随它（见 SECURITY-MODEL §4）。
    public static func bangumiWebPage(_ url: URL) -> Self? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            components.scheme == "https",
            components.percentEncodedHost == "www.bilibili.com",
            components.port == nil || components.port == 443,
            components.user == nil,
            components.password == nil,
            components.fragment == nil
        else { return nil }
        let prefix = "/bangumi/play/"
        let path = components.percentEncodedPath
        guard path.hasPrefix(prefix) else { return nil }
        let pathSegment = path.dropFirst(prefix.count)
        let digits = pathSegment.dropFirst(2)
        guard digits.allSatisfy({ $0.isASCII && $0.isNumber }),
            let id = Int64(digits), id > 0
        else { return nil }
        switch pathSegment.prefix(2) {
        case "ep": return .episode(id)
        case "ss": return .season(id)
        default: return nil
        }
    }
}
