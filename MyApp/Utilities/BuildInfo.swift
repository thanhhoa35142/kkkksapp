import Foundation

/// Which source commit this build came from, so the backend error monitor can
/// map a crash or API error back to code.
///
/// The commit is the `PHGitCommit` Info.plist key, which is `$(PH_GIT_COMMIT)`.
/// That build setting is empty unless the build passes it:
///
///     xcodebuild … PH_GIT_COMMIT=$(git rev-parse --short=12 HEAD)
///
/// Local Xcode builds leave it empty and send nothing.
enum BuildInfo {
    /// Short hex commit of this build, nil when the build was not stamped.
    static var gitCommit: String? {
        normalized(Bundle.main.infoDictionary?["PHGitCommit"] as? String)
    }

    /// The commit to attach to a MetricKit diagnostic. MetricKit delivers a
    /// payload on a later launch, possibly after an update, so the running
    /// build's commit only describes the crashing build when the build
    /// numbers match.
    static func gitCommit(forBuild build: String) -> String? {
        guard build == Bundle.main.infoDictionary?["CFBundleVersion"] as? String else { return nil }
        return gitCommit
    }

    /// Accepts 7 to 40 hex characters; anything else (empty, an unexpanded
    /// `$(PH_GIT_COMMIT)`, a typo) means "unknown".
    static func normalized(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard (7...40).contains(text.count), text.allSatisfy(\.isHexDigit) else { return nil }
        return text
    }
}
