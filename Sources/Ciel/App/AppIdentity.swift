import Foundation

enum AppIdentity {
    static let bundleIdentifier = "app.mauriciopolvora.ciel"
    static let checksBundleIdentifier = bundleIdentifier + ".checks"
    static let commitKey = "CielGitCommit"

    static func version(_ info: [String: Any]? = Bundle.main.infoDictionary) -> String {
        "Version " + number(info)
    }
    static func number(_ info: [String: Any]? = Bundle.main.infoDictionary) -> String {
        let info = info ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? ""
        let build = info["CFBundleVersion"] as? String ?? ""
        let commit = (info[commitKey] as? String).map { " · \($0)" } ?? ""
        return "\(version) (\(build))\(commit)"
    }
}
