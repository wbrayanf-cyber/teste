import Foundation
import CryptoKit

/// At-rest encryption for the app-owned online cache. The 256-bit key is kept
/// in process memory, never in preferences, files, or the compiled binary.
enum ProtectedOnlineStorage {
    private static let magic = Data("TEUS-CACHE-V1\0".utf8)
    private static let mutex = NSLock()
    private static var keyBytes: Data?

    // Avoid persisting unencrypted HTTP responses or the validation key in URLCache.
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        return URLSession(configuration: configuration)
    }()

    enum StorageError: LocalizedError {
        case locked, invalidEnvelope
        var errorDescription: String? {
            switch self {
            case .locked: return "Valide sua chave para acessar os arquivos protegidos."
            case .invalidEnvelope: return "O cache protegido está inválido ou precisa ser atualizado."
            }
        }
    }

    @discardableResult
    static func unlock(_ encoded: String?) throws -> Bool {
        guard let encoded, let bytes = Data(base64Encoded: encoded), bytes.count == 32 else {
            lock()
            throw StorageError.locked
        }
        mutex.lock()
        defer { mutex.unlock() }
        let changed = keyBytes != bytes
        keyBytes = bytes
        return changed
    }

    static func lock() {
        mutex.lock()
        keyBytes = nil
        mutex.unlock()
    }

    static var isUnlocked: Bool {
        mutex.lock()
        defer { mutex.unlock() }
        return keyBytes != nil
    }

    private static func key() throws -> SymmetricKey {
        mutex.lock()
        defer { mutex.unlock() }
        guard let keyBytes else { throw StorageError.locked }
        return SymmetricKey(data: keyBytes)
    }

    static func isProtected(_ data: Data) -> Bool { data.starts(with: magic) }

    static func isProtectedFile(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let prefix = try? handle.read(upToCount: magic.count) else { return false }
        return prefix == magic
    }

    static func decode(_ data: Data, allowLegacy: Bool = false) throws -> Data {
        guard isProtected(data) else {
            if allowLegacy { return data }
            throw StorageError.invalidEnvelope
        }
        let box = try AES.GCM.SealedBox(combined: Data(data.dropFirst(magic.count)))
        return try AES.GCM.open(box, using: key(), authenticating: magic)
    }

    static func read(_ url: URL) throws -> Data {
        try decode(Data(contentsOf: url, options: .mappedIfSafe))
    }

    static func write(_ data: Data, to url: URL) throws {
        let box = try AES.GCM.seal(data, using: key(), authenticating: magic)
        guard let combined = box.combined else { throw StorageError.invalidEnvelope }
        var output = magic
        output.append(combined)
        try output.write(to: url, options: [.atomic, .completeFileProtection])
    }

    /// Rewrap only files within the app's own previously defined cache paths.
    /// Never traverse symbolic links or move/delete unrelated user documents.
    @discardableResult
    static func protectLegacyFile(_ url: URL) throws -> Bool {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { return false }
        guard !isProtectedFile(url) else { return false }
        try write(Data(contentsOf: url, options: .mappedIfSafe), to: url)
        return true
    }

    static func migrateDownloads(fileManager fm: FileManager = .default) throws -> Bool {
        var changed = false
        if let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let base = support.appendingPathComponent("RecursosOnline", isDirectory: true)
            if fm.fileExists(atPath: base.path) {
                let values = try base.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values.isDirectory == true, values.isSymbolicLink != true else { throw StorageError.invalidEnvelope }
                let entries = try fm.contentsOfDirectory(at: base,
                    includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey])
                for entry in entries {
                    let name = entry.lastPathComponent
                    if name == "3105-catalogo-v1.json" || name == "3105-versao-v1.txt" {
                        if try protectLegacyFile(entry) { changed = true }
                    } else if name == "3105" || UUID(uuidString: name) != nil {
                        let attrs = try entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                        guard attrs.isDirectory == true, attrs.isSymbolicLink != true else { continue }
                        let files = try fm.contentsOfDirectory(at: entry,
                            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                        for file in files {
                            if try protectLegacyFile(file) { changed = true }
                        }
                    }
                }
            }
        }
        if let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first {
            let photoCache = caches.appendingPathComponent("skin-photos-3105.json")
            if fm.fileExists(atPath: photoCache.path), try protectLegacyFile(photoCache) { changed = true }
        }
        return changed
    }
}


/// Lightweight in-memory catalog entry, derived from authenticated package bytes.
struct OnlineCatalogPackage {
    let url: URL
    let summary: PatchPackageSummary
    let digest: Data

    static func inspect(_ url: URL) throws -> OnlineCatalogPackage {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw PatchPackageError.invalidProject
        }
        let data = try ProtectedOnlineStorage.read(url)
        let summary = try PatchPackageCodec.inspect(data)
        return OnlineCatalogPackage(url: url, summary: summary, digest: Data(SHA256.hash(data: data)))
    }

    func readVerified() throws -> Data {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw PatchPackageError.invalidProject
        }
        let data = try ProtectedOnlineStorage.read(url)
        guard Data(SHA256.hash(data: data)) == digest else {
            throw PatchPackageError.invalidProject
        }
        return data
    }
}

struct OnlineImportEntry {
    let package: OnlineCatalogPackage
    let origin: PatchPackageOrigin
    let existingURL: URL?
    let expectedExistingDigest: Data?
}

struct PatchLibraryItem: Identifiable {
    let summary: PatchPackageSummary
    /// SHA-256 of the decoded outer envelope, computed once when the library loads.
    let packageDigest: Data
    var project: PatchProject?
    var contentKey: Data?
    var packageURL: URL
    let isAuthorCopy: Bool
    let origin: PatchPackageOrigin?

    var id: UUID { summary.packageID }
    var isLocked: Bool { project == nil }
    var canInspectContents: Bool {
        guard origin?.repositoryName != "KV 3105", let project else { return false }
        return PatchProjectAccessPolicy.canInspectContents(
            project: project,
            isAuthorCopy: isAuthorCopy
        )
    }
    var workspaceURL: URL? {
        guard canInspectContents else { return nil }
        return PatchWorkspaceService.workspaceURL(projectID: id)
    }
}

struct PatchPasswordRequest: Identifiable {
    let summary: PatchPackageSummary
    let origin: PatchPackageOrigin?
    var id: UUID { summary.packageID }

    init(summary: PatchPackageSummary, origin: PatchPackageOrigin? = nil) {
        self.summary = summary
        self.origin = origin
    }
}

enum PatchProjectLibrary {
    private static let authorCopiesDirectoryName = ".AuthorCopies"
    private static let originsDirectoryName = ".Origins"

    static func packageRootURL(fileManager: FileManager = .default) throws -> URL {
        let base = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let root = base.appendingPathComponent("PatchProjects", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    static func backupRootURL(fileManager: FileManager = .default) throws -> URL {
        let root = try packageRootURL(fileManager: fileManager)
            .appendingPathComponent("Backups", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    static func load(fileManager: FileManager = .default) -> [PatchLibraryItem] {
        guard let root = try? packageRootURL(fileManager: fileManager),
              let urls = try? fileManager.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
              ) else { return [] }

        var byID: [UUID: PatchLibraryItem] = [:]
        for url in urls where url.pathExtension.lowercased() == "3105" {
            do {
                let data = try readPackage(at: url)
                let summary = try PatchPackageCodec.inspect(data)
                let decoded: DecodedPatchPackage?
                if let contentKey = try PatchKeyStore.load(for: summary) {
                    decoded = try PatchPackageCodec.decode(data, contentKey: contentKey)
                } else if summary.isPasswordProtected {
                    decoded = nil
                } else {
                    decoded = try PatchPackageCodec.decode(data, password: nil)
                }
                let isAuthorCopy = isAuthorCopy(
                    packageID: summary.packageID,
                    fileManager: fileManager
                )
                let item = PatchLibraryItem(
                    summary: summary,
                    packageDigest: Data(SHA256.hash(data: data)),
                    project: decoded?.project,
                    contentKey: decoded?.contentKey,
                    packageURL: url,
                    isAuthorCopy: isAuthorCopy,
                    origin: loadOrigin(
                        packageID: summary.packageID,
                        fileManager: fileManager
                    )
                )
                // Online packages remain in the protected library, not in an editable
                // plaintext workspace. Existing local/author projects retain their behavior.
                if item.origin?.repositoryName != "KV 3105",
                   summary.schemaVersion >= 2, let project = decoded?.project {
                    if PatchProjectAccessPolicy.shouldMaterializeWorkspace(
                        project: project,
                        isAuthorCopy: isAuthorCopy
                    ) {
                        do {
                            _ = try PatchWorkspaceService.ensureWorkspace(for: project)
                        } catch {
                            log("patch: workspace unavailable for \(project.id.uuidString)")
                        }
                    } else {
                        try? PatchWorkspaceService.deleteWorkspace(
                            projectID: project.id,
                            fileManager: fileManager
                        )
                    }
                }
                byID[summary.packageID] = item
            } catch {
                log("patch: skipped invalid local package \(url.lastPathComponent)")
            }
        }
        return byID.values.sorted {
            ($0.project?.updatedAt ?? .distantPast) > ($1.project?.updatedAt ?? .distantPast)
        }
    }


    static func migrateLegacyOnlinePackages(fileManager fm: FileManager = .default) throws -> Int {
        let root = try packageRootURL(fileManager: fm)
        let attrs = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard attrs.isDirectory == true, attrs.isSymbolicLink != true else {
            throw ProtectedOnlineStorage.StorageError.invalidEnvelope
        }
        let urls = try fm.contentsOfDirectory(at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants])
        var preserved = 0
        for url in urls where url.pathExtension.lowercased() == "3105" {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  !ProtectedOnlineStorage.isProtectedFile(url) else { continue }
            let raw = try Data(contentsOf: url, options: .mappedIfSafe)
            guard let summary = try? PatchPackageCodec.inspect(raw),
                  let origin = loadOrigin(packageID: summary.packageID, fileManager: fm),
                  origin.repositoryName == "KV 3105",
                  !isAuthorCopy(packageID: summary.packageID, fileManager: fm) else { continue }
            guard origin.packageIdentifier == Data(SHA256.hash(data: raw)).base64EncodedString() else {
                // An edited library copy is not disposable server cache.
                preserved += 1
                continue
            }
            if let workspace = PatchWorkspaceService.workspaceURL(projectID: summary.packageID, fileManager: fm) {
                let decoded: DecodedPatchPackage?
                if let contentKey = try? PatchKeyStore.load(for: summary) {
                    decoded = try? PatchPackageCodec.decode(raw, contentKey: contentKey)
                } else {
                    decoded = try? PatchPackageCodec.decode(raw, password: nil)
                }
                if let project = decoded?.project,
                   let snapshot = try? PatchWorkspaceService.snapshot(baseProject: project,
                       workspaceURL: workspace, fileManager: fm),
                   isUnmodifiedGeneratedWorkspace(snapshot, original: project) {
                    try fm.removeItem(at: workspace)
                } else {
                    // Preserve edits and any unexpected files.
                    preserved += 1
                }
            }
            try ProtectedOnlineStorage.write(raw, to: url)
        }
        return preserved
    }

    private static func isUnmodifiedGeneratedWorkspace(_ snapshot: PatchProject, original: PatchProject) -> Bool {
        func ruleKey(_ bundle: String, _ path: String) -> String { bundle + "\0" + path }
        let expected = Dictionary(original.rules.map {
            (ruleKey($0.bundleID, $0.relativePath), $0.replacementData)
        }, uniquingKeysWith: { a, _ in a })
        let actual = Dictionary(snapshot.rules.map {
            (ruleKey($0.bundleID, $0.relativePath), $0.replacementData)
        }, uniquingKeysWith: { a, _ in a })
        guard expected == actual, original.rules.count == snapshot.rules.count,
              Set(snapshot.allBundleIdentifiers) == Set(original.allBundleIdentifiers),
              snapshot.name == original.name else { return false }
        var expectedDirs = Set<String>()
        func addDirs(_ bundle: String, _ path: String, includingLast: Bool) {
            let parts = path.split(separator: "/")
            let count = includingLast ? parts.count : max(0, parts.count - 1)
            guard count > 0 else { return }
            for end in 1...count {
                expectedDirs.insert(ruleKey(bundle, parts.prefix(end).joined(separator: "/")))
            }
        }
        for directory in original.directories { addDirs(directory.bundleID, directory.relativePath, includingLast: true) }
        for rule in original.rules { addDirs(rule.bundleID, rule.relativePath, includingLast: false) }
        let actualDirs = Set(snapshot.directories.map { ruleKey($0.bundleID, $0.relativePath) })
        return actualDirs == expectedDirs
    }

    private static func readDiskPackage(at url: URL) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isDirectory != true,
              values.isSymbolicLink != true,
              values.isRegularFile == true else {
            throw PatchPackageError.invalidProject
        }
        return try Data(contentsOf: url, options: .mappedIfSafe)
    }

    static func readPackage(at url: URL) throws -> Data {
        try ProtectedOnlineStorage.decode(readDiskPackage(at: url), allowLegacy: true)
    }

    static func save(
        data: Data,
        projectName: String,
        existingURL: URL? = nil,
        protectOnline: Bool = false,
        fileManager: FileManager = .default
    ) throws -> URL {
        let destination: URL
        if let existingURL {
            destination = existingURL
        } else {
            let root = try packageRootURL(fileManager: fileManager)
            let baseName = sanitizedFilename(projectName)
            var candidate = root.appendingPathComponent(baseName).appendingPathExtension("3105")
            var suffix = 2
            while fileManager.fileExists(atPath: candidate.path) {
                candidate = root.appendingPathComponent("\(baseName)-\(suffix)").appendingPathExtension("3105")
                suffix += 1
            }
            destination = candidate
        }
        if protectOnline || ProtectedOnlineStorage.isProtectedFile(destination) {
            try ProtectedOnlineStorage.write(data, to: destination)
        } else {
            try data.write(to: destination, options: [.atomic, .completeFileProtection])
        }
        return destination
    }

    static func markAsAuthorCopy(
        packageID: UUID,
        fileManager: FileManager = .default
    ) throws {
        let root = try authorCopiesRootURL(fileManager: fileManager)
        try Data().write(
            to: root.appendingPathComponent(packageID.uuidString),
            options: [.atomic, .completeFileProtection]
        )
    }

    static func isAuthorCopy(
        packageID: UUID,
        fileManager: FileManager = .default
    ) -> Bool {
        guard let root = try? authorCopiesRootURL(fileManager: fileManager) else {
            return false
        }
        return fileManager.fileExists(
            atPath: root.appendingPathComponent(packageID.uuidString).path
        )
    }

    static func overlappingTargetPath(
        in project: PatchProject,
        excludingPackageID: UUID,
        fileManager: FileManager = .default
    ) -> String? {
        var occupied = Set<String>()
        for item in load(fileManager: fileManager) where item.id != excludingPackageID {
            guard let other = item.project else { continue }
            for rule in other.rules {
                occupied.insert(rule.bundleID + "\0" + rule.relativePath)
            }
        }
        for rule in project.rules {
            let key = rule.bundleID + "\0" + rule.relativePath
            if occupied.contains(key) {
                return rule.bundleID + "/" + rule.relativePath
            }
        }
        return nil
    }

    static func installImportedPackage(
        data: Data,
        decoded: DecodedPatchPackage,
        summary: PatchPackageSummary,
        existingURL: URL?,
        origin: PatchPackageOrigin? = nil,
        fileManager: FileManager = .default
    ) throws {
        let authorCopy = isAuthorCopy(
            packageID: summary.packageID,
            fileManager: fileManager
        )
        // Importing a package into the library does not activate it.
        // Multiple alternative packages may legitimately reference the same
        // target paths. Enforce target safety at application time instead.
        // Rollback must restore the original on-disk bytes, including encryption.
        let previousData = try existingURL.map { try readDiskPackage(at: $0) }
        let originURL = try originFileURL(
            packageID: summary.packageID,
            fileManager: fileManager
        )
        let previousOriginData = try? Data(contentsOf: originURL)
        var savedURL: URL?
        do {
            if let origin {
                try saveOrigin(origin, to: originURL)
            } else if loadOrigin(packageID: summary.packageID, fileManager: fileManager)?.repositoryName == "KV 3105" {
                try fileManager.removeItem(at: originURL)
            }
            savedURL = try save(
                data: data,
                projectName: decoded.project.name,
                existingURL: existingURL,
                protectOnline: origin?.repositoryName == "KV 3105",
                fileManager: fileManager
            )
            if origin?.repositoryName == "KV 3105" {
                // Online packages are never materialized as plaintext workspaces.
                // Any legacy edited local copies are preserved by the migration.
            } else if summary.schemaVersion >= 2 {
                if PatchProjectAccessPolicy.shouldMaterializeWorkspace(
                    project: decoded.project,
                    isAuthorCopy: authorCopy
                ) {
                    _ = try PatchWorkspaceService.replaceWorkspace(
                        with: decoded.project,
                        fileManager: fileManager
                    )
                } else {
                    try PatchWorkspaceService.deleteWorkspace(
                        projectID: decoded.project.id,
                        fileManager: fileManager
                    )
                }
            } else {
                try? PatchWorkspaceService.deleteWorkspace(
                    projectID: decoded.project.id,
                    fileManager: fileManager
                )
            }
        } catch {
            if let previousData, let existingURL {
                try? previousData.write(
                    to: existingURL,
                    options: [.atomic, .completeFileProtection]
                )
            } else if let savedURL, fileManager.fileExists(atPath: savedURL.path) {
                try? fileManager.removeItem(at: savedURL)
            }
            if let previousOriginData {
                try? previousOriginData.write(
                    to: originURL,
                    options: [.atomic, .completeFileProtection]
                )
            } else if origin != nil, fileManager.fileExists(atPath: originURL.path) {
                try? fileManager.removeItem(at: originURL)
            }
            throw error
        }
    }

    static func delete(_ item: PatchLibraryItem, fileManager: FileManager = .default) throws {
        let backupRoot = try backupRootURL(fileManager: fileManager)
        guard PatchTransaction.latestReceipt(
            projectID: item.id,
            backupRoot: backupRoot,
            fileManager: fileManager
        ) == nil else {
            throw PatchPackageError.activePatchCannotBeDeleted
        }
        if fileManager.fileExists(atPath: item.packageURL.path) {
            try fileManager.removeItem(at: item.packageURL)
        }
        try? PatchWorkspaceService.deleteWorkspace(projectID: item.id, fileManager: fileManager)
        try? PatchKeyStore.delete(for: item.summary)
        if let originURL = try? originFileURL(
            packageID: item.id,
            fileManager: fileManager
        ), fileManager.fileExists(atPath: originURL.path) {
            try? fileManager.removeItem(at: originURL)
        }
        if let marker = try? authorCopyMarkerURL(
            packageID: item.id,
            fileManager: fileManager
        ), fileManager.fileExists(atPath: marker.path) {
            try? fileManager.removeItem(at: marker)
        }
    }

    static func synchronizeWorkspace(
        item: PatchLibraryItem,
        fileManager: FileManager = .default
    ) throws -> PatchProject {
        guard item.summary.schemaVersion >= 2,
              item.canInspectContents,
              let baseProject = item.project,
              let contentKey = item.contentKey else {
            throw PatchPackageError.invalidProject
        }
        let workspace = try PatchWorkspaceService.ensureWorkspace(
            for: baseProject,
            fileManager: fileManager
        )
        let project = try PatchWorkspaceService.snapshot(
            baseProject: baseProject,
            workspaceURL: workspace,
            fileManager: fileManager
        )
        let original = try readPackage(at: item.packageURL)
        let updated = try PatchPackageCodec.update(
            original,
            project: project,
            contentKey: contentKey,
            schemaVersion: PatchPackageCodec.latestSchemaVersion
        )
        _ = try save(
            data: updated,
            projectName: project.name,
            existingURL: item.packageURL,
            fileManager: fileManager
        )
        return project
    }

    private static func sanitizedFilename(_ rawName: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ "))
        let scalars = rawName.unicodeScalars.map { allowed.contains($0) ? Character(String($0)) : "-" }
        let result = String(scalars)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(80)
        return result.isEmpty ? "Patch" : String(result)
    }

    private static func authorCopiesRootURL(
        fileManager: FileManager
    ) throws -> URL {
        let root = try packageRootURL(fileManager: fileManager)
            .appendingPathComponent(authorCopiesDirectoryName, isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private static func authorCopyMarkerURL(
        packageID: UUID,
        fileManager: FileManager
    ) throws -> URL {
        try authorCopiesRootURL(fileManager: fileManager)
            .appendingPathComponent(packageID.uuidString)
    }

    private static func originsRootURL(fileManager: FileManager) throws -> URL {
        let root = try packageRootURL(fileManager: fileManager)
            .appendingPathComponent(originsDirectoryName, isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private static func originFileURL(
        packageID: UUID,
        fileManager: FileManager
    ) throws -> URL {
        try originsRootURL(fileManager: fileManager)
            .appendingPathComponent(packageID.uuidString)
            .appendingPathExtension("plist")
    }

    private static func loadOrigin(
        packageID: UUID,
        fileManager: FileManager
    ) -> PatchPackageOrigin? {
        guard let url = try? originFileURL(
            packageID: packageID,
            fileManager: fileManager
        ), let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? PropertyListDecoder().decode(PatchPackageOrigin.self, from: data)
    }

    private static func saveOrigin(
        _ origin: PatchPackageOrigin,
        to url: URL
    ) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(origin).write(
            to: url,
            options: [.atomic, .completeFileProtection]
        )
    }
}
