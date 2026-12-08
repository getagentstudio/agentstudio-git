import Foundation

/// What a successful fork created, plus the entries it intentionally did not reproduce exactly.
/// A skipped entry has no destination node; a normalized entry exists with reported metadata loss.
public struct GitWorktreeMaterializationReport: Codable, Equatable, Hashable, Sendable {
    public let clonedRegularFileCount: Int
    public let createdDirectoryCount: Int
    public let recreatedSymbolicLinkCount: Int
    /// Destination paths realized as hard links to an already-cloned member of the same source inode group.
    public let preservedHardLinkCount: Int
    /// Initialized submodules given destination-owned administration. An independent repository inside the
    /// tree is copied with the ordinary content and not counted here.
    public let preservedGitRepositoryCount: Int
    public let recreatedFIFOCount: Int
    public let logicalRegularFileBytes: Int64
    public let skippedEntries: [GitWorktreeMaterializationSkippedEntry]
    public let normalizedEntries: [GitWorktreeMaterializationNormalizedEntry]
    public let ignoredIncludedPatterns: [String]
    /// Exact number of excluded walked paths when every subtree was enumerated; nil after subtree pruning.
    public let ignoredExcludedCount: Int?
    /// Sorted repository-relative ignored directory paths whose descendants were not inspected.
    public let ignoredPrunedSubtrees: [String]
    public let nestedWorktreesSkipped: [String]
    public let sourceState: GitForkSourceState
    /// Submodules the start has whose copied checkout is not at the start's commit: at another commit, or not
    /// initialized (new at the start). Their checkouts are left as copied. Always empty for an as-is copy.
    public let submodulesNotAtStart: [String]
    /// The local-store fill of the start's Git LFS pointers. Present exactly for a reset copy.
    public let largeFiles: GitLargeFileFill?

    public init(
        clonedRegularFileCount: Int,
        createdDirectoryCount: Int,
        recreatedSymbolicLinkCount: Int,
        preservedHardLinkCount: Int,
        preservedGitRepositoryCount: Int,
        recreatedFIFOCount: Int,
        logicalRegularFileBytes: Int64,
        skippedEntries: [GitWorktreeMaterializationSkippedEntry],
        normalizedEntries: [GitWorktreeMaterializationNormalizedEntry],
        ignoredIncludedPatterns: [String],
        ignoredExcludedCount: Int?,
        ignoredPrunedSubtrees: [String] = [],
        nestedWorktreesSkipped: [String],
        sourceState: GitForkSourceState,
        submodulesNotAtStart: [String],
        largeFiles: GitLargeFileFill?
    ) {
        self.clonedRegularFileCount = clonedRegularFileCount
        self.createdDirectoryCount = createdDirectoryCount
        self.recreatedSymbolicLinkCount = recreatedSymbolicLinkCount
        self.preservedHardLinkCount = preservedHardLinkCount
        self.preservedGitRepositoryCount = preservedGitRepositoryCount
        self.recreatedFIFOCount = recreatedFIFOCount
        self.logicalRegularFileBytes = logicalRegularFileBytes
        self.skippedEntries = skippedEntries
        self.normalizedEntries = normalizedEntries
        self.ignoredIncludedPatterns = ignoredIncludedPatterns
        self.ignoredExcludedCount = ignoredExcludedCount
        self.ignoredPrunedSubtrees = ignoredPrunedSubtrees
        self.nestedWorktreesSkipped = nestedWorktreesSkipped
        self.sourceState = sourceState
        self.submodulesNotAtStart = submodulesNotAtStart
        self.largeFiles = largeFiles
    }

    private enum CodingKeys: String, CodingKey {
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
        case largeFiles
    }

    /// An as-is copy reports no submodule drift and no fill; a reset copy always reports its fill.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let sourceState = try container.decode(GitForkSourceState.self, forKey: .sourceState)
        let submodulesNotAtStart = try container.decode([String].self, forKey: .submodulesNotAtStart)
        let largeFiles = try container.decodeIfPresent(GitLargeFileFill.self, forKey: .largeFiles)
        switch sourceState {
        case .asIs:
            guard submodulesNotAtStart.isEmpty, largeFiles == nil else {
                throw DecodingError.dataCorrupted(
                    DecodingError.Context(
                        codingPath: decoder.codingPath,
                        debugDescription: "an as-is copy carries no submodule drift or large-file fill"
                    ))
            }
        case .reset:
            guard largeFiles != nil else {
                throw DecodingError.dataCorrupted(
                    DecodingError.Context(
                        codingPath: decoder.codingPath, debugDescription: "a reset copy carries its large-file fill"
                    ))
            }
        }
        let ignoredPrunedSubtrees =
            try container.contains(.ignoredPrunedSubtrees)
            ? container.decode([String].self, forKey: .ignoredPrunedSubtrees) : []
        let ignoredExcludedCount = try container.decode(Int?.self, forKey: .ignoredExcludedCount)
        guard !(container.contains(.ignoredPrunedSubtrees) && ignoredPrunedSubtrees.isEmpty),
            Self.validIgnoredExclusion(count: ignoredExcludedCount, prunedRoots: ignoredPrunedSubtrees)
        else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "ignored exclusion count and pruned roots disagree"
                ))
        }
        self.init(
            clonedRegularFileCount: try container.decode(Int.self, forKey: .clonedRegularFileCount),
            createdDirectoryCount: try container.decode(Int.self, forKey: .createdDirectoryCount),
            recreatedSymbolicLinkCount: try container.decode(Int.self, forKey: .recreatedSymbolicLinkCount),
            preservedHardLinkCount: try container.decode(Int.self, forKey: .preservedHardLinkCount),
            preservedGitRepositoryCount: try container.decode(Int.self, forKey: .preservedGitRepositoryCount),
            recreatedFIFOCount: try container.decode(Int.self, forKey: .recreatedFIFOCount),
            logicalRegularFileBytes: try container.decode(Int64.self, forKey: .logicalRegularFileBytes),
            skippedEntries: try container.decode(
                [GitWorktreeMaterializationSkippedEntry].self, forKey: .skippedEntries),
            normalizedEntries: try container.decode(
                [GitWorktreeMaterializationNormalizedEntry].self, forKey: .normalizedEntries),
            ignoredIncludedPatterns: try container.decode([String].self, forKey: .ignoredIncludedPatterns),
            ignoredExcludedCount: ignoredExcludedCount,
            ignoredPrunedSubtrees: ignoredPrunedSubtrees,
            nestedWorktreesSkipped: try container.decode([String].self, forKey: .nestedWorktreesSkipped),
            sourceState: sourceState,
            submodulesNotAtStart: submodulesNotAtStart,
            largeFiles: largeFiles
        )
    }

    public func encode(to encoder: Encoder) throws {
        guard Self.validIgnoredExclusion(count: ignoredExcludedCount, prunedRoots: ignoredPrunedSubtrees) else {
            throw EncodingError.invalidValue(
                self,
                EncodingError.Context(
                    codingPath: encoder.codingPath,
                    debugDescription: "ignored exclusion count and pruned roots disagree"
                ))
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(clonedRegularFileCount, forKey: .clonedRegularFileCount)
        try container.encode(createdDirectoryCount, forKey: .createdDirectoryCount)
        try container.encode(recreatedSymbolicLinkCount, forKey: .recreatedSymbolicLinkCount)
        try container.encode(preservedHardLinkCount, forKey: .preservedHardLinkCount)
        try container.encode(preservedGitRepositoryCount, forKey: .preservedGitRepositoryCount)
        try container.encode(recreatedFIFOCount, forKey: .recreatedFIFOCount)
        try container.encode(logicalRegularFileBytes, forKey: .logicalRegularFileBytes)
        try container.encode(skippedEntries, forKey: .skippedEntries)
        try container.encode(normalizedEntries, forKey: .normalizedEntries)
        try container.encode(ignoredIncludedPatterns, forKey: .ignoredIncludedPatterns)
        try container.encode(ignoredExcludedCount, forKey: .ignoredExcludedCount)
        if !ignoredPrunedSubtrees.isEmpty {
            try container.encode(ignoredPrunedSubtrees, forKey: .ignoredPrunedSubtrees)
        }
        try container.encode(nestedWorktreesSkipped, forKey: .nestedWorktreesSkipped)
        try container.encode(sourceState, forKey: .sourceState)
        try container.encode(submodulesNotAtStart, forKey: .submodulesNotAtStart)
        try container.encodeIfPresent(largeFiles, forKey: .largeFiles)
    }

    static func validIgnoredExclusion(count: Int?, prunedRoots: [String]) -> Bool {
        if prunedRoots.isEmpty {
            guard let count else { return false }
            return count >= 0
        }
        let rootSet = Set(prunedRoots)
        guard count == nil, prunedRoots == prunedRoots.sorted(), rootSet.count == prunedRoots.count,
            prunedRoots.allSatisfy({ path in
                let components = path.split(separator: "/", omittingEmptySubsequences: false)
                return !components.isEmpty
                    && components.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." && $0 != ".git" }
            })
        else { return false }
        for path in prunedRoots {
            var parent = path[...]
            while let slash = parent.lastIndex(of: "/") {
                parent = parent[..<slash]
                if rootSet.contains(String(parent)) { return false }
            }
        }
        return true
    }
}
