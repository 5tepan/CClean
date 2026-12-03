import Foundation

struct CleanupRule: Sendable {
    enum Scope: Sendable {
        case xcodeDerivedData(projectChild: String)
        case xcodeModuleCache
        case swiftPMRepositoryCache
        #if DEBUG
            case demoScratchFile
        #endif

        func matches(_ relativePath: ArraySlice<Substring>) -> Bool {
            switch self {
            case .xcodeDerivedData(let projectChild):
                relativePath.count == 6
                    && relativePath.starts(with: ["Library", "Developer", "Xcode", "DerivedData"])
                    && relativePath.last == Substring(projectChild)
            case .xcodeModuleCache:
                relativePath.elementsEqual(["Library", "Developer", "Xcode", "DerivedData", "ModuleCache.noindex"])
            case .swiftPMRepositoryCache:
                relativePath.elementsEqual(["Library", "Caches", "org.swift.swiftpm", "repositories"])
            #if DEBUG
                case .demoScratchFile:
                    relativePath.elementsEqual(["Library", "Caches", "CCleanDemo", "preview.tmp"])
            #endif
            }
        }
    }

    enum Risk: Sendable {
        case standard
        case needsAttention
    }

    let id: String
    let version: Int
    let scope: Scope
    let category: ScanReport.Entry.Category
    let risk: Risk
    let explanation: LocalizedStringResource
}

enum CleanupAssessment: Sendable {
    enum Status {
        case canMove
        case needsAttention
        case viewOnly

        var title: LocalizedStringResource {
            switch self {
            case .canMove: "Can Move to Trash"
            case .needsAttention: "Needs Attention"
            case .viewOnly: "View Only"
            }
        }

        var symbol: String {
            switch self {
            case .canMove: "checkmark.circle"
            case .needsAttention: "exclamationmark.triangle"
            case .viewOnly: "lock"
            }
        }
    }

    enum Blocker: Sendable {
        case protectedLocation, unsupportedType, unknownOrigin, incompleteReport
        case readOnly, outsideSelection, unverifiedScope, changedItem, unverifiedIdentity
        case activeUse, unverifiedActivity, unverifiedOwnership, unverifiedContents

        var explanation: LocalizedStringResource {
            switch self {
            case .protectedLocation: "Personal, app, and system data are excluded from cleanup."
            case .unsupportedType: "Cleanup rules do not support this item type."
            case .unknownOrigin: "No cleanup rule establishes where this item came from."
            case .incompleteReport: "The scan is unfinished or some items could not be verified."
            case .readOnly: "The analyzer has read-only access. This item cannot be moved from here."
            case .outsideSelection: "This item is outside the selected folder."
            case .unverifiedScope: "The item’s physical location inside the selected folder is unverified."
            case .changedItem: "This item changed after scanning."
            case .unverifiedIdentity: "The current item could not be matched to the scan."
            case .activeUse: "An app or process is using this item."
            case .unverifiedActivity: "It is unclear whether an app or process is using this item."
            case .unverifiedOwnership: "The app that owns this data is unverified."
            case .unverifiedContents: "The purpose of this folder’s contents is unverified."
            }
        }
    }

    case viewOnly(Blocker, rule: CleanupRule? = nil)
    case eligible(CleanupRule)

    var status: Status {
        switch self {
        case .viewOnly: .viewOnly
        case .eligible(let rule): rule.risk == .standard ? .canMove : .needsAttention
        }
    }

    var explanation: LocalizedStringResource {
        switch self {
        case .viewOnly(let blocker, _): blocker.explanation
        case .eligible(let rule): rule.explanation
        }
    }

    var additionalContext: LocalizedStringResource? {
        guard case .viewOnly(_, let rule?) = self else { return nil }
        switch rule.scope {
        case .xcodeDerivedData, .xcodeModuleCache:
            return "This path resembles an Xcode cache. Its contents are not approved for cleanup."
        case .swiftPMRepositoryCache:
            return "This path resembles the SwiftPM repository cache. Its contents are not approved for cleanup."
        #if DEBUG
            case .demoScratchFile:
                return nil
        #endif
        }
    }

    var recoveryCost: LocalizedStringResource? {
        guard case .viewOnly(_, let rule?) = self else { return nil }
        return rule.explanation
    }

    var canReview: Bool {
        if case .eligible = self { return true }
        return false
    }
}

enum CleanupPolicy {
    struct Evidence: Sendable {
        enum Scope: Sendable {
            case unknown, verifiedLocal, outside
        }

        enum Identity: Sendable {
            case unknown, unchanged, changed
        }

        enum Activity: Sendable {
            case unknown, idle, active
        }

        let reportComplete: Bool
        var writeAccessConfirmed = false
        var scope: Scope = .unknown
        var identity: Identity = .unknown
        var activity: Activity = .unknown
        var ownershipConfirmed = false
        var contentsConfirmed = false
    }

    private static let rules = [
        CleanupRule(
            id: "xcode.derived-data.build",
            version: 1,
            scope: .xcodeDerivedData(projectChild: "Build"),
            category: .folder,
            risk: .needsAttention,
            explanation: "Xcode will rebuild this cache. The next build may take longer."
        ),
        CleanupRule(
            id: "xcode.derived-data.index",
            version: 1,
            scope: .xcodeDerivedData(projectChild: "Index.noindex"),
            category: .folder,
            risk: .needsAttention,
            explanation: "Xcode will recreate the index. Search and completion may be limited while it works."
        ),
        CleanupRule(
            id: "xcode.module-cache",
            version: 1,
            scope: .xcodeModuleCache,
            category: .folder,
            risk: .needsAttention,
            explanation: "Xcode recompiles cached modules. The next build may take longer."
        ),
        CleanupRule(
            id: "swiftpm.repository-cache",
            version: 1,
            scope: .swiftPMRepositoryCache,
            category: .folder,
            risk: .needsAttention,
            explanation: "SwiftPM may need to download dependencies again. Offline builds may fail until then."
        ),
    ]

    #if DEBUG
        private static let demoRule = CleanupRule(
            id: "demo.temporary-preview",
            version: 1,
            scope: .demoScratchFile,
            category: .file,
            risk: .standard,
            explanation: "This sample is a temporary preview that can be recreated."
        )
    #endif

    static func assess(
        _ entry: ScanReport.Entry,
        within selectedFolder: URL,
        home: URL?,
        evidence: Evidence
    ) -> CleanupAssessment {
        assess(entry, within: selectedFolder, home: home, evidence: evidence, rules: rules)
    }

    #if DEBUG
        static func assessDemo(
            _ entry: ScanReport.Entry,
            within selectedFolder: URL,
            home: URL,
            evidence: Evidence
        ) -> CleanupAssessment {
            assess(entry, within: selectedFolder, home: home, evidence: evidence, rules: rules + [demoRule])
        }
    #endif

    private static func assess(
        _ entry: ScanReport.Entry,
        within selectedFolder: URL,
        home: URL?,
        evidence: Evidence,
        rules: [CleanupRule]
    ) -> CleanupAssessment {
        guard let item = components(of: entry.url), let selected = components(of: selectedFolder),
            item.count > selected.count, item.starts(with: selected), evidence.scope != .outside
        else { return .viewOnly(.outsideSelection) }

        let homeComponents = home.flatMap { components(of: $0) }
        let relative = homeComponents.flatMap { root in
            item.starts(with: root) ? item.dropFirst(root.count) : nil
        }
        if isProtected(item: item, relativeToHome: relative) {
            return .viewOnly(.protectedLocation)
        }

        guard entry.category == .folder || entry.category == .file else {
            return .viewOnly(.unsupportedType)
        }
        guard let relative, let rule = rules.first(where: { $0.scope.matches(relative) }) else {
            return .viewOnly(.unknownOrigin)
        }

        // A path match supplies context. Eligibility requires independent evidence for each check.
        let blocker = blockingCondition(entry, rule: rule, evidence: evidence)
        if let blocker {
            return .viewOnly(blocker, rule: rule)
        }
        return .eligible(rule)
    }

    private static func blockingCondition(
        _ entry: ScanReport.Entry,
        rule: CleanupRule,
        evidence: Evidence
    ) -> CleanupAssessment.Blocker? {
        guard entry.category == rule.category else { return .unsupportedType }
        guard evidence.reportComplete, case .counted = entry.status, entry.bytes != nil else {
            return .incompleteReport
        }
        guard evidence.identity != .changed else { return .changedItem }
        guard evidence.activity != .active else { return .activeUse }
        guard evidence.writeAccessConfirmed else { return .readOnly }
        guard evidence.scope == .verifiedLocal else { return .unverifiedScope }
        guard evidence.identity == .unchanged else { return .unverifiedIdentity }
        guard evidence.activity == .idle else { return .unverifiedActivity }
        guard evidence.ownershipConfirmed else { return .unverifiedOwnership }
        if rule.category == .folder && !evidence.contentsConfirmed {
            return .unverifiedContents
        }
        return nil
    }

    private static func components(of url: URL) -> [Substring]? {
        let path = url.path(percentEncoded: false)
        guard url.isFileURL, url.host()?.isEmpty != false, path.first == "/" else { return nil }
        let parts = path.split(separator: "/")
        guard !parts.contains("."), !parts.contains("..") else { return nil }
        return parts
    }

    private static func isProtected(item: [Substring], relativeToHome: ArraySlice<Substring>?) -> Bool {
        switch item.first?.lowercased() {
        case "system", "library", "applications", "bin", "sbin", "usr": return true
        default: break
        }

        guard let relative = relativeToHome else { return false }
        switch relative.first?.lowercased() {
        case "desktop", "documents", "downloads", "movies", "music", "pictures", "backups": return true
        case "library":
            switch relative.dropFirst().first?.lowercased() {
            case "application support", "containers", "group containers", "mail", "messages",
                "mobile documents", "preferences", "safari":
                return true
            default: return false
            }
        default: return false
        }
    }
}
