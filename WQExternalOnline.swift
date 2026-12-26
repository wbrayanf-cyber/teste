// GPL-3.0-or-later; package data structures adapted from the user-supplied External source.
import Foundation

struct PatchRule: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var bundleID: String
    var relativePath: String
    var replacementFilename: String
    var replacementData: Data

    init(
        id: UUID = UUID(),
        bundleID: String,
        relativePath: String,
        replacementFilename: String,
        replacementData: Data
    ) {
        self.id = id
        self.bundleID = bundleID
        self.relativePath = relativePath
        self.replacementFilename = replacementFilename
        self.replacementData = replacementData
    }

    /// A zero-byte file is a valid replacement; the filename records that the
    /// user explicitly supplied a payload for this path-only draft rule.
    var hasReplacement: Bool {
        !replacementFilename.isEmpty
    }
}

struct PatchDirectory: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var bundleID: String
    var relativePath: String

    init(
        id: UUID = UUID(),
        bundleID: String,
        relativePath: String
    ) {
        self.id = id
        self.bundleID = bundleID
        self.relativePath = relativePath
    }
}

struct PatchProject: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var name: String
    var author: String
    var isPrivate: Bool
    var createdAt: Date
    var updatedAt: Date
    var bundleIdentifiers: [String]
    var directories: [PatchDirectory]
    var rules: [PatchRule]

    init(
        id: UUID = UUID(),
        name: String,
        author: String = "",
        isPrivate: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        bundleIdentifiers: [String] = [],
        directories: [PatchDirectory] = [],
        rules: [PatchRule]
    ) {
        self.id = id
        self.name = name
        self.author = author
        self.isPrivate = isPrivate
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.bundleIdentifiers = bundleIdentifiers
        self.directories = directories
        self.rules = rules
    }

    var allBundleIdentifiers: [String] {
        var seen = Set<String>()
        return (bundleIdentifiers + directories.map(\.bundleID) + rules.map(\.bundleID))
            .filter { seen.insert($0).inserted }
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case author
        case isPrivate
        case createdAt
        case updatedAt
        case bundleIdentifiers
        case directories
        case rules
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        author = try container.decodeIfPresent(String.self, forKey: .author) ?? ""
        isPrivate = try container.decodeIfPresent(Bool.self, forKey: .isPrivate) ?? false
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        bundleIdentifiers = try container.decodeIfPresent(
            [String].self,
            forKey: .bundleIdentifiers
        ) ?? []
        directories = try container.decodeIfPresent(
            [PatchDirectory].self,
            forKey: .directories
        ) ?? []
        rules = try container.decode([PatchRule].self, forKey: .rules)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(author, forKey: .author)
        try container.encode(isPrivate, forKey: .isPrivate)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(bundleIdentifiers, forKey: .bundleIdentifiers)
        try container.encode(directories, forKey: .directories)
        try container.encode(rules, forKey: .rules)
    }
}

enum PatchProjectAccessPolicy {
    static func canInspectContents(
        project: PatchProject,
        isAuthorCopy: Bool
    ) -> Bool {
        !project.isPrivate || isAuthorCopy
    }

    static func shouldMaterializeWorkspace(
        project: PatchProject,
        isAuthorCopy: Bool
    ) -> Bool {
        canInspectContents(project: project, isAuthorCopy: isAuthorCopy)
    }
}

struct PatchPackageSummary: Equatable, Identifiable, Sendable {
    var id: UUID { packageID }
    let packageID: UUID
    let schemaVersion: Int
    let isPasswordProtected: Bool
    let keyFingerprint: Data
}

struct PatchPackageOrigin: Codable, Equatable, Hashable {
    let repositoryName: String
    let repositoryURL: URL
    let packageIdentifier: String
}

struct EncodedPatchPackage {
    let data: Data
    let contentKey: Data
}

struct DecodedPatchPackage {
    let project: PatchProject
    let contentKey: Data
}

enum PatchPackageError: Error, Equatable {
    case unsupportedFormat
    case unsupportedVersion
    case invalidPasswordOrCorruptedPackage
    case invalidBundleIdentifier
    case unsafeTargetPath
    case sizeLimitExceeded
    case duplicateTarget
    case invalidProject
    case keychainFailed
    case targetAppUnavailable(String)
    case symbolicLinkUnsupported
    case targetOccupied(String)
    case projectAlreadyApplied
    case restoreTargetsChanged([String])
    case activePatchCannotBeDeleted
    case privatePatchRequiresPassword
    case privateOperationFailed
    case applyFailed
    case restoreFailed
    case resetFailed
    case invalidImportLink
    case remoteImportFailed
}

extension PatchPackageError: LocalizedError {
    var localizationKey: String {
        switch self {
        case .unsupportedFormat: return "patch.error.unsupported_format"
        case .unsupportedVersion: return "patch.error.unsupported_version"
        case .invalidPasswordOrCorruptedPackage: return "patch.error.password_or_corrupt"
        case .invalidBundleIdentifier: return "patch.error.invalid_bundle"
        case .unsafeTargetPath: return "patch.error.unsafe_path"
        case .sizeLimitExceeded: return "patch.error.size_limit"
        case .duplicateTarget: return "patch.error.duplicate_target"
        case .invalidProject: return "patch.error.invalid_project"
        case .keychainFailed: return "patch.error.keychain"
        case .targetAppUnavailable: return "patch.error.app_unavailable"
        case .targetOccupied: return "patch.error.target_occupied"
        case .projectAlreadyApplied: return "patch.error.already_applied"
        case .restoreTargetsChanged: return "patch.error.restore_targets_changed"
        case .activePatchCannotBeDeleted: return "patch.error.active_delete"
        case .symbolicLinkUnsupported: return "patch.error.symlink"
        case .privatePatchRequiresPassword: return "patch.error.private_password"
        case .privateOperationFailed: return "patch.error.private_operation"
        case .applyFailed: return "patch.error.apply"
        case .restoreFailed: return "patch.error.restore"
        case .resetFailed: return "patch.error.reset"
        case .invalidImportLink: return "patch.error.invalid_import_link"
        case .remoteImportFailed: return "patch.error.remote_import"
        }
    }

    var errorDescription: String? {
        let message = String(localized: String.LocalizationValue(localizationKey))
        if let localizationArgument {
            return String(format: message, localizationArgument)
        }
        return message
    }

    var localizationArgument: String? {
        switch self {
        case .targetAppUnavailable(let bundleID), .targetOccupied(let bundleID):
            return bundleID
        case .restoreTargetsChanged(let paths):
            return paths.joined(separator: "\n")
        default:
            return nil
        }
    }
}

enum PatchPackageLimits {
    static let maximumPathBytes = 4_096
    static let maximumAuthorBytes = 160
    static let maximumPasswordBytes = 1_024
    static let minimumKDFIterations = 100_000
    static let defaultKDFIterations = 250_000
    static let maximumKDFIterations = 1_000_000
}

enum PatchPathValidator {

    static func canonicalBundleIdentifier(_ rawValue: String) throws -> String {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty,
              value.utf8.count <= 255,
              UUID(uuidString: value) == nil,
              !value.contains("/"),
              !value.contains("\\"),
              !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else {
            throw PatchPackageError.invalidBundleIdentifier
        }

        let components = value.split(separator: ".", omittingEmptySubsequences: false)
        guard components.count >= 2 else {
            throw PatchPackageError.invalidBundleIdentifier
        }

        for component in components {
            guard !component.isEmpty,
                  component.unicodeScalars.allSatisfy({ scalar in
                      let value = scalar.value
                      return (48...57).contains(value)
                          || (65...90).contains(value)
                          || (97...122).contains(value)
                          || value == 45
                  }),
                  component.first != "-",
                  component.last != "-"
            else {
                throw PatchPackageError.invalidBundleIdentifier
            }
        }
        return value
    }

    static func canonicalRelativePath(_ rawValue: String) throws -> String {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty,
              value.utf8.count <= PatchPackageLimits.maximumPathBytes,
              !value.hasPrefix("/"),
              !value.contains("\\"),
              !value.contains("//"),
              !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else {
            throw PatchPackageError.unsafeTargetPath
        }

        let components = value.split(separator: "/", omittingEmptySubsequences: false)
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw PatchPackageError.unsafeTargetPath
        }
        return components.joined(separator: "/")
    }


}

import CommonCrypto
import CryptoKit
import Foundation
import Security

enum PatchPackageCodec {
    private static let magic = Data("3105PATCH\0".utf8)
    static let latestSchemaVersion = 3
    private static let minimumSchemaVersion = 1

    private struct Envelope: Codable {
        let schemaVersion: Int
        let keyAADVersion: Int?
        let packageID: UUID
        let isPasswordProtected: Bool
        let kdfSalt: Data?
        let kdfIterations: Int?
        let wrappedContentKey: Data?
        let publicContentKey: Data?
        let keyFingerprint: Data
        let encryptedPayload: Data
    }

    private struct Payload: Codable {
        let project: PatchProject
        let replacementDigests: [String: Data]
    }

    static func encodeNew(
        project: PatchProject,
        password: String?,
        kdfIterations: Int = PatchPackageLimits.defaultKDFIterations
    ) throws -> EncodedPatchPackage {
        try encode(
            project: project,
            password: password,
            schemaVersion: latestSchemaVersion,
            kdfIterations: kdfIterations
        )
    }

    static func encodeLegacyV1(
        project: PatchProject,
        password: String?,
        kdfIterations: Int = PatchPackageLimits.defaultKDFIterations
    ) throws -> EncodedPatchPackage {
        try encode(
            project: project,
            password: password,
            schemaVersion: 1,
            kdfIterations: kdfIterations
        )
    }

    static func encodeLegacyV2(
        project: PatchProject,
        password: String?,
        kdfIterations: Int = PatchPackageLimits.defaultKDFIterations
    ) throws -> EncodedPatchPackage {
        try encode(
            project: project,
            password: password,
            schemaVersion: 2,
            kdfIterations: kdfIterations
        )
    }

    private static func encode(
        project: PatchProject,
        password: String?,
        schemaVersion: Int,
        kdfIterations: Int
    ) throws -> EncodedPatchPackage {
        try validate(project)
        guard (minimumSchemaVersion...latestSchemaVersion).contains(schemaVersion) else {
            throw PatchPackageError.unsupportedVersion
        }
        let contentKey = try randomData(count: 32)
        let protected = !(password ?? "").isEmpty
        guard !project.isPrivate || protected else {
            throw PatchPackageError.privatePatchRequiresPassword
        }
        guard !project.isPrivate || schemaVersion >= 3 else {
            throw PatchPackageError.unsupportedVersion
        }
        let salt: Data?
        let iterations: Int?
        let wrappedKey: Data?
        let publicKey: Data?

        if protected {
            guard let password, password.utf8.count <= PatchPackageLimits.maximumPasswordBytes,
                  kdfIterations >= PatchPackageLimits.minimumKDFIterations,
                  kdfIterations <= PatchPackageLimits.maximumKDFIterations
            else {
                throw PatchPackageError.invalidProject
            }
            salt = try randomData(count: 16)
            iterations = kdfIterations
            let wrappingKey = try deriveKey(password: password, salt: salt!, iterations: kdfIterations)
            wrappedKey = try seal(
                contentKey,
                key: wrappingKey,
                aad: keyAAD(for: project.id, version: schemaVersion)
            )
            publicKey = nil
        } else {
            salt = nil
            iterations = nil
            wrappedKey = nil
            publicKey = contentKey
        }

        let envelope = try makeEnvelope(
            project: project,
            schemaVersion: schemaVersion,
            keyAADVersion: protected ? schemaVersion : nil,
            contentKey: contentKey,
            isPasswordProtected: protected,
            kdfSalt: salt,
            kdfIterations: iterations,
            wrappedContentKey: wrappedKey,
            publicContentKey: publicKey
        )
        return EncodedPatchPackage(data: try serialize(envelope), contentKey: contentKey)
    }

    static func inspect(_ data: Data) throws -> PatchPackageSummary {
        let envelope = try parseEnvelope(data)
        return PatchPackageSummary(
            packageID: envelope.packageID,
            schemaVersion: envelope.schemaVersion,
            isPasswordProtected: envelope.isPasswordProtected,
            keyFingerprint: envelope.keyFingerprint
        )
    }

    static func decode(_ data: Data, password: String?) throws -> DecodedPatchPackage {
        do {
            let envelope = try parseEnvelope(data)
            let contentKey: Data
            if envelope.isPasswordProtected {
                guard let password,
                      !password.isEmpty,
                      password.utf8.count <= PatchPackageLimits.maximumPasswordBytes,
                      let salt = envelope.kdfSalt,
                      let iterations = envelope.kdfIterations,
                      let wrappedKey = envelope.wrappedContentKey
                else {
                    throw PatchPackageError.invalidPasswordOrCorruptedPackage
                }
                let wrappingKey = try deriveKey(password: password, salt: salt, iterations: iterations)
                contentKey = try open(
                    wrappedKey,
                    key: wrappingKey,
                    aad: keyAAD(
                        for: envelope.packageID,
                        version: envelope.keyAADVersion ?? envelope.schemaVersion
                    )
                )
            } else {
                guard let storedKey = envelope.publicContentKey else {
                    throw PatchPackageError.invalidPasswordOrCorruptedPackage
                }
                contentKey = storedKey
            }
            return try decode(envelope: envelope, contentKey: contentKey)
        } catch let error as PatchPackageError {
            switch error {
            case .unsupportedFormat, .unsupportedVersion, .sizeLimitExceeded:
                throw error
            default:
                throw PatchPackageError.invalidPasswordOrCorruptedPackage
            }
        } catch {
            throw PatchPackageError.invalidPasswordOrCorruptedPackage
        }
    }

    static func decode(_ data: Data, contentKey: Data) throws -> DecodedPatchPackage {
        do {
            let envelope = try parseEnvelope(data)
            return try decode(envelope: envelope, contentKey: contentKey)
        } catch let error as PatchPackageError {
            switch error {
            case .unsupportedFormat, .unsupportedVersion, .sizeLimitExceeded:
                throw error
            default:
                throw PatchPackageError.invalidPasswordOrCorruptedPackage
            }
        } catch {
            throw PatchPackageError.invalidPasswordOrCorruptedPackage
        }
    }

    static func update(
        _ originalData: Data,
        project: PatchProject,
        contentKey: Data,
        schemaVersion requestedSchemaVersion: Int? = nil
    ) throws -> Data {
        let oldEnvelope = try parseEnvelope(originalData)
        guard project.id == oldEnvelope.packageID,
              fingerprint(contentKey) == oldEnvelope.keyFingerprint
        else {
            throw PatchPackageError.invalidPasswordOrCorruptedPackage
        }
        try validate(project)
        let schemaVersion = requestedSchemaVersion ?? oldEnvelope.schemaVersion
        guard (minimumSchemaVersion...latestSchemaVersion).contains(schemaVersion) else {
            throw PatchPackageError.unsupportedVersion
        }
        guard !project.isPrivate || oldEnvelope.isPasswordProtected else {
            throw PatchPackageError.privatePatchRequiresPassword
        }
        guard !project.isPrivate || schemaVersion >= 3 else {
            throw PatchPackageError.unsupportedVersion
        }
        let envelope = try makeEnvelope(
            project: project,
            schemaVersion: schemaVersion,
            keyAADVersion: oldEnvelope.isPasswordProtected
                ? (oldEnvelope.keyAADVersion ?? oldEnvelope.schemaVersion)
                : nil,
            contentKey: contentKey,
            isPasswordProtected: oldEnvelope.isPasswordProtected,
            kdfSalt: oldEnvelope.kdfSalt,
            kdfIterations: oldEnvelope.kdfIterations,
            wrappedContentKey: oldEnvelope.wrappedContentKey,
            publicContentKey: oldEnvelope.publicContentKey
        )
        return try serialize(envelope)
    }

    private static func makeEnvelope(
        project: PatchProject,
        schemaVersion: Int,
        keyAADVersion: Int?,
        contentKey: Data,
        isPasswordProtected: Bool,
        kdfSalt: Data?,
        kdfIterations: Int?,
        wrappedContentKey: Data?,
        publicContentKey: Data?
    ) throws -> Envelope {
        let digests = Dictionary(uniqueKeysWithValues: project.rules.map {
            ($0.id.uuidString, Data(SHA256.hash(data: $0.replacementData)))
        })
        let payload = Payload(project: project, replacementDigests: digests)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let payloadData = try encoder.encode(payload)
        let encryptedPayload = try seal(
            payloadData,
            key: contentKey,
            aad: payloadAAD(for: project.id, version: schemaVersion)
        )

        return Envelope(
            schemaVersion: schemaVersion,
            keyAADVersion: keyAADVersion,
            packageID: project.id,
            isPasswordProtected: isPasswordProtected,
            kdfSalt: kdfSalt,
            kdfIterations: kdfIterations,
            wrappedContentKey: wrappedContentKey,
            publicContentKey: publicContentKey,
            keyFingerprint: fingerprint(contentKey),
            encryptedPayload: encryptedPayload
        )
    }

    private static func decode(envelope: Envelope, contentKey: Data) throws -> DecodedPatchPackage {
        guard contentKey.count == 32,
              fingerprint(contentKey) == envelope.keyFingerprint
        else {
            throw PatchPackageError.invalidPasswordOrCorruptedPackage
        }
        let payloadData = try open(
            envelope.encryptedPayload,
            key: contentKey,
            aad: payloadAAD(for: envelope.packageID, version: envelope.schemaVersion)
        )
        let decoder = PropertyListDecoder()
        let payload = try decoder.decode(Payload.self, from: payloadData)
        guard payload.project.id == envelope.packageID else {
            throw PatchPackageError.invalidPasswordOrCorruptedPackage
        }
        guard !payload.project.isPrivate
                || (envelope.schemaVersion >= 3 && envelope.isPasswordProtected) else {
            throw PatchPackageError.invalidPasswordOrCorruptedPackage
        }
        try validate(payload.project)
        guard payload.replacementDigests.count == payload.project.rules.count else {
            throw PatchPackageError.invalidPasswordOrCorruptedPackage
        }
        for rule in payload.project.rules {
            let actual = Data(SHA256.hash(data: rule.replacementData))
            guard payload.replacementDigests[rule.id.uuidString] == actual else {
                throw PatchPackageError.invalidPasswordOrCorruptedPackage
            }
        }
        return DecodedPatchPackage(project: payload.project, contentKey: contentKey)
    }

    static func validate(_ project: PatchProject) throws {
        let name = project.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let author = project.author.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty,
              name.utf8.count <= 120,
              author == project.author,
              author.utf8.count <= PatchPackageLimits.maximumAuthorBytes,
              !author.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !project.allBundleIdentifiers.isEmpty else {
            throw PatchPackageError.invalidProject
        }
        var bundles = Set<String>()
        for suppliedBundleID in project.bundleIdentifiers {
            let bundleID = try PatchPathValidator.canonicalBundleIdentifier(suppliedBundleID)
            guard bundleID == suppliedBundleID,
                  bundles.insert(bundleID).inserted else {
                throw PatchPackageError.invalidProject
            }
        }
        var targets = Set<String>()
        var ruleIDs = Set<UUID>()
        var directoryIDs = Set<UUID>()
        var directoryTargets = Set<String>()
        for directory in project.directories {
            let bundleID = try PatchPathValidator.canonicalBundleIdentifier(directory.bundleID)
            let relativePath = try PatchPathValidator.canonicalRelativePath(directory.relativePath)
            guard bundleID == directory.bundleID,
                  relativePath == directory.relativePath,
                  directoryIDs.insert(directory.id).inserted else {
                throw PatchPackageError.invalidProject
            }
            if !bundles.isEmpty, !bundles.contains(bundleID) {
                throw PatchPackageError.invalidProject
            }
            guard directoryTargets.insert(bundleID + "\0" + relativePath).inserted else {
                throw PatchPackageError.duplicateTarget
            }
        }
        for rule in project.rules {
            let bundleID = try PatchPathValidator.canonicalBundleIdentifier(rule.bundleID)
            let relativePath = try PatchPathValidator.canonicalRelativePath(rule.relativePath)
            guard bundleID == rule.bundleID,
                  relativePath == rule.relativePath,
                  ruleIDs.insert(rule.id).inserted,
                  !rule.replacementFilename.isEmpty,
                  rule.replacementFilename.utf8.count <= 255,
                  !rule.replacementFilename.contains("/"),
                  !rule.replacementFilename.contains("\\"),
                  !rule.replacementFilename.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
            else {
                throw PatchPackageError.invalidProject
            }
            if !bundles.isEmpty, !bundles.contains(bundleID) {
                throw PatchPackageError.invalidProject
            }
            let targetKey = bundleID + "\0" + relativePath
            guard targets.insert(targetKey).inserted,
                  !directoryTargets.contains(targetKey) else {
                throw PatchPackageError.duplicateTarget
            }
        }
    }

    private static func parseEnvelope(_ data: Data) throws -> Envelope {
        guard data.count > magic.count,
              data.prefix(magic.count) == magic
        else {
            throw PatchPackageError.unsupportedFormat
        }
        let encoded = data.dropFirst(magic.count)
        let envelope: Envelope
        do {
            envelope = try PropertyListDecoder().decode(Envelope.self, from: Data(encoded))
        } catch {
            throw PatchPackageError.invalidPasswordOrCorruptedPackage
        }
        guard (minimumSchemaVersion...latestSchemaVersion).contains(envelope.schemaVersion) else {
            throw PatchPackageError.unsupportedVersion
        }
        guard envelope.keyFingerprint.count == 32,
              envelope.encryptedPayload.count >= 28
        else {
            throw PatchPackageError.invalidPasswordOrCorruptedPackage
        }
        if envelope.isPasswordProtected {
            guard envelope.publicContentKey == nil,
                  (minimumSchemaVersion...latestSchemaVersion).contains(
                    envelope.keyAADVersion ?? envelope.schemaVersion
                  ),
                  envelope.kdfSalt?.count == 16,
                  let iterations = envelope.kdfIterations,
                  iterations >= PatchPackageLimits.minimumKDFIterations,
                  iterations <= PatchPackageLimits.maximumKDFIterations,
                  envelope.wrappedContentKey != nil
            else {
                throw PatchPackageError.invalidPasswordOrCorruptedPackage
            }
        } else {
            guard envelope.kdfSalt == nil,
                  envelope.kdfIterations == nil,
                  envelope.wrappedContentKey == nil,
                  envelope.publicContentKey?.count == 32
            else {
                throw PatchPackageError.invalidPasswordOrCorruptedPackage
            }
        }
        return envelope
    }

    private static func serialize(_ envelope: Envelope) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let body = try encoder.encode(envelope)
        var result = magic
        result.append(body)
        return result
    }

    private static func seal(_ plaintext: Data, key: Data, aad: Data) throws -> Data {
        guard key.count == 32 else {
            throw PatchPackageError.invalidPasswordOrCorruptedPackage
        }
        let sealed = try AES.GCM.seal(plaintext, using: SymmetricKey(data: key), authenticating: aad)
        guard let combined = sealed.combined else {
            throw PatchPackageError.invalidPasswordOrCorruptedPackage
        }
        return combined
    }

    private static func open(_ ciphertext: Data, key: Data, aad: Data) throws -> Data {
        guard key.count == 32 else {
            throw PatchPackageError.invalidPasswordOrCorruptedPackage
        }
        let box = try AES.GCM.SealedBox(combined: ciphertext)
        return try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: aad)
    }

    private static func deriveKey(password: String, salt: Data, iterations: Int) throws -> Data {
        guard iterations >= PatchPackageLimits.minimumKDFIterations,
              iterations <= PatchPackageLimits.maximumKDFIterations else {
            throw PatchPackageError.invalidPasswordOrCorruptedPackage
        }
        let passwordData = Data(password.utf8)
        let derivedKeyLength = 32
        var output = Data(count: derivedKeyLength)
        let status = output.withUnsafeMutableBytes { outputBuffer in
            passwordData.withUnsafeBytes { passwordBuffer in
                salt.withUnsafeBytes { saltBuffer in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBuffer.bindMemory(to: Int8.self).baseAddress,
                        passwordData.count,
                        saltBuffer.bindMemory(to: UInt8.self).baseAddress,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(iterations),
                        outputBuffer.bindMemory(to: UInt8.self).baseAddress,
                        derivedKeyLength
                    )
                }
            }
        }
        guard status == kCCSuccess else {
            throw PatchPackageError.invalidPasswordOrCorruptedPackage
        }
        return output
    }

    private static func randomData(count: Int) throws -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else {
            throw PatchPackageError.invalidProject
        }
        return data
    }

    private static func fingerprint(_ key: Data) -> Data {
        Data(SHA256.hash(data: key))
    }

    private static func keyAAD(for packageID: UUID, version: Int) -> Data {
        Data("3105PATCH/v\(version)/key/\(packageID.uuidString)".utf8)
    }

    private static func payloadAAD(for packageID: UUID, version: Int) -> Data {
        Data("3105PATCH/v\(version)/payload/\(packageID.uuidString)".utf8)
    }
}


// MARK: - Authenticated online library, restricted to the app-owned workspace.
import UIKit

private struct ExternalFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}
private let onlineChanged = Notification.Name("WQExternalOnlineChanged")
private let catalogChanged = Notification.Name("WQExternalOnlineCatalogChanged")

private func hashBytes(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private struct OnlineEntry: Codable, Sendable {
    let name: String
    let hash: String
    let identifier: UUID
    let categories: [Int]
    let passwordProtected: Bool
}
private struct OnlineManifest: Codable, Sendable {
    let version: String?
    let entries: [OnlineEntry]
}
private struct CatalogItem: Decodable { let nome: String; let sha256: String? }
private struct RemoteVersion: Decodable {
    let versao: String
    let quantidade: Int?
    enum CodingKeys: String, CodingKey { case versao, quantidade }
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        if let value = try? fields.decode(String.self, forKey: .versao) { versao = value }
        else { versao = String(try fields.decode(Int64.self, forKey: .versao)) }
        quantidade = try fields.decodeIfPresent(Int.self, forKey: .quantidade)
    }
}
private struct LicenseReply: Decodable {
    let valido: Bool?
    let expires: Double?
    let lifetime: Bool?
    let erro: String?
    let motivo: String?
    let cacheProtectionKey: String?
    let syncSessionTag: String?
    let activeUsers: Int?
}
private struct EmptyReply: Decodable { let app: String; let vazio: Bool }

private enum OnlineDisk {
    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WQExternalOnline", isDirectory: true)
    }
    static var cache: URL { root.appendingPathComponent("cache", isDirectory: true) }
    static var manifest: URL { cache.appendingPathComponent("manifest.sealed") }
    static func package(_ hash: String) -> URL { cache.appendingPathComponent(hash + ".sealed") }
    static let aad = Data("WQ-EXTERNAL-CACHE-1".utf8)
    static func ensure() throws {
        let fm = FileManager.default
        let support = root.deletingLastPathComponent()
        try fm.createDirectory(at: support, withIntermediateDirectories: true)
        for directory in [support, root, cache] {
            if !fm.fileExists(atPath: directory.path) { try fm.createDirectory(at: directory, withIntermediateDirectories: false) }
            let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else { throw ExternalFailure("Pasta de cache inválida.") }
        }
    }
    static func read(_ url: URL, key: SymmetricKey) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw ExternalFailure("Cache inválido.") }
        return try AES.GCM.open(AES.GCM.SealedBox(combined: Data(contentsOf: url)), using: key, authenticating: aad)
    }
    static func write(_ data: Data, to url: URL, key: SymmetricKey) throws {
        guard let combined = try AES.GCM.seal(data, using: key, authenticating: aad).combined else {
            throw ExternalFailure("Não foi possível proteger o cache.")
        }
        try combined.write(to: url, options: [.atomic, .completeFileProtection])
    }
    static func validHash(_ text: String) -> Bool {
        text.utf8.count == 64 && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    static func load(key: SymmetricKey) throws -> OnlineManifest {
        let result = try JSONDecoder().decode(OnlineManifest.self, from: read(manifest, key: key))
        guard result.entries.allSatisfy({ validHash($0.hash) &&
            FileManager.default.fileExists(atPath: package($0.hash).path) }) else { throw ExternalFailure("Cache incompleto.") }
        return result
    }
}

private enum SavedLicense {
    static let service = "WQExternalOnline.License"
    static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: "license"]
    }
    static func read() -> String {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
    static func save(_ value: String) {
        let changes: [String: Any] = [kSecValueData as String: Data(value.utf8)]
        if SecItemUpdate(query as CFDictionary, changes as CFDictionary) == errSecItemNotFound {
            var q = query
            q[kSecValueData as String] = Data(value.utf8)
            q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            _ = SecItemAdd(q as CFDictionary, nil)
        }
    }
    static func clear() { _ = SecItemDelete(query as CFDictionary) }
}

// Reversible application of package contents ONLY to an existing local project copy.
// No lookup of another app, entitlement changes, or OS/container access.
private enum LocalWorkspace {
    struct FileRecord: Codable {
        let relative: String
        let before: String
        let after: String
        let backup: String
    }
    struct Receipt: Codable {
        let id: UUID
        let records: [FileRecord]
        let completed: Bool?
    }
    static var root: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WQ External", isDirectory: true)
            .appendingPathComponent("Projetos locais", isDirectory: true)
    }
    static var journals: URL { OnlineDisk.root.appendingPathComponent("local-transactions", isDirectory: true) }
    static func folder(_ id: UUID) -> URL { journals.appendingPathComponent(id.uuidString, isDirectory: true) }
    static func journal(_ id: UUID) -> URL { folder(id).appendingPathComponent("receipt.json") }
    static func active(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: journal(id).path) }
    static func pending(_ id: UUID) -> Bool {
        guard active(id) else { return false }
        return (try? readReceipt(id).completed) != true
    }
    private static func createLocalDirectory(_ url: URL) throws {
        if !FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        }
        try checkDirectory(url)
    }
    static func ensure() throws {
        let docs = root.deletingLastPathComponent().deletingLastPathComponent()
        try checkDirectory(docs)
        try createLocalDirectory(root.deletingLastPathComponent())
        try createLocalDirectory(root)
        let support = OnlineDisk.root.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try checkDirectory(support)
        try createLocalDirectory(OnlineDisk.root)
        try createLocalDirectory(journals)
    }
    private static func checkDirectory(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw ExternalFailure("Pasta local inválida.") }
    }
    private static func target(_ relative: String) throws -> URL {
        let canonical = try PatchPathValidator.canonicalRelativePath(relative)
        let parts = canonical.split(separator: "/")
        guard parts.count > 1, let finalPart = parts.last else { throw ExternalFailure("Caminho local inválido.") }
        var url = root
        try checkDirectory(root.deletingLastPathComponent())
        try checkDirectory(root)
        for part in parts.dropLast() {
            url.appendPathComponent(String(part), isDirectory: true)
            try checkDirectory(url)
        }
        url.appendPathComponent(String(finalPart))
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw ExternalFailure("Aplique somente sobre arquivos existentes na sua cópia local.")
        }
        return url
    }
    private static func read(_ url: URL) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw ExternalFailure("Arquivo local inválido.") }
        return try Data(contentsOf: url, options: .mappedIfSafe)
    }
    private static func readReceipt(_ id: UUID) throws -> Receipt {
        try JSONDecoder().decode(Receipt.self, from: read(journal(id)))
    }
    private static func occupied() throws -> Set<String> {
        let dirs = try FileManager.default.contentsOfDirectory(at: journals, includingPropertiesForKeys: nil)
        var all = Set<String>()
        for dir in dirs {
            guard let id = UUID(uuidString: dir.lastPathComponent), active(id) else { continue }
            for record in try readReceipt(id).records { all.insert(record.relative.precomposedStringWithCanonicalMapping.lowercased()) }
        }
        return all
    }
    static func apply(_ project: PatchProject) throws {
        try ensure()
        guard !active(project.id), !project.rules.isEmpty else { throw ExternalFailure("Pacote ativo ou sem substituições.") }
        let occupied = try occupied()
        let fm = FileManager.default
        let tx = folder(project.id)
        guard !fm.fileExists(atPath: tx.path) else { throw ExternalFailure("Transação anterior precisa de revisão.") }
        try fm.createDirectory(at: tx, withIntermediateDirectories: false)
        var records: [FileRecord] = []
        var replacements: [Data] = []
        do {
            var seen = Set<String>()
            for rule in project.rules {
                let bundle = try PatchPathValidator.canonicalBundleIdentifier(rule.bundleID)
                let relative = bundle + "/" + (try PatchPathValidator.canonicalRelativePath(rule.relativePath))
                guard rule.hasReplacement, !occupied.contains(relative.precomposedStringWithCanonicalMapping.lowercased()),
                      seen.insert(relative.precomposedStringWithCanonicalMapping.lowercased()).inserted else { throw ExternalFailure("Conflito com outro pacote local.") }
                let url = try target(relative)
                let original = try read(url)
                let backup = String(records.count) + ".backup"
                try original.write(to: tx.appendingPathComponent(backup), options: [.atomic, .completeFileProtection])
                records.append(FileRecord(relative: relative, before: hashBytes(original), after: hashBytes(rule.replacementData), backup: backup))
                replacements.append(rule.replacementData)
            }
            try JSONEncoder().encode(Receipt(id: project.id, records: records, completed: false)).write(to: journal(project.id), options: [.atomic, .completeFileProtection])
        } catch {
            try? fm.removeItem(at: tx)
            throw error
        }
        do {
            for (index, record) in records.enumerated() {
                let destination = try target(record.relative)
                guard hashBytes(try read(destination)) == record.before else { throw ExternalFailure("Um arquivo local mudou antes da aplicação.") }
                try replacements[index].write(to: destination, options: .atomic)
                guard hashBytes(try read(destination)) == record.after else { throw ExternalFailure("Falha na verificação da substituição.") }
            }
            try JSONEncoder().encode(Receipt(id: project.id, records: records, completed: true)).write(to: journal(project.id), options: [.atomic, .completeFileProtection])
        } catch {
            // Any written file is restored; a conflicting file keeps its journal.
            do { try restore(project.id) }
            catch { throw ExternalFailure("Aplicação incompleta; recibo preservado. Revise a cópia local antes de restaurar.") }
            throw error
        }
    }
    static func restoreAll() throws -> Int {
        try ensure()
        let dirs = try FileManager.default.contentsOfDirectory(at: journals, includingPropertiesForKeys: nil)
        var count = 0
        for dir in dirs {
            guard let id = UUID(uuidString: dir.lastPathComponent), active(id) else { continue }
            try restore(id)
            count += 1
        }
        return count
    }
    static func restore(_ id: UUID) throws {
        try ensure()
        let receipt = try readReceipt(id)
        guard receipt.id == id else { throw ExternalFailure("Recibo inválido.") }
        // Validate EVERY backup and current file before writing anything.
        var items: [(URL, Data, FileRecord)] = []
        for (index, record) in receipt.records.enumerated() {
            guard record.backup == String(index) + ".backup" else { throw ExternalFailure("Recibo inválido.") }
            let destination = try target(record.relative)
            let original = try read(folder(id).appendingPathComponent(record.backup))
            let current = hashBytes(try read(destination))
            guard hashBytes(original) == record.before, current == record.before || current == record.after else {
                throw ExternalFailure("Arquivo local alterado fora da transação. O backup foi preservado.")
            }
            items.append((destination, original, record))
        }
        for (destination, original, record) in items {
            let current = hashBytes(try read(destination))
            guard current == record.before || current == record.after else { throw ExternalFailure("Arquivo local alterado durante a restauração.") }
            if current != record.before { try original.write(to: destination, options: .atomic) }
            guard hashBytes(try read(destination)) == record.before else { throw ExternalFailure("Restauração não verificada.") }
        }
        try FileManager.default.removeItem(at: folder(id))
    }
}

// MARK: - Bridge consumed by the native UIKit login and catalog.
@MainActor
@objc(WQExternalOnline)
final class WQExternalOnline: NSObject {
    @objc static let shared = WQExternalOnline()
    @objc private(set) var authorized = false
    @objc private(set) var busy = false
    @objc private(set) var syncing = false
    @objc private(set) var message = ""
    @objc private(set) var expiryText = "—"
    @objc private(set) var activeUsersText = "—"
    @objc private(set) var syncText = "Desconectado"
    @objc var storedKey: String { SavedLicense.read() }

    private let validateURL = URL(string: "https://teus7x-api.teus7x.workers.dev/validate")!
    private let filesURL = URL(string: "https://arquivos-api.teus7x.workers.dev/3105")!
    private let socketURL = URL(string: "wss://sync-3105.teus7x.workers.dev/ws")!
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()
    private var key = ""
    private var device = ""
    private var protection: SymmetricKey?
    private var protectionFingerprint: String?
    private var toggling = false
    private var tag = ""
    private var expiry: Date?
    private var generation = UUID()
    private var manifest = OnlineManifest(version: nil, entries: [])
    private var socketJob: Task<Void, Never>?
    private var syncJob: Task<Void, Never>?
    private var expiryJob: Task<Void, Never>?
    private var validationJob: Task<Void, Never>?
    private var rerunSync = false
    private var rerunManual = false
    private var activeScene = true

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(foreground), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(background), name: UIApplication.didEnterBackgroundNotification, object: nil)
    }
    private func changed() { NotificationCenter.default.post(name: onlineChanged, object: nil) }
    private func catalogUpdated() { NotificationCenter.default.post(name: catalogChanged, object: nil) }

    @objc(loginWithKey:completion:)
    func login(withKey input: String, completion: @escaping (Bool, String) -> Void) {
        guard !busy else { completion(false, "Aguarde a validação."); return }
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, let id = UIDevice.current.identifierForVendor?.uuidString else {
            completion(false, "Informe a chave para continuar."); return
        }
        clearSession(message: "", forget: false)
        key = value; device = id; busy = true; changed()
        let current = generation
        validationJob = Task {
            do {
                try await verify(generation: current)
                guard generation == current, authorized else { return }
                busy = false; changed()
                completion(true, "")
                loadCacheOrSync()
                beginSocket()
            } catch {
                guard generation == current else { return }
                let text = error.localizedDescription
                clearSession(message: text, forget: false)
                completion(false, text)
            }
        }
    }

    @objc func logout() { clearSession(message: "Sessão encerrada.", forget: true) }

    private func clearSession(message text: String, forget: Bool) {
        generation = UUID()
        socketJob?.cancel(); socketJob = nil
        syncJob?.cancel(); syncJob = nil
        expiryJob?.cancel(); expiryJob = nil
        validationJob?.cancel(); validationJob = nil
        authorized = false; busy = false; syncing = false
        protection = nil; protectionFingerprint = nil; key = ""; tag = ""; expiry = nil; device = ""
        expiryText = "—"; activeUsersText = "—"; syncText = "Desconectado"
        manifest = OnlineManifest(version: nil, entries: [])
        rerunSync = false; rerunManual = false
        if forget { SavedLicense.clear() }
        message = text; changed(); catalogUpdated()
    }

    private func check(_ current: UUID) throws {
        try Task.checkCancellation()
        guard current == generation else { throw CancellationError() }
    }
    private func requestJSON(_ body: [String: Any]) async throws -> (Data, Int) {
        var request = URLRequest(url: validateURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ExternalFailure("Resposta do servidor inválida.") }
        return (data, http.statusCode)
    }
    private func verify(generation current: UUID) async throws {
        let (data, status) = try await requestJSON(["key":key, "device":device, "cacheProtection":1, "syncEvents":1])
        try check(current)
        guard status < 500, status != 429 else { throw ExternalFailure("Servidor indisponível. Tente novamente.") }
        let reply = try JSONDecoder().decode(LicenseReply.self, from: data)
        guard status == 200, reply.valido == true else {
            SavedLicense.clear()
            let labels = ["blocked":"Chave bloqueada", "expired":"Chave expirada", "frozen":"Chave pausada",
                          "invalid":"Chave inválida", "device":"Limite de dispositivos atingido"]
            throw ExternalFailure(labels[reply.motivo ?? ""] ?? reply.erro ?? "Não foi possível validar a chave.")
        }
        let deadline: Date?
        if reply.lifetime == true { deadline = nil }
        else {
            guard let ms = reply.expires, ms.isFinite, ms > 0 else { throw ExternalFailure("Validade inválida.") }
            let date = Date(timeIntervalSince1970: ms / 1000)
            guard date > Date() else { throw ExternalFailure("Chave expirada.") }
            deadline = date
        }
        guard let encoded = reply.cacheProtectionKey, let bytes = Data(base64Encoded: encoded), bytes.count == 32,
              let returnedTag = reply.syncSessionTag, returnedTag.utf8.count == 43,
              returnedTag.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 })
        else { throw ExternalFailure("Servidor sem proteção ou sincronização compatível.") }
        let wasAuthorized = authorized
        let oldTag = tag
        let oldFingerprint = protectionFingerprint
        protection = SymmetricKey(data: bytes)
        protectionFingerprint = hashBytes(bytes)
        tag = returnedTag; expiry = deadline; authorized = true
        expiryText = deadline.map { DateFormatter.localizedString(from: $0, dateStyle: .short, timeStyle: .short) } ?? "Vitalícia"
        if let count = reply.activeUsers, count >= 0 { activeUsersText = String(count) }
        SavedLicense.save(key)
        message = ""; changed(); scheduleExpiry()
        // Restart only when the API issues a different subscription.
        if wasAuthorized && oldTag != returnedTag {
            socketJob?.cancel(); socketJob = nil
            beginSocket()
        }
        if wasAuthorized, oldFingerprint != protectionFingerprint {
            syncJob?.cancel(); syncJob = nil; syncing = false
            manifest = OnlineManifest(version: nil, entries: [])
            catalogUpdated(); requestSync(force: true)
        }
    }

    private func scheduleExpiry() {
        expiryJob?.cancel()
        guard let expiry else { return }
        let current = generation
        expiryJob = Task {
            let seconds = min(max(0, expiry.timeIntervalSinceNow), 86_400)
            do { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) } catch { return }
            guard generation == current, authorized else { return }
            if expiry <= Date() { clearSession(message: "Chave expirada.", forget: true) }
            else { scheduleExpiry() }
        }
    }

    @objc private func foreground() {
        activeScene = true
        guard authorized else { return }
        if let expiry, expiry <= Date() { clearSession(message: "Chave expirada.", forget: true); return }
        queueValidation()
        beginSocket()
    }
    @objc private func background() {
        activeScene = false
        socketJob?.cancel(); socketJob = nil
    }

    private func queueValidation() {
        guard authorized, !busy else { return }
        let current = generation
        busy = true
        validationJob = Task {
            do {
                try await verify(generation: current)
                guard generation == current else { return }
                busy = false; changed()
            } catch {
                guard generation == current else { return }
                clearSession(message: error.localizedDescription, forget: false)
            }
        }
    }

    private func beginSocket() {
        guard authorized, activeScene, socketJob == nil else { return }
        let current = generation, expectedTag = tag
        socketJob = Task {
            var delay: UInt64 = 2
            var outage = Date()
            while !Task.isCancelled, generation == current, authorized, activeScene, tag == expectedTag {
                syncText = "Conectando"; changed()
                var request = URLRequest(url: socketURL, timeoutInterval: 15)
                request.setValue(expectedTag, forHTTPHeaderField: "x-sync-session")
                let socket = session.webSocketTask(with: request)
                socket.resume()
                let link = LinkState()
                let watchdog = Task {
                    do {
                        try await Task.sleep(nanoseconds: 15_000_000_000)
                        guard link.ready else { socket.cancel(with: .goingAway, reason: nil); return }
                        while !Task.isCancelled {
                            let sent = Date()
                            try await socket.send(.string("ping"))
                            try await Task.sleep(nanoseconds: 15_000_000_000)
                            guard link.pong >= sent else { socket.cancel(with: .goingAway, reason: nil); return }
                            try await Task.sleep(nanoseconds: 30_000_000_000)
                        }
                    } catch { if !Task.isCancelled { socket.cancel(with: .goingAway, reason: nil) } }
                }
                do {
                    try await withTaskCancellationHandler(operation: {
                        while !Task.isCancelled {
                            let received = try await socket.receive()
                            try check(current)
                            guard tag == expectedTag else { return }
                            let data: Data
                            switch received {
                            case .string(let text):
                                if text == "pong" { link.pong = Date(); continue }
                                data = Data(text.utf8)
                            case .data(let value): data = value
                            @unknown default: continue
                            }
                            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String:Any],
                                  let type = object["type"] as? String else { continue }
                            switch type {
                            case "sync_ready":
                                guard object["licenseSubscribed"] as? Bool == true else {
                                    socket.cancel(with: .goingAway, reason: nil); return
                                }
                                guard !link.ready else { continue }
                                link.ready = true; delay = 2; outage = Date()
                                syncText = "Online"; changed()
                                queueValidation()
                                if !syncing { requestSync(force: false) }
                            case "catalog_changed":
                                if link.ready { requestSync(force: false) }
                            case "license_changed":
                                guard link.ready, let reason = object["reason"] as? String else { continue }
                                if reason == "revalidate" { queueValidation() }
                                else if ["blocked","expired","frozen","invalid","device"].contains(reason) {
                                    let reasons = ["blocked":"Chave bloqueada", "expired":"Chave expirada", "frozen":"Chave pausada", "device":"Dispositivo desvinculado"]
                                    clearSession(message: reasons[reason] ?? "Chave inválida", forget: true)
                                    return
                                }
                            case "stats_updated":
                                if let count = object["activeUsers"] as? Int, count >= 0 { activeUsersText = String(count); changed() }
                            default: break
                            }
                        }
                    }, onCancel: { socket.cancel(with: .goingAway, reason: nil) })
                } catch { /* reconnect with backoff, not HTTP polling */ }
                watchdog.cancel(); socket.cancel(with: .goingAway, reason: nil)
                guard !Task.isCancelled, generation == current, activeScene, tag == expectedTag else { return }
                if link.ready { outage = Date() }
                if Date().timeIntervalSince(outage) >= 60 {
                    clearSession(message: "Conexão em tempo real indisponível. Entre novamente.", forget: false); return
                }
                syncText = "Reconectando"; changed()
                do { try await Task.sleep(nanoseconds: delay * 1_000_000_000) } catch { return }
                delay = min(delay * 2, 15)
            }
        }
    }
    @MainActor private final class LinkState { var ready = false; var pong = Date.distantPast }

    private func loadCacheOrSync() {
        guard let protection else { return }
        do {
            try OnlineDisk.ensure(); manifest = try OnlineDisk.load(key: protection); catalogUpdated()
        } catch { requestSync(force: true) }
    }

    @objc func refreshCatalog() { requestSync(force: true) }

    private func requestSync(force: Bool) {
        guard authorized, protection != nil else { return }
        if syncing { rerunSync = true; rerunManual = rerunManual || force; return }
        syncing = true; message = ""; changed()
        let current = generation
        syncJob = Task {
            do { try await updateCatalog(force: force, current: current) }
            catch {
                if current == generation, !Task.isCancelled {
                    message = "Catálogo anterior preservado: " + error.localizedDescription
                }
            }
            guard current == generation, !Task.isCancelled else { return }
            syncing = false; syncJob = nil; changed()
            if rerunSync {
                let forceNext = rerunManual; rerunSync = false; rerunManual = false
                requestSync(force: forceNext)
            }
        }
    }
    private func pull(_ name: String) async throws -> (Data, Int) {
        var request = URLRequest(url: filesURL.appendingPathComponent(name), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue(Data(key.utf8).base64EncodedString(), forHTTPHeaderField: "x-license-key")
        request.setValue(device, forHTTPHeaderField: "x-device-id")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ExternalFailure("Resposta inválida.") }
        return (data, http.statusCode)
    }
    private func safeName(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 255 && !value.hasPrefix(".") &&
            !value.contains("/") && !value.contains("\\") && !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    private func updateCatalog(force: Bool, current: UUID) async throws {
        guard let protection else { throw ExternalFailure("Chave não validada.") }
        try OnlineDisk.ensure()
        let remoteVersion: RemoteVersion?
        if let (bytes, status) = try? await pull("versao"), status == 200 {
            remoteVersion = try? JSONDecoder().decode(RemoteVersion.self, from: bytes)
        } else { remoteVersion = nil }
        try check(current)
        if !force, let remoteVersion, remoteVersion.versao == manifest.version,
           remoteVersion.quantidade == nil || remoteVersion.quantidade == manifest.entries.count,
           (try? OnlineDisk.load(key: protection)) != nil { return }
        let (listBytes, status) = try await pull("catalogo")
        try check(current)
        guard status == 200 || status == 409 else { throw ExternalFailure("Servidor de arquivos recusou a consulta.") }
        let items: [CatalogItem] = status == 409 ? [] : try JSONDecoder().decode([CatalogItem].self, from: listBytes)
        guard items.count <= 5000, Set(items.map { $0.nome.lowercased() }).count == items.count,
              items.allSatisfy({ safeName($0.nome) }) else { throw ExternalFailure("Catálogo inválido.") }
        if items.isEmpty {
            let (data, response) = try await requestJSON(["key":key, "device":device, "confirmarVazio":"3105"])
            try check(current)
            let reply = try JSONDecoder().decode(EmptyReply.self, from: data)
            guard response == 200, reply.app == "3105", reply.vazio else { throw ExternalFailure("Catálogo vazio não confirmado.") }
        }
        // Keep each previous active entry even if the panel removed it; the receipt remains restorable.
        let old = manifest.entries
        var next: [OnlineEntry] = []
        var ids = Set<UUID>()
        for item in items {
            try check(current)
            guard (item.nome as NSString).pathExtension.lowercased() == "3105" else { continue }
            let expectedHash = item.sha256?.lowercased()
            if let expectedHash, !OnlineDisk.validHash(expectedHash) { throw ExternalFailure("Checksum inválido.") }
            if let prior = old.first(where: { $0.name == item.nome }), LocalWorkspace.active(prior.identifier) {
                next.append(prior); ids.insert(prior.identifier); continue
            }
            let data: Data
            if let expectedHash, let cached = try? OnlineDisk.read(OnlineDisk.package(expectedHash), key: protection),
               hashBytes(cached) == expectedHash { data = cached }
            else {
                let (bytes, code) = try await pull(item.nome)
                try check(current)
                guard code == 200, bytes.count <= 150_000_000 else { throw ExternalFailure("Falha ou limite de tamanho no arquivo \(item.nome).") }
                data = bytes
            }
            let digest = hashBytes(data)
            if let expectedHash, expectedHash != digest { throw ExternalFailure("Checksum não confere.") }
            let inspected = try await Task.detached(priority: .utility) {
                let summary = try PatchPackageCodec.inspect(data)
                let project: PatchProject? = summary.isPasswordProtected ? nil : try PatchPackageCodec.decode(data, password: nil).project
                return (summary, project)
            }.value
            try check(current)
            let summary = inspected.0
            guard ids.insert(summary.packageID).inserted else { throw ExternalFailure("Pacote duplicado.") }
            let categories = inspected.1.map { Self.categories(project: $0) } ?? [4]
            try OnlineDisk.write(data, to: OnlineDisk.package(digest), key: protection)
            next.append(OnlineEntry(name: item.nome, hash: digest, identifier: summary.packageID,
                                    categories: categories, passwordProtected: summary.isPasswordProtected))
        }
        for prior in old where LocalWorkspace.active(prior.identifier) && !ids.contains(prior.identifier) { next.append(prior) }
        guard items.isEmpty || !next.isEmpty else { throw ExternalFailure("Nenhum pacote .3105 válido.") }
        try check(current)
        let updated = OnlineManifest(version: remoteVersion?.versao, entries: next.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        try OnlineDisk.write(JSONEncoder().encode(updated), to: OnlineDisk.manifest, key: protection)
        manifest = updated; catalogUpdated()
        // Prune only obsolete encrypted cache files after commit, never while a package is being decoded.
        guard !toggling else { return }
        let keep = Set(next.map { $0.hash + ".sealed" } + ["manifest.sealed"])
        for url in (try? FileManager.default.contentsOfDirectory(at: OnlineDisk.cache, includingPropertiesForKeys: nil)) ?? [] {
            if url.pathExtension == "sealed", !keep.contains(url.lastPathComponent), OnlineDisk.validHash(url.deletingPathExtension().lastPathComponent) {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
    private static func categories(project: PatchProject) -> [Int] {
        let paths = (project.rules.map(\.relativePath) + project.directories.map(\.relativePath)).map { $0.lowercased() }
        var result = Set<Int>()
        let normal = "assetindexer.dpzcmlmuumo4oalw5h6onbhz1ei~3d"
        let max = "assetindexer.jv5ox4jagwmtes~2bqunuamjqr5s8~3d"
        let hologram = ["optionalavatarres_commonab_shader.huqjngnfgzzlkb4fsl7l9fg0are~3d", "shaders.bmhrmcsrcu9zirdgeggtmr1deoc~3d"]
        for path in paths {
            if path.split(separator: "/").contains(Substring(normal)) { result.insert(0) }
            if path.split(separator: "/").contains(Substring(max)) { result.insert(1) }
            if hologram.contains(where: path.contains) { result.insert(3) }
        }
        if !result.contains(3), paths.contains(where: { $0.hasPrefix("documents/contentcache/optional/ios/optionalavatarres/gameassetbundles/") }) { result.insert(2) }
        return result.isEmpty ? [4] : result.sorted()
    }

    @objc(entriesForCategory:)
    func entries(forCategory category: Int) -> [[String:Any]] {
        guard authorized else { return [] }
        return manifest.entries.filter { $0.categories.contains(category) }.map {
            ["name":$0.name, "active":LocalWorkspace.active($0.identifier), "online":true,
             "identifier":$0.identifier.uuidString, "passwordProtected":$0.passwordProtected,
             "pending":LocalWorkspace.pending($0.identifier)]
        }
    }
    @objc(togglePackage:password:completion:)
    func togglePackage(_ identifier: String, password: String?, completion: @escaping (Bool,String) -> Void) {
        guard authorized, !toggling, let protection, let id = UUID(uuidString: identifier),
              let entry = manifest.entries.first(where: { $0.identifier == id }) else {
            completion(false,"Valide sua chave ou aguarde a operação atual."); return
        }
        toggling = true
        let current = generation
        Task {
            defer { toggling = false; catalogUpdated() }
            do {
                try check(current)
                if LocalWorkspace.active(id) {
                    try await Task.detached(priority: .userInitiated) { try LocalWorkspace.restore(id) }.value
                    completion(true,"ARQUIVO RESTAURADO NA CÓPIA LOCAL.")
                } else {
                    let project = try await Task.detached(priority: .userInitiated) {
                        let raw = try OnlineDisk.read(OnlineDisk.package(entry.hash), key: protection)
                        guard hashBytes(raw) == entry.hash else { throw ExternalFailure("Arquivo inválido.") }
                        let decoded = try PatchPackageCodec.decode(raw, password: password)
                        guard decoded.project.id == id else { throw ExternalFailure("Identificador inválido.") }
                        return decoded.project
                    }.value
                    try check(current)
                    // Complete or roll back the isolated transaction even if the app is
                    // locked during the write; never abandon partially written user files.
                    try await Task.detached(priority: .userInitiated) { try LocalWorkspace.apply(project) }.value
                    completion(true,"ARQUIVO APLICADO NA CÓPIA LOCAL.")
                }
            } catch { completion(false,error.localizedDescription) }
        }
    }

    @objc(restoreLocalTransactions:)
    func restoreLocalTransactions(_ completion: @escaping (Bool,String) -> Void) {
        guard authorized, !toggling else { completion(false,"Aguarde a operação atual."); return }
        toggling = true
        Task {
            defer { toggling = false; catalogUpdated() }
            do {
                let count = try await Task.detached(priority: .userInitiated) { try LocalWorkspace.restoreAll() }.value
                completion(true,"\(count) transação(ões) locais restaurada(s).")
            } catch { completion(false,error.localizedDescription) }
        }
    }
    @objc func prepareWorkspace() -> String {
        do { try LocalWorkspace.ensure(); return LocalWorkspace.root.path }
        catch { return "" }
    }
}
