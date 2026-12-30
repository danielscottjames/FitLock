import Foundation

/// A small, explicit allowlist for the owner's apps, not arbitrary URL execution.
enum ReturnDestination: String, Codable, CaseIterable, Identifiable {
    case reddit, instagram, x, facebook, youtube
    var id: String { rawValue }
    var title: String {
        switch self {
        case .reddit: "Reddit"
        case .instagram: "Instagram"
        case .x: "X"
        case .facebook: "Facebook"
        case .youtube: "YouTube"
        }
    }
    // App-owned schemes are best-effort and must be checked on the installed
    // versions. UIKit's completion result determines whether to try the fallback.
    var launchURL: URL {
        let value: String
        switch self {
        case .reddit: value = "reddit://"
        case .instagram: value = "instagram://app"
        case .x: value = "twitter://timeline"
        case .facebook: value = "fb://feed"
        case .youtube: value = "youtube://"
        }
        return URL(string: value)!
    }
    var universalURL: URL {
        let value: String
        switch self {
        case .reddit: value = "https://www.reddit.com/"
        case .instagram: value = "https://www.instagram.com/"
        case .x: value = "https://x.com/home"
        case .facebook: value = "https://www.facebook.com/"
        case .youtube: value = "https://www.youtube.com/"
        }
        return URL(string: value)!
    }
}
