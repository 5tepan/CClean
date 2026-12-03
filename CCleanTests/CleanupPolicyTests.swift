import Foundation
import Testing

struct CleanupPolicyTests {
    private let home = URL(filePath: "/Users/demo", directoryHint: .isDirectory)
    private let build = "Library/Developer/Xcode/DerivedData/Atlas-demo/Build"
    private let index = "Library/Developer/Xcode/DerivedData/Atlas-demo/Index.noindex"
    private let scratch = "Library/Caches/CCleanDemo/preview.tmp"
    private var complete: CleanupPolicy.Evidence {
        .init(
            reportComplete: true, writeAccessConfirmed: true, scope: .verifiedLocal,
            identity: .unchanged, activity: .idle, ownershipConfirmed: true, contentsConfirmed: true
        )
    }

    @Test
    func builtInRulesIdentifyBothRiskyCategories() {
        for (path, id) in [(build, "xcode.derived-data.build"), (index, "xcode.derived-data.index")] {
            let result = evaluate(entry(path), evidence: complete)
            guard case .eligible(let rule) = result else {
                Issue.record("Expected a recognized rule")
                continue
            }
            #expect(rule.id == id)
            #expect(rule.version == 1)
            #expect(result.status == .needsAttention)
            #expect(result.canReview)
        }
    }

    @Test
    func demoCanMoveStandardSampleButLivePolicyHasNoDemoRule() {
        let item = entry(scratch, category: .file)
        let demo = CleanupPolicy.assessDemo(item, within: home, home: home, evidence: complete)
        #expect(demo.status == .canMove)
        #expect(demo.canReview)
        let live = evaluate(item, evidence: complete)
        expectBlocker(.unknownOrigin, in: live)
    }

    @Test
    func ordinaryAnalyzerNeverApprovesRecognizedPaths() {
        let item = entry(build)
        for complete in [true, false] {
            let result = evaluate(item, evidence: .init(reportComplete: complete))
            expectBlocker(complete ? .readOnly : .incompleteReport, in: result)
            #expect(result.additionalContext != nil)
        }
    }

    @Test
    func protectedPathsDoNotQualifyEvenWithPositiveEvidence() {
        for path in [
            "Documents/Build", "Desktop/Index.noindex", "Pictures/Photos Library.photoslibrary",
            "Library/Mail/V10", "Library/Safari/Profiles", "Library/Group Containers/shared",
            "Library/Containers/com.example", "Library/Application Support/Browser",
            "Library/Mobile Documents/project", "Backups/Build",
        ] {
            expectBlocker(.protectedLocation, in: evaluate(entry(path), evidence: complete))
        }
        let root = URL(filePath: "/", directoryHint: .isDirectory)
        let system = ScanReport.Entry(
            url: root.appending(path: "System/Library/Caches/Build"), category: .folder, bytes: 42, status: .counted)
        expectBlocker(
            .protectedLocation, in: CleanupPolicy.assess(system, within: root, home: home, evidence: complete))
    }

    @Test
    func pathMustMatchScopeByComponentsRatherThanByNameOrPrefix() {
        for path in [
            "Build", "Library/Caches/Atlas-demo/Build",
            "Library/Developer/Xcode/DerivedData-extra/Atlas-demo/Build",
            "Library/Developer/Xcode/DerivedData/Atlas-demo",
            "Library/Developer/Xcode/DerivedData/Atlas-demo/Build/Index.noindex",
            "Library/Developer/Xcode/DerivedData/Atlas-demo/Build-output",
        ] {
            expectBlocker(.unknownOrigin, in: evaluate(entry(path), evidence: complete))
        }
        let item = entry(build)
        let similar = home.appending(path: "Library/Developer/Xcode/Derived")
        expectBlocker(
            .outsideSelection, in: CleanupPolicy.assess(item, within: similar, home: home, evidence: complete))
        expectBlocker(
            .outsideSelection, in: CleanupPolicy.assess(item, within: item.url, home: home, evidence: complete))
        expectBlocker(.unknownOrigin, in: CleanupPolicy.assess(item, within: home, home: nil, evidence: complete))
        let remote = ScanReport.Entry(
            url: URL(string: "file://example.com/Users/demo/\(build)")!, category: .folder, bytes: 42, status: .counted)
        expectBlocker(.outsideSelection, in: evaluate(remote, evidence: complete))
    }

    @Test
    func wrongTypesAndUnreadableOrPartialRowsDoNotQualify() {
        for category: ScanReport.Entry.Category in [.file, .link, .unknown, .other] {
            expectBlocker(.unsupportedType, in: evaluate(entry(build, category: category), evidence: complete))
        }
        for status: ScanReport.Entry.Status in [.partial, .skipped(.accessDenied), .skipped(.otherVolume)] {
            expectBlocker(.incompleteReport, in: evaluate(entry(build, status: status), evidence: complete))
        }
        expectBlocker(.incompleteReport, in: evaluate(entry(build, bytes: nil), evidence: complete))
    }

    @Test
    func changedItemAndActiveUseAreSpecificBlockers() {
        var facts = complete
        facts.identity = .changed
        expectBlocker(.changedItem, in: evaluate(entry(build), evidence: facts))
        facts = complete
        facts.activity = .active
        expectBlocker(.activeUse, in: evaluate(entry(build), evidence: facts))
        facts = complete
        facts.scope = .outside
        expectBlocker(.outsideSelection, in: evaluate(entry(build), evidence: facts))
    }

    @Test
    func onlyAllPositiveEvidenceCanAuthorizeFolderReview() {
        var accepted = 0
        for report in [false, true] {
            for access in [false, true] {
                for scope: CleanupPolicy.Evidence.Scope in [.unknown, .verifiedLocal, .outside] {
                    for identity: CleanupPolicy.Evidence.Identity in [.unknown, .unchanged, .changed] {
                        for activity: CleanupPolicy.Evidence.Activity in [.unknown, .idle, .active] {
                            for ownership in [false, true] {
                                for contents in [false, true] {
                                    let facts = CleanupPolicy.Evidence(
                                        reportComplete: report, writeAccessConfirmed: access, scope: scope,
                                        identity: identity, activity: activity, ownershipConfirmed: ownership,
                                        contentsConfirmed: contents
                                    )
                                    let expected =
                                        report && access && scope == .verifiedLocal
                                        && identity == .unchanged && activity == .idle && ownership && contents
                                    let verdict = evaluate(entry(build), evidence: facts)
                                    #expect(verdict.canReview == expected)
                                    if verdict.canReview { accepted += 1 }
                                }
                            }
                        }
                    }
                }
            }
        }
        #expect(accepted == 1)
    }

    private func evaluate(_ entry: ScanReport.Entry, evidence: CleanupPolicy.Evidence) -> CleanupAssessment {
        CleanupPolicy.assess(entry, within: home, home: home, evidence: evidence)
    }

    private func entry(
        _ relative: String, category: ScanReport.Entry.Category = .folder, bytes: Int64? = 42,
        status: ScanReport.Entry.Status = .counted
    ) -> ScanReport.Entry {
        .init(url: home.appending(path: relative), category: category, bytes: bytes, status: status)
    }

    private func expectBlocker(_ expected: CleanupAssessment.Blocker, in result: CleanupAssessment) {
        guard case .viewOnly(let actual, _) = result else {
            Issue.record("Result should be view only")
            return
        }
        #expect(actual == expected)
        #expect(!result.canReview)
    }
}
