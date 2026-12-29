import Foundation

enum DevToolCategory: String, Hashable {
    case generate = "Generate"
    case convert = "Convert"
    case maintain = "Maintenance"
}

/// Small, reach-for utilities surfaced in the Tools panel.
enum DevTool: String, CaseIterable, Identifiable {
    case uuid, timestamp, secret        // generate
    case base64, urlEncode, jwt, sha256, json   // convert
    case derivedData, watchman, npmCache, killNode, devCaches   // maintenance

    var id: String { rawValue }

    var category: DevToolCategory {
        switch self {
        case .uuid, .timestamp, .secret: return .generate
        case .base64, .urlEncode, .jwt, .sha256, .json: return .convert
        case .derivedData, .watchman, .npmCache, .killNode, .devCaches: return .maintain
        }
    }

    var title: String {
        switch self {
        case .uuid: return "UUID v4"
        case .timestamp: return "Unix timestamp"
        case .secret: return "Secret token"
        case .base64: return "Base64"
        case .urlEncode: return "URL encode"
        case .jwt: return "JWT decode"
        case .sha256: return "SHA-256"
        case .json: return "JSON format"
        case .derivedData: return "Review Xcode builds"
        case .watchman: return "Reset Watchman"
        case .npmCache: return "Review npm cache"
        case .killNode: return "Stop all Node processes"
        case .devCaches: return "Review dev caches"
        }
    }

    var subtitle: String {
        switch self {
        case .uuid: return "Generate & copy a v4 UUID"
        case .timestamp: return "Current epoch — seconds / ms"
        case .secret: return "32 random bytes, base64 (JWT secrets, keys)"
        case .base64: return "Encode / decode text"
        case .urlEncode: return "Percent-encode / decode text"
        case .jwt: return "Header + payload (no signature check)"
        case .sha256: return "Hex digest of any text"
        case .json: return "Pretty-print and validate"
        case .derivedData: return "Review build output · logs stay protected"
        case .watchman: return "Removes all Watchman watches across projects."
        case .npmCache: return "Inspect npm downloads in Storage"
        case .killNode: return "Stops Node for all projects in your account, including agents and builds."
        case .devCaches: return "Xcode, CocoaPods, npm, Homebrew… — shows size first"
        }
    }

    var icon: String {
        switch self {
        case .uuid: return "number"
        case .timestamp: return "clock"
        case .secret: return "key.horizontal"
        case .base64: return "textformat"
        case .urlEncode: return "link"
        case .jwt: return "rectangle.split.3x1"
        case .sha256: return "number.square"
        case .json: return "curlybraces"
        case .derivedData: return "trash"
        case .watchman: return "eye.trianglebadge.exclamationmark"
        case .npmCache: return "shippingbox"
        case .killNode: return "xmark.octagon"
        case .devCaches: return "internaldrive"
        }
    }

    var isDestructive: Bool { self == .killNode || self == .watchman }

    /// Converters that run both ways get an Encode / Decode switch.
    var hasDecodeMode: Bool { self == .base64 || self == .urlEncode }
}
