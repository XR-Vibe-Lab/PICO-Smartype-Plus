import Foundation

@main
enum UpdateCheck {
    static func main() throws {
        precondition(ReleaseVersion.isNewer("v0.2.18", than: "0.2.17"))
        precondition(ReleaseVersion.isNewer("1.0.0", than: "0.9.99"))
        precondition(ReleaseVersion.isNewer("1.0.1", than: "1"))
        precondition(!ReleaseVersion.isNewer("v0.2.17", than: "0.2.17"))
        precondition(!ReleaseVersion.isNewer("0.2.16", than: "0.2.17"))
        precondition(!ReleaseVersion.isNewer("v1.0.0-beta", than: "0.2.17"))
        precondition(!ReleaseVersion.isNewer("v-1.0.0", than: "0.2.17"))

        let release = try JSONDecoder().decode(
            GitHubRelease.self,
            from: Data(#"{"tag_name":"v0.2.18","html_url":"https://github.com/XR-Vibe-Lab/PICO-Smartype-Plus/releases/tag/v0.2.18"}"#.utf8)
        )
        precondition(release.tagName == "v0.2.18")
        precondition(release.htmlURL.host == "github.com")
        print("PASS: release version comparison and GitHub release decoding")
    }
}
