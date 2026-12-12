import Foundation

struct GitHubRelease: Decodable {
    let tagName: String
    let htmlURL: URL

    private enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlURL = "html_url"
    }
}

enum ReleaseVersion {
    static func isNewer(_ releaseTag: String, than currentVersion: String) -> Bool {
        guard let release = components(from: releaseTag),
              let current = components(from: currentVersion)
        else { return false }

        for index in 0..<max(release.count, current.count) {
            let remote = index < release.count ? release[index] : 0
            let local = index < current.count ? current[index] : 0
            if remote != local { return remote > local }
        }
        return false
    }

    private static func components(from version: String) -> [Int]? {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        let numeric = trimmed.hasPrefix("v") ? String(trimmed.dropFirst()) : trimmed
        let values = numeric.split(separator: ".", omittingEmptySubsequences: false)
        guard !values.isEmpty else { return nil }
        let components = values.compactMap { Int($0) }
        guard components.count == values.count, components.allSatisfy({ $0 >= 0 }) else { return nil }
        return components
    }
}
