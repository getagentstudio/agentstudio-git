import Foundation

/// Selects how the destination worktree receives its filesystem contents.
public enum GitWorktreeForkMaterialization: String, Codable, CaseIterable, Hashable, Sendable {
    /// Strict APFS clone of the source worktree's filesystem.
    case copyOnWrite
    /// Clean checkout of captured HEAD with only the source's carried paths overlaid.
    case changesOnly
}

/// Controls which ignored roots a copy-on-write fork carries from its source worktree.
public enum GitIgnoredPathPolicy: Equatable, Hashable, Sendable {
    case copyAll
    case copyMatching([GitPathPattern])
}

extension GitIgnoredPathPolicy: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind
        case patterns
    }

    private enum Kind: String, Codable {
        case copyAll
        case copyMatching
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .copyAll:
            guard Set(try decoder.container(keyedBy: CopyRulePayloadKey.self).allKeys.map(\.stringValue)) == ["kind"]
            else {
                throw DecodingError.dataCorrupted(
                    DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "copyAll has no patterns")
                )
            }
            self = .copyAll
        case .copyMatching:
            guard
                Set(try decoder.container(keyedBy: CopyRulePayloadKey.self).allKeys.map(\.stringValue)) == [
                    "kind", "patterns",
                ]
            else {
                throw DecodingError.dataCorrupted(
                    DecodingError.Context(
                        codingPath: decoder.codingPath, debugDescription: "copyMatching requires patterns")
                )
            }
            self = .copyMatching(try container.decode([GitPathPattern].self, forKey: .patterns))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .copyAll:
            try container.encode(Kind.copyAll, forKey: .kind)
        case .copyMatching(let patterns):
            try container.encode(Kind.copyMatching, forKey: .kind)
            try container.encode(patterns, forKey: .patterns)
        }
    }
}

public struct GitWorktreeCopyRules: Codable, Equatable, Hashable, Sendable {
    public let ignoredPaths: GitIgnoredPathPolicy

    public init(ignoredPaths: GitIgnoredPathPolicy) {
        self.ignoredPaths = ignoredPaths
    }
}

public struct GitForkWorktreeRequest: Codable, Equatable, Hashable, Sendable {
    /// An existing main or linked worktree whose current filesystem state is captured.
    public let sourceWorktreePath: URL
    /// A nonexistent destination whose parent exists on the source's clone-capable APFS volume.
    public let destinationPath: URL
    public let mode: GitForkWorktreeMode
    public let materialization: GitWorktreeForkMaterialization
    public let copyRules: GitWorktreeCopyRules

    public init(
        sourceWorktreePath: URL,
        destinationPath: URL,
        mode: GitForkWorktreeMode,
        materialization: GitWorktreeForkMaterialization,
        copyRules: GitWorktreeCopyRules
    ) {
        self.sourceWorktreePath = sourceWorktreePath
        self.destinationPath = destinationPath
        self.mode = mode
        self.materialization = materialization
        self.copyRules = copyRules
    }
}

public struct GitForkWorktreeResult: Codable, Equatable, Hashable, Sendable {
    public let worktree: GitWorktreeSnapshot
    public let materialization: GitWorktreeMaterializationResult

    public init(worktree: GitWorktreeSnapshot, materialization: GitWorktreeMaterializationResult) {
        self.worktree = worktree
        self.materialization = materialization
    }
}

/// The explicitly tagged materialization evidence returned with a successful fork.
public enum GitWorktreeMaterializationResult: Equatable, Hashable, Sendable {
    case copyOnWrite(GitWorktreeMaterializationReport)
    case changesOnly(GitChangesOnlyMaterializationReport)
}

extension GitWorktreeMaterializationResult: Codable {
    private enum CodingKeys: String, CodingKey, CaseIterable {
        case kind
        case clonedRegularFileCount
        case createdDirectoryCount
        case recreatedSymbolicLinkCount
        case preservedHardLinkCount
        case preservedGitRepositoryCount
        case recreatedFIFOCount
        case logicalRegularFileBytes
        case skippedEntries
        case normalizedEntries
        case ignoredIncludedPatterns
        case ignoredExcludedCount
        case ignoredPrunedSubtrees
        case nestedWorktreesSkipped
        case sourceState
        case submodulesNotAtStart
        case trackedChanges
        case untrackedFiles
        case ignoredExcluded
        case largeFiles
    }

    private enum Kind: String, Codable {
        case copyOnWrite
        case changesOnly
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .copyOnWrite:
            var expectedKeys: Set<CodingKeys> = [
                .kind, .clonedRegularFileCount, .createdDirectoryCount, .recreatedSymbolicLinkCount,
                .preservedHardLinkCount, .preservedGitRepositoryCount, .recreatedFIFOCount,
                .logicalRegularFileBytes, .skippedEntries, .normalizedEntries, .ignoredIncludedPatterns,
                .ignoredExcludedCount, .nestedWorktreesSkipped, .sourceState, .submodulesNotAtStart,
            ]
            if container.contains(.largeFiles) {
                expectedKeys.insert(.largeFiles)
            }
            if container.contains(.ignoredPrunedSubtrees) {
                expectedKeys.insert(.ignoredPrunedSubtrees)
            }
            guard Set(container.allKeys) == expectedKeys else {
                throw Self.invalidPayload(decoder)
            }
            self = .copyOnWrite(try GitWorktreeMaterializationReport(from: decoder))
        case .changesOnly:
            let expectedKeys: Set<CodingKeys> = [
                .kind, .trackedChanges, .untrackedFiles, .ignoredExcluded, .largeFiles,
            ]
            guard Set(container.allKeys) == expectedKeys else {
                throw Self.invalidPayload(decoder)
            }
            let trackedChanges = try container.decode(Int.self, forKey: .trackedChanges)
            let untrackedFiles = try container.decode(Int.self, forKey: .untrackedFiles)
            guard trackedChanges >= 0, untrackedFiles >= 0,
                try container.decode(Bool.self, forKey: .ignoredExcluded)
            else {
                throw Self.invalidPayload(decoder)
            }
            self = .changesOnly(
                GitChangesOnlyMaterializationReport(
                    trackedChanges: trackedChanges,
                    untrackedFiles: untrackedFiles,
                    largeFiles: try container.decode(GitLargeFileFill.self, forKey: .largeFiles)
                )
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .copyOnWrite(let report):
            guard
                GitWorktreeMaterializationReport.validIgnoredExclusion(
                    count: report.ignoredExcludedCount, prunedRoots: report.ignoredPrunedSubtrees
                )
            else {
                throw EncodingError.invalidValue(
                    report,
                    EncodingError.Context(
                        codingPath: encoder.codingPath,
                        debugDescription: "ignored exclusion count and pruned roots disagree"
                    ))
            }
            try container.encode(Kind.copyOnWrite, forKey: .kind)
            try container.encode(report.clonedRegularFileCount, forKey: .clonedRegularFileCount)
            try container.encode(report.createdDirectoryCount, forKey: .createdDirectoryCount)
            try container.encode(report.recreatedSymbolicLinkCount, forKey: .recreatedSymbolicLinkCount)
            try container.encode(report.preservedHardLinkCount, forKey: .preservedHardLinkCount)
            try container.encode(report.preservedGitRepositoryCount, forKey: .preservedGitRepositoryCount)
            try container.encode(report.recreatedFIFOCount, forKey: .recreatedFIFOCount)
            try container.encode(report.logicalRegularFileBytes, forKey: .logicalRegularFileBytes)
            try container.encode(report.skippedEntries, forKey: .skippedEntries)
            try container.encode(report.normalizedEntries, forKey: .normalizedEntries)
            try container.encode(report.ignoredIncludedPatterns, forKey: .ignoredIncludedPatterns)
            try container.encode(report.ignoredExcludedCount, forKey: .ignoredExcludedCount)
            if !report.ignoredPrunedSubtrees.isEmpty {
                try container.encode(report.ignoredPrunedSubtrees, forKey: .ignoredPrunedSubtrees)
            }
            try container.encode(report.nestedWorktreesSkipped, forKey: .nestedWorktreesSkipped)
            try container.encode(report.sourceState, forKey: .sourceState)
            try container.encode(report.submodulesNotAtStart, forKey: .submodulesNotAtStart)
            try container.encodeIfPresent(report.largeFiles, forKey: .largeFiles)
        case .changesOnly(let report):
            try container.encode(Kind.changesOnly, forKey: .kind)
            try container.encode(report.trackedChanges, forKey: .trackedChanges)
            try container.encode(report.untrackedFiles, forKey: .untrackedFiles)
            try container.encode(report.ignoredExcluded, forKey: .ignoredExcluded)
            try container.encode(report.largeFiles, forKey: .largeFiles)
        }
    }

    private static func invalidPayload(_ decoder: Decoder) -> DecodingError {
        .dataCorrupted(
            DecodingError.Context(
                codingPath: decoder.codingPath,
                debugDescription: "materialization result payload does not match its kind"
            ))
    }
}

/// Net changes carried into a clean HEAD checkout. Ignored files are always excluded.
public struct GitChangesOnlyMaterializationReport: Codable, Equatable, Hashable, Sendable {
    public let trackedChanges: Int
    public let untrackedFiles: Int
    public let ignoredExcluded: Bool
    public let largeFiles: GitLargeFileFill

    public init(trackedChanges: Int, untrackedFiles: Int, largeFiles: GitLargeFileFill) {
        self.trackedChanges = trackedChanges
        self.untrackedFiles = untrackedFiles
        ignoredExcluded = true
        self.largeFiles = largeFiles
    }

    private enum CodingKeys: String, CodingKey {
        case trackedChanges
        case untrackedFiles
        case ignoredExcluded
        case largeFiles
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let trackedChanges = try container.decode(Int.self, forKey: .trackedChanges)
        let untrackedFiles = try container.decode(Int.self, forKey: .untrackedFiles)
        guard trackedChanges >= 0, untrackedFiles >= 0,
            try container.decode(Bool.self, forKey: .ignoredExcluded)
        else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "changes-only counts must be nonnegative and ignored files excluded"
                ))
        }
        self.trackedChanges = trackedChanges
        self.untrackedFiles = untrackedFiles
        ignoredExcluded = true
        largeFiles = try container.decode(GitLargeFileFill.self, forKey: .largeFiles)
    }

    public func encode(to encoder: Encoder) throws {
        guard trackedChanges >= 0, untrackedFiles >= 0, ignoredExcluded else {
            throw EncodingError.invalidValue(
                self,
                EncodingError.Context(
                    codingPath: encoder.codingPath,
                    debugDescription: "changes-only counts must be nonnegative and ignored files excluded"
                )
            )
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(trackedChanges, forKey: .trackedChanges)
        try container.encode(untrackedFiles, forKey: .untrackedFiles)
        try container.encode(true, forKey: .ignoredExcluded)
        try container.encode(largeFiles, forKey: .largeFiles)
    }

}

/// Whether a copy-on-write fork kept its source exactly as it was or reset it to another start.
public enum GitForkSourceState: String, Codable, CaseIterable, Hashable, Sendable {
    /// The start was the captured `HEAD`: uncommitted, untracked, and conflicted files came along.
    case asIs
    /// The start was another commit: tracked files and the index are that commit's; work in progress was left out.
    case reset
}

public struct GitWorktreeMaterializationSkippedEntry: Codable, Equatable, Hashable, Sendable {
    /// Path relative to the worktree root; never absolute.
    public let relativePath: String
    public let kind: GitWorktreeFilesystemEntryKind
    public let reason: GitWorktreeMaterializationSkipReason

    public init(
        relativePath: String,
        kind: GitWorktreeFilesystemEntryKind,
        reason: GitWorktreeMaterializationSkipReason
    ) {
        self.relativePath = relativePath
        self.kind = kind
        self.reason = reason
    }
}

public struct GitWorktreeMaterializationNormalizedEntry: Codable, Equatable, Hashable, Sendable {
    /// Path relative to the worktree root; never absolute.
    public let relativePath: String
    public let attribute: GitWorktreeMetadataAttribute
    public let reason: GitWorktreeMetadataNormalizationReason

    public init(
        relativePath: String,
        attribute: GitWorktreeMetadataAttribute,
        reason: GitWorktreeMetadataNormalizationReason
    ) {
        self.relativePath = relativePath
        self.attribute = attribute
        self.reason = reason
    }
}

public enum GitWorktreeFilesystemEntryKind: String, Codable, CaseIterable, Sendable {
    case directory
    case regularFile
    case symbolicLink
    case fifo
    case unixSocket
    case characterDevice
    case blockDevice
    case unknown
}

public enum GitWorktreeMaterializationSkipReason: String, Codable, CaseIterable, Sendable {
    /// A socket pathname names a live endpoint, not data; recreating it would not recreate a listener.
    case unixSocketNotReproducible
}

public enum GitWorktreeMetadataAttribute: String, Codable, CaseIterable, Sendable {
    case ownerUser
    case ownerGroup
    case setUserIDBit
    case setGroupIDBit
}

public enum GitWorktreeMetadataNormalizationReason: String, Codable, CaseIterable, Sendable {
    /// An unprivileged caller cannot assign the source owner, so the destination belongs to the caller.
    case ownershipNotAssignable
    /// APFS clears setuid/setgid on a cloned regular file.
    case clearedByCopyOnWriteClone
}

/// Up-front availability of Worktree Fork from host, volume, and File Provider facts only. It never walks
/// the source, so dataless content and Git topology are still decided by `forkWorktree`, whose rejection
/// stays authoritative even after `.available`.
public enum GitWorktreeForkEligibility: Equatable, Hashable, Sendable {
    case available
    case unavailable(GitWorktreeForkRejectionReason)
}

extension GitWorktreeForkEligibility: Codable {
    private enum CodingKeys: String, CodingKey {
        case state
        case reason
    }

    private enum State: String, Codable {
        case available
        case unavailable
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(State.self, forKey: .state) {
        case .available:
            guard !container.contains(.reason) else {
                throw DecodingError.dataCorrupted(
                    DecodingError.Context(
                        codingPath: decoder.codingPath,
                        debugDescription: "available fork eligibility must not carry a reason"
                    ))
            }
            self = .available
        case .unavailable:
            self = .unavailable(try container.decode(GitWorktreeForkRejectionReason.self, forKey: .reason))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .available:
            try container.encode(State.available, forKey: .state)
        case .unavailable(let reason):
            try container.encode(State.unavailable, forKey: .state)
            try container.encode(reason, forKey: .reason)
        }
    }
}

/// Dynamic keys ensure unknown payload keys are rejected, rather than hidden by an enum container.
private struct CopyRulePayloadKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}
