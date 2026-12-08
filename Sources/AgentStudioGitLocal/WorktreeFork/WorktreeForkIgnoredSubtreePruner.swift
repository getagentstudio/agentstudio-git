import AgentStudioGitContracts
import CLibGit2Local
import Foundation

/// Excludes ignored directory branches only where tracked paths and registered worktrees cannot live.
/// Missing Git evidence disables the optimization; the ordinary walker and filter remain authoritative.
struct WorktreeForkIgnoredSubtreePruner {
    let cancellation: WorktreeForkCancellation

    func walk(
        sourceRootDescriptor: Int32,
        sourceRoot: URL,
        sourceGitDirectory: URL,
        capturedHead: WorktreeForkCapturedHead,
        copyRules: GitWorktreeCopyRules
    ) throws(GitWorktreeForkError) -> WorktreeForkSourceWalk {
        let walker = WorktreeForkSourceWalker(cancellation: cancellation)
        guard case .copyMatching(let patterns) = copyRules.ignoredPaths, patterns.isEmpty else {
            return WorktreeForkSourceWalk(
                filesystem: try walker.walk(sourceRootDescriptor: sourceRootDescriptor), ignoredPrunedSubtrees: [])
        }
        guard
            let protectedPaths = try? protectedPaths(
                sourceRoot: sourceRoot, sourceGitDirectory: sourceGitDirectory, capturedHead: capturedHead)
        else {
            return WorktreeForkSourceWalk(
                filesystem: try walker.walk(sourceRootDescriptor: sourceRootDescriptor), ignoredPrunedSubtrees: [])
        }
        do {
            return try LibGit2IgnoreReader().withIgnoreSession(repositoryAt: sourceRoot) { session in
                let decide: (String, Bool) -> WorktreeForkDirectoryPruningDecision = { relativePath, parentIgnored in
                    let ignored =
                        parentIgnored || (try? session.isPathIgnored(relativePath: relativePath + "/")) == true
                    let lookupPath = protectedPaths.ignoreCase ? relativePath.lowercased() : relativePath
                    return WorktreeForkDirectoryPruningDecision(
                        ignored: ignored,
                        prune: ignored && !protectedPaths.prefixes.contains(lookupPath),
                        suppressDescendantPruning: protectedPaths.exact.contains(lookupPath))
                }
                return try walker.walkPruningIgnoredDirectories(
                    sourceRootDescriptor: sourceRootDescriptor, pruningDecision: decide)
            }
        } catch let error as GitWorktreeForkError {
            throw error
        } catch {
            return WorktreeForkSourceWalk(
                filesystem: try walker.walk(sourceRootDescriptor: sourceRootDescriptor), ignoredPrunedSubtrees: [])
        }
    }

    private struct ProtectedPaths {
        let exact: Set<String>
        let prefixes: Set<String>
        let ignoreCase: Bool
    }

    private func protectedPaths(
        sourceRoot: URL,
        sourceGitDirectory: URL,
        capturedHead: WorktreeForkCapturedHead
    ) throws -> ProtectedPaths {
        let tracked = try WorktreeForkCopyTrackedPaths.capture(
            sourceRoot: sourceRoot, gitDirectory: sourceGitDirectory,
            capturedHead: capturedHead, includingIndex: true)
        var exact = tracked.paths
        let repository = try WorktreeForkGitHandles.openWorktree(sourceRoot)
        defer { git_repository_free(repository) }
        guard let commonDirectoryPointer = git_repository_commondir(repository) else {
            throw GitDataPlaneError.unsupported(message: "repository has no common directory")
        }
        var commonRepository: OpaquePointer?
        let openResult = git_repository_open_ext(
            &commonRepository, commonDirectoryPointer, GIT_REPOSITORY_OPEN_NO_SEARCH.rawValue, nil)
        guard openResult >= 0, let commonRepository else {
            throw LibGit2ErrorCapture.failure(code: openResult)
        }
        defer { git_repository_free(commonRepository) }
        var worktreeNames = git_strarray()
        let listResult = git_worktree_list(&worktreeNames, commonRepository)
        guard listResult >= 0 else { throw LibGit2ErrorCapture.failure(code: listResult) }
        defer { git_strarray_free(&worktreeNames) }
        let sourcePath = tracked.ignoreCase ? sourceRoot.path.lowercased() : sourceRoot.path
        if git_repository_is_bare(commonRepository) == 0, let mainPathPointer = git_repository_workdir(commonRepository)
        {
            let mainPath = WorktreeForkSourcePathRelocation.canonicalized(
                absolutePath: String(cString: mainPathPointer)
            ).path
            let comparableMainPath = tracked.ignoreCase ? mainPath.lowercased() : mainPath
            if comparableMainPath.hasPrefix(sourcePath + "/") {
                exact.insert(String(comparableMainPath.dropFirst(sourcePath.count + 1)))
            }
        }
        for position in 0..<Int(worktreeNames.count) {
            try cancellation.throwIfCancelled()
            guard let namePointer = worktreeNames.strings[position] else {
                throw GitDataPlaneError.unsupported(message: "worktree registration has no name")
            }
            var worktree: OpaquePointer?
            let lookupResult = git_worktree_lookup(&worktree, commonRepository, namePointer)
            guard lookupResult >= 0, let worktree else {
                throw LibGit2ErrorCapture.failure(code: lookupResult)
            }
            defer { git_worktree_free(worktree) }
            let registeredPath = try requiredGitURL(git_worktree_path(worktree), label: "worktree path")
            let canonicalPath = WorktreeForkSourcePathRelocation.canonicalized(absolutePath: registeredPath.path).path
            let comparablePath = tracked.ignoreCase ? canonicalPath.lowercased() : canonicalPath
            guard comparablePath.hasPrefix(sourcePath + "/") else { continue }
            exact.insert(String(comparablePath.dropFirst(sourcePath.count + 1)))
        }
        var prefixes: Set<String> = []
        for path in exact {
            var prefix = ""
            for component in path.split(separator: "/") {
                prefix = prefix.isEmpty ? String(component) : prefix + "/" + component
                prefixes.insert(prefix)
            }
        }
        return ProtectedPaths(exact: exact, prefixes: prefixes, ignoreCase: tracked.ignoreCase)
    }
}
