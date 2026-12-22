import Foundation

struct AppUpdate: Equatable {
    let version: String
    let downloadURL: URL
    private static let repo = "jaitak2121-spec/Orion"
    private static let assetName = "Orion-Mac.zip"

    static func check(installed: String) async throws -> AppUpdate? {
        let endpoint = URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!
        var request = URLRequest(url: endpoint, timeoutInterval: 8)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Orion-Mac", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 256 * 1024 else {
            throw URLError(.badServerResponse)
        }
        return try parse(data, installed: installed)
    }

    static func parse(_ data: Data, installed: String) throws -> AppUpdate? {
        struct Release: Decodable {
            struct Asset: Decodable {
                let name: String
                let state: String
                let browser_download_url: String
            }
            let tag_name: String
            let draft: Bool
            let prerelease: Bool
            let assets: [Asset]
        }
        let release = try JSONDecoder().decode(Release.self, from: data)
        let tag = release.tag_name
        let version = String(tag.dropFirst())
        guard !release.draft, !release.prerelease, tag.hasPrefix("v"),
              let newer = components(version), let current = components(installed),
              current.lexicographicallyPrecedes(newer) else { return nil }
        let expected = "https://github.com/\(repo)/releases/download/\(tag)/\(assetName)"
        guard release.assets.contains(where: {
            $0.name == assetName && $0.state == "uploaded" && $0.browser_download_url == expected
        }), let url = URL(string: expected) else { return nil }
        return AppUpdate(version: version, downloadURL: url)
    }

    private static func components(_ version: String) -> [Int]? {
        guard version.range(of: #"\A(?:0|[1-9][0-9]{0,8})(?:\.(?:0|[1-9][0-9]{0,8})){2}\z"#,
                            options: .regularExpression) != nil else { return nil }
        return version.split(separator: ".").compactMap { Int($0) }
    }
}
