import CryptoKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(\.licenseActiveUsers) private var licenseActiveUsers
    @Environment(\.appLanguage) private var language
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @EnvironmentObject private var patchDraftCoordinator: PatchDraftCoordinator
    @EnvironmentObject private var patchStore: PatchProjectStore
    @EnvironmentObject private var repositoryStore: PackageRepositoryStore
    @AppStorage(FeatureVisibility.developerModeStorageKey)
    private var developerModeEnabled = true
    @State private var tabNavigation: AppTabNavigationState
    @State private var showChat = false
    @State private var showSettings = false
    @State private var showLogs = false

    init() {
#if targetEnvironment(simulator)
        let arguments = ProcessInfo.processInfo.arguments
        let initialTab: Int
        if arguments.contains("--simulate-new-tab") {
            initialTab = 1
        } else if arguments.contains("--simulate-sources-tab") {
            initialTab = 2
        } else if arguments.contains("--simulate-installed-tab")
                    || arguments.contains("--simulate-patch-tab")
                    || arguments.contains("--simulate-wallpaper-tab") {
            initialTab = 3
        } else if arguments.contains("--simulate-files-tab") {
            initialTab = 4
        } else if arguments.contains("--simulate-search-tab") {
            initialTab = 5
        } else {
            initialTab = AppSection.installed.rawValue
        }
        _tabNavigation = State(initialValue: AppTabNavigationState(selectedTab: initialTab))
        _showSettings = State(
            initialValue: arguments.contains("--simulate-settings")
        )
#else
        _tabNavigation = State(initialValue: AppTabNavigationState())
#endif
    }

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                regularLayout
            } else {
                compactLayout
            }
        }
        // Fundo natalino único, também atrás da barra de status.
        .background { TeusChristmasSky() }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    Image(systemName: "key.fill")
                        .font(.system(size: 12, weight: .bold))
                        .rotationEffect(.degrees(-45))
                        .foregroundStyle(Color(red: 0.24, green: 0.82, blue: 0.37))
                        .accessibilityHidden(true)
                    Text(licenseActiveUsers)
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color.white)
                    Text("ATIVOS")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.7)
                        .foregroundStyle(Color(white: 0.72))
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(Capsule().fill(Color(white: 0.105)))
                .overlay { Capsule().strokeBorder(Color(white: 0.22), lineWidth: 1) }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("topActiveUsersCounter")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity)
            // Transparente para não criar a faixa preta sobre o fundo animado.
            .background(Color.clear)
        }
        .overlay(alignment: .bottomTrailing) {
            Button { showChat = true } label: {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 54, height: 54)
                    .background {
                        Circle().fill(Color(red: 1, green: 0, blue: 0))
                    }
                    .overlay { Circle().strokeBorder(.white.opacity(0.27), lineWidth: 1) }
                    .shadow(color: .red.opacity(0.30), radius: 7, x: 0, y: 3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Abrir chat global")
            .padding(.trailing, 18)
            .padding(.bottom, 24)
        }
        .tint(AppTheme.accent)
        .imageScale(.small)
        .onChange(of: developerModeEnabled) { _ in
            tabNavigation.reconcileSelection(with: featureVisibility)
        }
        .onAppear {
            tabNavigation.reconcileSelection(with: featureVisibility)
        }
        .fullScreenCover(isPresented: $showChat) { TeusChatView() }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showLogs) { LogView() }
        .patchStorePresentation(patchStore)
        .repositoryStorePresentation(repositoryStore, patchStore: patchStore)
    }

    private var compactLayout: some View {
        CallProtectedDashboard()
    }

    private var regularLayout: some View {
        CallProtectedDashboard()
    }

    private var featureVisibility: FeatureVisibility {
        FeatureVisibility(developerModeEnabled: developerModeActive)
    }

    private var developerModeActive: Bool {
#if targetEnvironment(simulator)
        developerModeEnabled
            || ProcessInfo.processInfo.arguments.contains("--simulate-developer-mode")
            || ProcessInfo.processInfo.arguments.contains("--simulate-files-tab")
#else
        developerModeEnabled
#endif
    }


}

// Custom dashboard presentation. Existing Installed functionality remains available.
private struct RoyalDashboardView: View {
    @State private var localDocuments: [URL] = []
    @State private var showLocalImporter = false
    @State private var pendingLocalImportResult = false
    @State private var catalogRefreshPending = true

    private func refreshLocalDocuments() {
        let fm = FileManager.default
        guard let base = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let folder = base.appendingPathComponent("ImportacoesLocais", isDirectory: true)
        localDocuments = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])) ?? []).filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    @ViewBuilder private var localDocumentsPanel: some View {
        if !localDocuments.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Arquivos importados").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                ForEach(localDocuments, id: \.self) { url in
                    HStack(spacing: 12) {
                        Image(systemName: "doc.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                        Text(url.lastPathComponent)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(white: 0.07))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(white: 0.16), lineWidth: 1))
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    @State private var showLocalImportResult = false
    @State private var localImportResult = ""

    private func saveLocalDocuments(_ result: Result<[URL], Error>) {
        do {
            let urls = try result.get()
            let fm = FileManager.default
            let base = try fm.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let folder = base.appendingPathComponent("ImportacoesLocais", isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: nil)
            var saved = 0
            var failed = 0
            var errors: [String] = []
            for url in urls {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                do {
                    guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                        failed += 1
                        errors.append("\(url.lastPathComponent): não é um arquivo regular.")
                        continue
                    }
                    guard url.pathExtension.lowercased() == "3105" else {
                        throw NSError(domain: "LocalImport", code: 1, userInfo: [NSLocalizedDescriptionKey: "Formato não suportado. Selecione um pacote .3105."])
                    }
                    var target = folder.appendingPathComponent(url.lastPathComponent)
                    if fm.fileExists(atPath: target.path) {
                        let stem = url.deletingPathExtension().lastPathComponent
                        var suffix = 2
                        repeat {
                            target = folder.appendingPathComponent("\(stem) (\(suffix)).3105")
                            suffix += 1
                        } while fm.fileExists(atPath: target.path)
                    }
                    var coordinationError: NSError?
                    var copyError: Error?
                    NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readableURL in
                        do { try fm.copyItem(at: readableURL, to: target) }
                        catch { copyError = error }
                    }
                    if let error = coordinationError { throw error }
                    if let error = copyError { throw error }
                    do {
                        let packageData = try PatchProjectLibrary.readPackage(at: target)
                        _ = try PatchPackageCodec.inspect(packageData)
                    } catch {
                        try? fm.removeItem(at: target)
                        throw NSError(domain: "LocalImport", code: 2, userInfo: [NSLocalizedDescriptionKey: "O arquivo .3105 está inválido ou corrompido: \(error.localizedDescription)"])
                    }
                    saved += 1
                } catch {
                    failed += 1
                    errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            localImportResult = "Arquivos salvos: \(saved). Falhas: \(failed)."
            if !errors.isEmpty { localImportResult += "\n" + errors.joined(separator: "\n") }
        } catch {
            localImportResult = error.localizedDescription
        }
        refreshLocalDocuments()
        pendingLocalImportResult = true
    }

    @Environment(\.licenseExpiry) private var licenseExpiry
    @Environment(\.licenseIsLifetime) private var licenseIsLifetime
    @EnvironmentObject private var patchStore: PatchProjectStore
    @ObservedObject private var recursos = RecursosOnlineSync.shared
    @State private var selectedCategory = "FF NORMAL"

    @State private var listedFiles: [ListedFile] = []
    @State private var listRefreshTask: Task<[ListedFile], Never>?
    @State private var listRefreshID = UUID()
    @State private var listLoading = false
    @AppStorage("license.savedKey") private var onlineKey = ""
    @State private var bundledHSFiles: [URL] = []
    private nonisolated static func cleanPatchName(_ name: String) -> String {
        if name.lowercased() == "pers dimitri" { return "PERS - DIMITRI" }
        if name.lowercased() == "pers alok22" { return "PERS - ALOK 22" }
        if name.lowercased() == "pers alok2" { return "PERS - ALOK 2" }
        if name.lowercased() == "pers santino-2" { return "PERS - SANTINO" }
        let normalized = name
            .replacingOccurrences(of: "├ç", with: "Ç")
            .replacingOccurrences(of: "PESCOC╠ºO", with: "PESCOÇO")
            .replacingOccurrences(of: "PESCOÇO", with: "PESCOÇO")
            .precomposedStringWithCanonicalMapping
        return normalized
            .replacingOccurrences(
                of: #"(?i)(?:\s*[-–—_/]\s*|\s+)(?:FFTH|FFMAX|MAX)\s*[-–—_]*\s*$"#,
                with: "",
                options: .regularExpression
            )
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private struct ListedFile: Identifiable {
        var sourceName: String = ""
        let id: String
        let name: String
    }
    private nonisolated static func buildListedFiles(
        category selectedCategory: String,
        bundledHSFiles: [URL],
        libraryItems: [PatchLibraryItem],
        matchingAssetFiles: [URL]
    ) -> [ListedFile] {
        guard !Task.isCancelled else { return [] }
        let normalAsset = "assetindexer.dpzcmlmuumo4oalw5h6onbhz1ei~3d"
        let maxAsset = "assetindexer.jv5ox4jagwmtes~2bqunuamjqr5s8~3d"

        func gameTargets(_ project: PatchProject) -> Set<String> {
            let paths = project.rules.map(\.relativePath) + project.directories.map(\.relativePath)
            var targets = Set<String>()
            for path in paths {
                for component in path.lowercased().split(separator: "/") {
                    if component == Substring(normalAsset) { targets.insert("FF NORMAL") }
                    if component == Substring(maxAsset) { targets.insert("FF MAX") }
                }
            }
            return targets
        }

        func packageMatches(_ url: URL, project: PatchProject?, category: String) -> Bool {
            if category == "HS" {
                return url.lastPathComponent.uppercased().hasPrefix("HS ")
            }
            guard let project else { return false }
            let paths = project.rules.map(\.relativePath) + project.directories.map(\.relativePath)
            if category == "TEXTURA" { return Self.isTexturePackage(paths) }
            if category == "APOSTADO" {
                return paths.contains { ("/" + $0.lowercased() + "/").contains("/documents/contentcache/compulsory/ios/gameassetbundles/cache_res.gkllyqzsx4attde55sdmrh9sjoi~3d/") }
            }
            if category == "HOLOGRAMA" {
                return paths.contains(where: Self.isHologramPath)
            }
            let targets = gameTargets(project)
            return (category == "FF NORMAL" || category == "FF MAX") && targets.contains(category)
        }

        var categoryPackages: [URL] = []
        var bundledPackageIDs = Set<UUID>()
        var packageIDsByURL: [URL: UUID] = [:]
        for url in bundledHSFiles {
            if Task.isCancelled { return [] }
            guard let data = try? PatchProjectLibrary.readPackage(at: url),
                  let summary = try? PatchPackageCodec.inspect(data) else { continue }
            bundledPackageIDs.insert(summary.packageID)
            packageIDsByURL[url] = summary.packageID
            let project = selectedCategory == "HS" ? nil : (try? PatchPackageCodec.decode(data, password: nil).project)
            if packageMatches(url, project: project, category: selectedCategory) {
                categoryPackages.append(url)
            }
        }
        let installedByID = Dictionary(libraryItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let documents = (categoryPackages + matchingAssetFiles).compactMap { url -> ListedFile? in
            if Task.isCancelled { return nil }
            let name = cleanPatchName(url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: " APOSTADO", with: ""))
            var packageID = packageIDsByURL[url]
            if packageID == nil, let data = try? PatchProjectLibrary.readPackage(at: url),
               let summary = try? PatchPackageCodec.inspect(data) {
                packageID = summary.packageID
            }
            if let packageID, let existing = installedByID[packageID], existing.project != nil {
                return ListedFile(sourceName: url.lastPathComponent, id: "project-\(existing.id)", name: name)
            }
            return ListedFile(sourceName: url.lastPathComponent, id: url.path, name: name)
        }
        let installed = libraryItems.compactMap { item -> ListedFile? in
            guard !Task.isCancelled, let project = item.project, item.canInspectContents,
                  !bundledPackageIDs.contains(item.id),
                  gameTargets(project).contains(selectedCategory) ||
                    (selectedCategory == "HS" && (item.packageURL.lastPathComponent.uppercased().hasPrefix("HS ") || project.name.uppercased().hasPrefix("HS "))) ||
                    (selectedCategory == "TEXTURA" && Self.isTexturePackage(project.rules.map(\.relativePath) + project.directories.map(\.relativePath))) ||
                    (selectedCategory == "APOSTADO" && (project.rules.map(\.relativePath) + project.directories.map(\.relativePath)).contains(where: { ("/" + $0.lowercased() + "/").contains("/documents/contentcache/compulsory/ios/gameassetbundles/cache_res.gkllyqzsx4attde55sdmrh9sjoi~3d/") })) ||
                    (selectedCategory == "HOLOGRAMA" && (project.rules.map(\.relativePath) + project.directories.map(\.relativePath)).contains(where: Self.isHologramPath)) else { return nil }
            return ListedFile(id: "project-\(item.id)", name: cleanPatchName(project.name))
        }
        // De-duplicate by stable project ID, then by normalized visible name.
        // Keep the bundled copy first to preserve its friendly display name.
        var seenIDs = Set<String>()
        var seenNames = Set<String>()
        return (documents + installed).filter { file in
            let nameKey = file.name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
                .replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)
            return seenIDs.insert(file.id).inserted && seenNames.insert(nameKey).inserted
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    // The checked state is derived from a real, restorable transaction,
    // rather than from an in-memory selection that survives failed restores.
    @State private var selectedAssetPath: String? = nil
    @State private var activationBusy = false
    @State private var pendingActivationPackageID: UUID? = nil
    @State private var bundledImportQueue: [URL] = []
    @State private var bundledImportInProgress = false
    @State private var aguardaCatalogo = false
    @State private var bundledImportPrepared = false
    @State private var activationMessage: String? = nil
    @State private var showActivationMessage = false
    @State private var showSupport = false
    private let red = Color(red: 1, green: 0, blue: 0)
    private let outline = Color(red: 0.26, green: 0.035, blue: 0.055)
    private let categories: [(String, String)] = [
        ("FF NORMAL", "crown.fill"), ("FF MAX", "crown.fill"),
        ("HOLOGRAMA", "gamecontroller.fill"),
        ("TEXTURA", "gearshape.fill")
    ]

    var body: some View {
        ZStack {
            Color.clear
            ScrollView {
                VStack(spacing: 22) {
                    ChristmasWordmark()
                        .frame(width: 180, height: 78)
                        .frame(maxWidth: .infinity)
                    statusPanel
                    categoryPanel
                    if !recursos.erro.isEmpty { Text(recursos.erro).font(.caption).foregroundStyle(.red) }

                }
                .padding(.horizontal, 18)
                .padding(.top, 20)
                .padding(.bottom, 112)
            }

        }
        .sheet(isPresented: $showLocalImporter, onDismiss: {
            refreshLocalDocuments()
            if !localDocuments.isEmpty {
                prepareBundledImports()
            }
            if pendingLocalImportResult {
                pendingLocalImportResult = false
                showLocalImportResult = true
            }
        }) {
            LocalDocumentCopyPicker { urls in
                saveLocalDocuments(.success(urls))
                showLocalImporter = false
            } onCancel: {
                showLocalImporter = false
            }
        }
        .alert("Importar arquivos", isPresented: $showLocalImportResult) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(localImportResult)
        }
        .preferredColorScheme(.dark)
        .task {
            prepareBundledImports()
            await sincronizacaoAutomatica()
        }
        .onReceive(NotificationCenter.default.publisher(for: .sync3105CatalogChanged)) { _ in
            catalogRefreshPending = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            catalogRefreshPending = true
        }
        .onAppear { refreshLocalDocuments() }
        .onChange(of: recursos.revisao3105) { _ in prepareBundledImports() }
        .onChange(of: patchStore.isBusy) { busy in
            if !busy && aguardaCatalogo {
                bundledImportInProgress = false
                prepareBundledImports()
                return
            }
            if !busy && bundledImportInProgress {
                bundledImportInProgress = false
                importNextBundledPackage()
                return
            }
            // The store loads asynchronously on launch. Resume the bundled
            // import queue when that initial load (or another task) completes.
            if !busy && !bundledImportQueue.isEmpty {
                importNextBundledPackage()
                return
            }
            guard !busy else { return }
            refreshAssetFiles()
            guard let packageID = pendingActivationPackageID else { return }
            pendingActivationPackageID = nil
            guard let imported = patchStore.items.first(where: { $0.id == packageID && $0.project != nil }) else {
                activationBusy = false
                activationMessage = "Não foi possível importar este arquivo .3105. Confira o erro apresentado pela biblioteca de patches."
                showActivationMessage = true
                return
            }
            activateListedFile(ListedFile(id: "project-\(imported.id)", name: imported.project?.name ?? "Patch"))
        }
        .alert(activationMessage == "HS ATIVADO COM SUCESSO" || activationMessage == "HS DESATIVADO COM SUCESSO" ? "FEITO" : "Ativação do arquivo", isPresented: $showActivationMessage) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(activationMessage ?? "Não foi possível concluir a operação.")
        }
        .alert("Suporte", isPresented: $showSupport) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("As informações de suporte não estão configuradas neste projeto.")
        }

    }


    private var iphoneModelName: String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let machine = systemInfo.machine
        let identifier = withUnsafeBytes(of: machine) { bytes in
            let chars = bytes.bindMemory(to: CChar.self)
            return String(cString: chars.baseAddress!)
        }
        let models: [String: String] = [
            "iPhone10,1": "iPhone 8", "iPhone10,4": "iPhone 8",
            "iPhone10,2": "iPhone 8 Plus", "iPhone10,5": "iPhone 8 Plus",
            "iPhone10,3": "iPhone X", "iPhone10,6": "iPhone X",
            "iPhone11,2": "iPhone XS", "iPhone11,4": "iPhone XS Max", "iPhone11,6": "iPhone XS Max", "iPhone11,8": "iPhone XR",
            "iPhone12,1": "iPhone 11", "iPhone12,3": "iPhone 11 Pro", "iPhone12,5": "iPhone 11 Pro Max", "iPhone12,8": "iPhone SE (2ª geração)",
            "iPhone13,1": "iPhone 12 mini", "iPhone13,2": "iPhone 12", "iPhone13,3": "iPhone 12 Pro", "iPhone13,4": "iPhone 12 Pro Max",
            "iPhone14,2": "iPhone 13 Pro", "iPhone14,3": "iPhone 13 Pro Max", "iPhone14,4": "iPhone 13 mini", "iPhone14,5": "iPhone 13", "iPhone14,6": "iPhone SE (3ª geração)", "iPhone14,7": "iPhone 14", "iPhone14,8": "iPhone 14 Plus",
            "iPhone15,2": "iPhone 14 Pro", "iPhone15,3": "iPhone 14 Pro Max", "iPhone15,4": "iPhone 15", "iPhone15,5": "iPhone 15 Plus",
            "iPhone16,1": "iPhone 15 Pro", "iPhone16,2": "iPhone 15 Pro Max",
            "iPhone17,1": "iPhone 16 Pro", "iPhone17,2": "iPhone 16 Pro Max", "iPhone17,3": "iPhone 16", "iPhone17,4": "iPhone 16 Plus", "iPhone17,5": "iPhone 16e",
            "iPhone18,1": "iPhone 17 Pro", "iPhone18,2": "iPhone 17 Pro Max", "iPhone18,3": "iPhone 17", "iPhone18,4": "iPhone Air",
            "i386": "iPhone (simulador)", "x86_64": "iPhone (simulador)", "arm64": "iPhone (simulador)"
        ]
        return models[identifier] ?? identifier
    }

    private var dispositivoSuportado: Bool {
        let version = AppInfo.versionTuple
        return ExploitSupportPolicy.isSupported(
            major: version.major,
            minor: version.minor,
            patch: version.patch,
            build: AppInfo.osBuild
        )
    }

    private var statusPanel: some View {
        let supportColor: Color = dispositivoSuportado ? .green : red
        return VStack(spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "iphone.gen3")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(red)
                    .accessibilityHidden(true)
                Text("Meu dispositivo")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Spacer(minLength: 4)
                Button { showSupport = true } label: {
                    HStack(spacing: 5) {
                        Image(systemName: dispositivoSuportado ? "checkmark.circle" : "xmark.circle")
                            .font(.system(size: 13, weight: .semibold))
                            .accessibilityHidden(true)
                        Text(dispositivoSuportado ? "Suportado" : "Não suportado")
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(supportColor)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(supportColor.opacity(0.12), in: Capsule())
                    .overlay { Capsule().strokeBorder(supportColor.opacity(0.36), lineWidth: 0.8) }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(dispositivoSuportado ? "Dispositivo suportado" : "Dispositivo não suportado")
            }
            Rectangle()
                .fill(Color.white.opacity(0.13))
                .frame(height: 1)
                .accessibilityHidden(true)

            HStack(alignment: .top, spacing: 8) {
                deviceMetric("Aparelho", iphoneModelName)
                deviceMetricSeparator
                deviceMetric("Versão iOS", UIDevice.current.systemVersion)
                deviceMetricSeparator
                if licenseIsLifetime {
                    deviceMetric("Validade", "Vitalícia", tint: .green)
                } else if let deadline = licenseExpiry {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let seconds = Int(max(0, deadline.timeIntervalSince(context.date)).rounded(.up))
                        let days = seconds / 86400
                        let hours = (seconds % 86400) / 3600
                        let minutes = (seconds % 3600) / 60
                        let remainder = seconds % 60
                        let validityColor: Color = seconds <= 86400 ? red : .green
                        deviceMetric("Validade", String(format: "%dd %02dh\n%02dm %02ds", days, hours, minutes, remainder), tint: validityColor)
                    }
                } else {
                    deviceMetric("Validade", "—")
                }
            }
        }
        .padding(16)
        .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(outline, lineWidth: 1.2))
    }

    private var deviceMetricSeparator: some View {
        Rectangle()
            .fill(Color.white.opacity(0.13))
            .frame(width: 1, height: 43)
            .accessibilityHidden(true)
    }

    private func deviceMetric(_ label: String, _ value: String, tint: Color = .white) -> some View {
        VStack(spacing: 5) {
            Text(label)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(Color(white: 0.72))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.72)
                .frame(minHeight: 33, alignment: .top)
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .accessibilityElement(children: .combine)
    }

    private var categoryPanel: some View {
        VStack(alignment: .leading, spacing: 18) {
            ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(categories, id: \.0) { item in
                    Button {
                        guard selectedCategory != item.0 else { return }
                        selectedCategory = item.0
                        listedFiles = []
                        refreshAssetFiles()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: item.1).font(.system(size: 13, weight: .bold))
                            Text(item.0).font(.system(size: 12, weight: .bold))
                                .lineLimit(1).minimumScaleFactor(0.75)
                        }
                        .foregroundStyle(selectedCategory == item.0 ? Color.white : Color.gray)
                        .padding(.horizontal, 6)
                        .frame(height: 46)
                        .padding(.horizontal, 10)
                        .background(selectedCategory == item.0 ? Color(red: 1, green: 0, blue: 0) : Color(white: 0.06), in: Capsule())
                    }.buttonStyle(.plain)
                }
            }
            }
            if selectedCategory == "FF NORMAL" || selectedCategory == "FF MAX" || selectedCategory == "HOLOGRAMA" || selectedCategory == "TEXTURA" {
                HStack(alignment: .center, spacing: 12) {
                    Capsule()
                        .fill(red)
                        .frame(width: 4, height: 46)
                        .accessibilityHidden(true)
                    Text(selectedCategory == "TEXTURA" ? "Antes de ativar, baixe as skins dos personagens escolhidos." : "Entre no jogo até 40%, volte aqui e ative o patch escolhido. Retorne ao jogo e espere chegar ao lobby; quando chegar, volte aqui, desative o patch e retorne ao jogo.")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color(white: 0.90))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(14)
                .background(Color(white: 0.035), in: RoundedRectangle(cornerRadius: 15))
                .overlay(RoundedRectangle(cornerRadius: 15).stroke(outline, lineWidth: 1))
            }
            if selectedCategory == "FF NORMAL" || selectedCategory == "FF MAX" || selectedCategory == "HOLOGRAMA" || selectedCategory == "TEXTURA" {
                if listedFiles.isEmpty && (listLoading || !bundledImportPrepared || bundledImportInProgress || !bundledImportQueue.isEmpty) {
                    ProgressView("Carregando arquivos…")
                        .tint(.red)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity).padding(.vertical, 36)
                } else if listedFiles.isEmpty {
                    Text("Nenhum arquivo .3105 disponível para \(selectedCategory).")
                        .foregroundStyle(Color(white: 0.72)).font(.system(size: 13))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity).padding(.vertical, 36)
                } else {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(listedFiles) { file in
                            let photo = selectedCategory == "TEXTURA" ? recursos.skin(file.sourceName) : nil
                            let title = photo?.titulo ?? ""
                            Button {
                                activateListedFile(file)
                            } label: {
                                HStack(spacing: 14) {
                                    CatalogSkinIcon(photo: photo, texture: selectedCategory == "TEXTURA")
                                        .padding(2)
                                        .frame(width: selectedCategory == "TEXTURA" ? 64 : 47, height: selectedCategory == "TEXTURA" ? 80 : 47)
                                        .background(Color.clear, in: RoundedRectangle(cornerRadius: 12))
                                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(outline.opacity(selectedCategory == "TEXTURA" ? 0 : 0.8), lineWidth: 1))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(title.isEmpty ? (file.name == "PERS - ALOK 22" ? "PERS - ALOK 2" : file.name) : title)
                                            .font(.system(size: 14, weight: .black, design: .rounded))
                                            .tracking(0.3)
                                            .foregroundStyle(.white)
                                            .lineLimit(2)
                                            .minimumScaleFactor(0.8)
                                            .multilineTextAlignment(.leading)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                        Text(selectedCategory == "TEXTURA" ? "SKIN / TEXTURAS" : selectedCategory)
                                            .font(.system(size: 9, weight: .heavy, design: .rounded))
                                            .tracking(2)
                                            .foregroundStyle(red)
                                    }
                                    Spacer(minLength: 4)
                                    Image(systemName: isListedFileActive(file) ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 27, weight: .medium))
                                        .foregroundStyle(isListedFileActive(file) ? red : Color(white: 0.21))
                                        .fixedSize()
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: selectedCategory == "TEXTURA" ? 100 : 82, alignment: .center)
                                .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 20))
                                .contentShape(RoundedRectangle(cornerRadius: 20))
                                .overlay {
                                    TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
                                        let angle = Angle.degrees(SharedLEDClock.phase(at: timeline.date) * 360)
                                        let led = AngularGradient(
                                            gradient: Gradient(stops: [
                                                .init(color: outline, location: 0),
                                                .init(color: outline, location: 0.79),
                                                .init(color: red.opacity(0.65), location: 0.88),
                                                .init(color: red.opacity(0.85), location: 0.92),
                                                .init(color: outline, location: 1)
                                            ]), center: .center, angle: angle)
                                        RoundedRectangle(cornerRadius: 20)
                                            .strokeBorder(led, lineWidth: 1.2)
                                            .shadow(color: .red.opacity(0.15), radius: 1.5)
                                    }
                                    .allowsHitTesting(false)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(activationBusy)
                        }
                    }
                }
            } else {
                Text("Nenhum patch nesta categoria.")
                    .foregroundStyle(Color(white: 0.72)).font(.system(size: 15))
                    .frame(maxWidth: .infinity).padding(.vertical, 36)
            }
            BotaoAtualizar3105()
                .frame(maxWidth: .infinity, alignment: .center)
            CommunityLinksButton()

        }
        .padding(20)
        .background(Color.clear, in: RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).stroke(outline, lineWidth: 1.2))
        .onAppear { refreshAssetFiles() }
    }

    // Load the HS VIPS files shipped inside the app into the patch library.
    // They are imported only when not already present; activation remains a
    // separate user action and only reports success after a real apply.
    @MainActor
    private func sincronizacaoAutomatica() async {
        // O WebSocket é gerenciado pelo gate de licença.
        // Este loop apenas processa eventos pendentes, sem polling HTTP.
        while !Task.isCancelled {
            let chave = onlineKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if UIApplication.shared.applicationState == .active, !chave.isEmpty,
               let device = UIDevice.current.identifierForVendor?.uuidString,
               catalogRefreshPending, !recursos.carregando,
               !patchStore.isBusy, bundledImportQueue.isEmpty {
                catalogRefreshPending = false
                recursos.deveConferirServidor = true
                let previousRevision = recursos.revisao3105
                let previousPackages = recursos.pacotes3105
                await recursos.atualizar(projeto: "3105", key: chave, device: device, manual: false)
                recursos.deveConferirServidor = false
                // Changed revisions already enter through onChange; avoid a
                // second catalog traversal for the same notification.
                if !Task.isCancelled, recursos.revisao3105 == previousRevision,
                   !bundledImportPrepared || recursos.pacotes3105 != previousPackages {
                    prepareBundledImports()
                }
            }
            do { try await Task.sleep(nanoseconds: 1_000_000_000) }
            catch { return }
        }
    }

    private func prepareBundledImports() {
        aguardaCatalogo = patchStore.isBusy
        if aguardaCatalogo { return }
        let fm = FileManager.default
        let bundled: [URL] = Bundle.main.resourceURL.flatMap {
            try? fm.contentsOfDirectory(at: $0.appendingPathComponent("BundledPatches", isDirectory: true), includingPropertiesForKeys: nil)
        } ?? []
        let importedFolder = (try? fm.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true))?
            .appendingPathComponent("ImportacoesLocais", isDirectory: true)
        let imported: [URL] = importedFolder.flatMap {
            (try? fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]))?
                .filter { $0.pathExtension.lowercased() == "3105" && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        } ?? []
        // Local imports are part of the same validated package queue as bundled
        // and online files, so they become visible in the app's category tabs.
        let local = bundled + imported
        var ids = Set<UUID>()
        var files: [URL] = []
        var queue: [URL] = []
        var onlineIDs = Set<UUID>()
        for url in recursos.pacotes3105 + local {
            guard url.pathExtension.lowercased() == "3105",
                  let data = try? PatchProjectLibrary.readPackage(at: url),
                  let summary = try? PatchPackageCodec.inspect(data),
                  ids.insert(summary.packageID).inserted else { continue }
            if recursos.pacotes3105.contains(url) { onlineIDs.insert(summary.packageID) }
            let existing = patchStore.items.first { $0.id == summary.packageID }
            if let existing, recursos.pacotes3105.contains(url),
               (try? PatchProjectLibrary.readPackage(at: existing.packageURL)) != data {
                guard recursos.gerenciado(existing), DevicePatchService.latestReceipt(projectID: existing.id) == nil else {
                    recursos.pendente()
                    continue
                }
                queue.append(url)
            } else if existing == nil {
                queue.append(url)
            }
            files.append(url)
        }
        if recursos.catalogoCompleto && onlineIDs.count == recursos.pacotes3105.count {
            var mudou = false
            for item in patchStore.items where !ids.contains(item.id) && recursos.gerenciado(item) {
                guard DevicePatchService.latestReceipt(projectID: item.id) == nil else { recursos.pendente(); continue }
                do {
                    try PatchProjectLibrary.delete(item)
                    mudou = true
                } catch { recursos.pendente() }
            }
            if mudou { patchStore.reload() }
        }
        bundledImportPrepared = true
        bundledHSFiles = files.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        bundledImportQueue = queue
        if !queue.isEmpty {
            listRefreshTask?.cancel()
            listRefreshID = UUID()
            listedFiles = []
            listLoading = true
        }
        importNextBundledPackage()
    }

    private func importNextBundledPackage() {
        guard !patchStore.isBusy, !bundledImportInProgress else { return }
        while !bundledImportQueue.isEmpty {
            let url = bundledImportQueue.removeFirst()
            guard let data = try? PatchProjectLibrary.readPackage(at: url),
                  let summary = try? PatchPackageCodec.inspect(data) else { continue }
            let online = recursos.pacotes3105.contains(url)
            if let item = patchStore.items.first(where: { $0.id == summary.packageID }) {
                let previous = try? PatchProjectLibrary.readPackage(at: item.packageURL)
                if previous == data {
                    continue
                }
                guard online, recursos.gerenciado(item),
                      DevicePatchService.latestReceipt(projectID: item.id) == nil else { continue }
            }
            bundledImportInProgress = patchStore.importPackage(
                data: data, origin: online ? recursos.origem(data) : nil
            )
            return
        }
        refreshAssetFiles()
    }

    private func packageID(for file: ListedFile) -> UUID? {
        if file.id.hasPrefix("project-") {
            return UUID(uuidString: String(file.id.dropFirst("project-".count)))
        }
        guard let data = try? PatchProjectLibrary.readPackage(at: URL(fileURLWithPath: file.id)),
              let summary = try? PatchPackageCodec.inspect(data) else { return nil }
        return summary.packageID
    }

    private func isListedFileActive(_ file: ListedFile) -> Bool {
        guard let id = packageID(for: file) else { return false }
        return DevicePatchService.latestReceipt(projectID: id) != nil
    }

    private func deactivateListedFile(_ file: ListedFile, receipt: PatchTransactionReceipt) {
        activationBusy = true
        Task.detached(priority: .userInitiated) {
            do {
                try DevicePatchService.restore(receipt: receipt)
                await MainActor.run {
                    selectedAssetPath = nil
                    activationBusy = false
                    patchStore.reload()
                    refreshAssetFiles()
                    activationMessage = "HS DESATIVADO COM SUCESSO"
                    showActivationMessage = true
                }
            } catch {
                await MainActor.run {
                    activationBusy = false
                    activationMessage = "Não foi possível desativar o arquivo: \(error.localizedDescription). O arquivo permanece marcado como ativo enquanto a restauração não for concluída."
                    showActivationMessage = true
                }
            }
        }
    }

    private func activateListedFile(_ file: ListedFile) {
        guard !activationBusy else { return }
        if let id = packageID(for: file),
           let receipt = DevicePatchService.latestReceipt(projectID: id) {
            deactivateListedFile(file, receipt: receipt)
            return
        }
        // Import bundled and document packages through the same validated library
        // pipeline used by the regular file importer. Never treat an unvalidated
        // resource as an executable patch.
        if !file.id.hasPrefix("project-") {
            let sourceURL = URL(fileURLWithPath: file.id)
            guard sourceURL.pathExtension.lowercased() == "3105",
                  FileManager.default.fileExists(atPath: sourceURL.path) else {
                activationMessage = "Arquivo .3105 não encontrado."
                showActivationMessage = true
                return
            }
            guard !patchStore.isBusy else {
                activationMessage = "Aguarde a conclusão da operação anterior."
                showActivationMessage = true
                return
            }
            do {
                let packageData = try PatchProjectLibrary.readPackage(at: sourceURL)
                let summary = try PatchPackageCodec.inspect(packageData)
                pendingActivationPackageID = summary.packageID
                activationBusy = true
                patchStore.importPackage(at: sourceURL)
            } catch {
                activationMessage = "Arquivo inválido ou não suportado: \(error.localizedDescription)"
                showActivationMessage = true
            }
            return
        }
        guard let item = patchStore.items.first(where: { "project-\($0.id)" == file.id }),
              let baseProject = item.project else {
            activationMessage = "O patch ainda não está disponível na biblioteca."
            showActivationMessage = true
            return
        }
        activationBusy = true
        Task.detached(priority: .userInitiated) {
            do {
                let project = item.summary.schemaVersion >= 2 && item.canInspectContents
                    ? try PatchProjectLibrary.synchronizeWorkspace(item: item)
                    : baseProject
                _ = try DevicePatchService.apply(project: project)
                await MainActor.run {
                    selectedAssetPath = file.id
                    activationBusy = false
                    patchStore.reload()
                    refreshAssetFiles()
                    activationMessage = "HS ATIVADO COM SUCESSO"
                    showActivationMessage = true
                }
            } catch {
                await MainActor.run {
                    activationBusy = false
                    activationMessage = "Não foi possível aplicar o patch: \(error.localizedDescription)"
                    showActivationMessage = true
                }
            }
        }
    }

    // The shader marker takes precedence over the general texture directory.
    private nonisolated static func isHologramPath(_ path: String) -> Bool {
        path.lowercased().contains("optionalavatarres_commonab_shader.huqjngnfgzzlkb4fsl7l9fg0are~3d")
    }

    private nonisolated static func isTextureDirectory(_ path: String) -> Bool {
        let expected = "documents/contentcache/optional/ios/optionalavatarres/gameassetbundles/"
        let normalized = path.replacingOccurrences(of: "\\", with: "/").lowercased()
        return normalized.hasPrefix(expected)
            && normalized.count > expected.count
            && !isHologramPath(normalized)
    }

    // A package containing a hologram target belongs to Holograma, even if
    // another target in the same package is within the texture directory.
    private nonisolated static func isTexturePackage(_ paths: [String]) -> Bool {
        !paths.contains(where: isHologramPath) && paths.contains(where: isTextureDirectory)
    }

    private nonisolated static func localTextureOrHologramCategory(_ url: URL) -> String? {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return nil
        }
        let root = documents.standardizedFileURL.pathComponents
        let file = url.standardizedFileURL.pathComponents
        guard file.count > root.count, file.starts(with: root) else { return nil }
        let relative = "Documents/" + file.dropFirst(root.count).joined(separator: "/")
        if isHologramPath(relative) { return "HOLOGRAMA" }
        guard isTextureDirectory(relative) else { return nil }
        // When a local .3105 file can be decoded, classify its actual
        // destinations as well as its storage directory.
        if let data = try? PatchProjectLibrary.readPackage(at: url),
           let project = try? PatchPackageCodec.decode(data, password: nil).project {
            let paths = project.rules.map(\.relativePath) + project.directories.map(\.relativePath)
            if paths.contains(where: isHologramPath) { return "HOLOGRAMA" }
            return isTexturePackage(paths) ? "TEXTURA" : nil
        }
        return "TEXTURA"
    }

    private func refreshAssetFiles() {
        guard bundledImportPrepared else { return }
        listRefreshTask?.cancel()
        let category = selectedCategory
        let packages = bundledHSFiles
        let items = patchStore.items
        let refreshID = UUID()
        listRefreshID = refreshID
        listLoading = true
        let worker = Task.detached(priority: .utility) {
            let matches = Self.scanAssetFiles(category: category)
            return Self.buildListedFiles(category: category, bundledHSFiles: packages,
                                         libraryItems: items, matchingAssetFiles: matches)
        }
        listRefreshTask = worker
        Task { @MainActor in
            let rows = await worker.value
            guard listRefreshID == refreshID, selectedCategory == category else { return }
            listedFiles = rows
            listLoading = false
        }
    }

    private nonisolated static func scanAssetFiles(category selectedCategory: String) -> [URL] {
        let assetId = selectedCategory == "FF MAX"
            ? "JV5ox4JAgWmTes~2BQunuAmJqR5S8~3D"
            : "dPZCmLmuumo4oaLW5H6oNbHz1EI~3D"
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let enumerator = FileManager.default.enumerator(at: documents,
                  includingPropertiesForKeys: [.isRegularFileKey],
                  options: [.skipsHiddenFiles]) else {
            return []
        }
        var found: [URL] = []
        for case let url as URL in enumerator {
            if Task.isCancelled { return [] }
            guard url.pathExtension.lowercased() == "3105",
                  ((selectedCategory == "TEXTURA" || selectedCategory == "HOLOGRAMA") ? Self.localTextureOrHologramCategory(url) == selectedCategory : selectedCategory == "APOSTADO" ? (url.deletingLastPathComponent().path + "/").contains("/Documents/contentcache/Compulsory/ios/gameassetbundles/cache_res.GkLlYqzsX4AtTdE55sDMRh9sJOI~3D/") : url.deletingLastPathComponent().pathComponents.contains(where: { component in
                      let name = component.lowercased()
                      return name == "assetindexer.\(assetId.lowercased())"
                  })),
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            found.append(url)
            if found.count >= 200 { break }
        }
        return Array(Set(found)).sorted { $0.lastPathComponent < $1.lastPathComponent }
    }


}

private enum SharedLEDClock {
    static func phase(at date: Date) -> Double {
        date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3.0) / 3.0
    }
}


// Chat UI — independent of the app's other tools.
import SwiftUI
import Foundation
import UIKit
import AVFoundation
import PhotosUI
import ImageIO

private struct TCProfile: Decodable { let id: String; let name: String; let avatar: String?; let is_admin: Int? }
private struct TCAdminUser: Decodable, Identifiable { let id: String; let name: String; let banned: Int; let muted_until: Double }
private struct TCAdminUsers: Decodable { let users: [TCAdminUser] }
private struct TCSession: Decodable { let token: String; let expires: Double; let me: TCProfile? }
private struct TCMessage: Decodable, Identifiable {
    let id: Int; let author: String; let name: String; let body: String; let created: Double; let is_admin: Int; let mine: Bool
    let kind: String?; let sticker: String?; let duration: Int?; let audio_available: Int?; let photo_available: Int?
}
private struct TCSnapshot: Decodable { let messages: [TCMessage]; let pin: String; let online: Int; let me: TCProfile?; let avatars: [String:String]? }
private struct TCPhoto: Decodable { let photo: String }
private struct TCPhotoPreview: Identifiable { let id = UUID(); let image: UIImage }
private struct TCAudio: Decodable { let audio: String }
private struct TCProfileSaved: Decodable { let ok: Bool; let me: TCProfile }
private struct TCOk: Decodable { let ok: Bool }
private struct TCSent: Decodable { let ok: Bool; let message: TCMessage? }
private struct TCFailure: Decodable { let error: String }
private struct TCError: LocalizedError { let message: String; var errorDescription: String? { message } }

@MainActor private final class TCModel: ObservableObject {
    // Update this URL if your Cloudflare workers.dev subdomain differs.
    private let base = URL(string: "https://teus7x-chat.teus7x.workers.dev")!
    @Published var messages: [TCMessage] = []
    @Published var pin = ""
    @Published private(set) var chatClosed = false
    private let lockPrefix = "🔒[FECHADO]"
    var readOnly: Bool { chatClosed && !isAdmin }

    private func acceptPin(_ value: String) {
        chatClosed = value.hasPrefix(lockPrefix)
        pin = chatClosed ? String(value.dropFirst(lockPrefix.count)).trimmingCharacters(in:.whitespacesAndNewlines) : value
    }

    @discardableResult
    func updateNotice(_ value: String, closed: Bool) async -> Bool {
        guard isAdmin, !sending else { return false }
        let clean = value.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !clean.hasPrefix(lockPrefix) else {
            error = "Esse início de aviso é reservado para a moderação."
            return false
        }
        let next = (closed ? lockPrefix + " " : "") + clean
        guard await adminAction("pin", ["text":next]) else { return false }
        guard chatClosed == closed, pin == clean else {
            error = "Não foi possível confirmar a alteração. Confira o aviso e o estado do chat."
            return false
        }
        return true
    }
    @Published var online = 0
    @Published var profile: TCProfile?
    @Published var avatars: [String:String] = [:]
    @Published var connected = false
    @Published var busy = false
    @Published var sending = false
    @Published var error = ""
    @Published var ready = false
    private var token = ""
    private var expiry: Double = 0
    private var socket: URLSessionWebSocketTask?
    private var listener: Task<Void, Never>?
    private var refreshOwner: UUID?
    private var refreshPending = false
    private var messageRevision = UUID()
    private var profileRevision = UUID()
    private var profileSaving = false
    private var generation = UUID()
    private var stopped = true
    private var credentials: [String:String] = [:]

    private func request<T: Decodable>(_ path: String, data: [String:String]? = nil, authenticated: Bool = true) async throws -> T {
        var req = URLRequest(url: base.appendingPathComponent(path), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        if authenticated { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let data { req.httpMethod = "POST"; req.setValue("application/json", forHTTPHeaderField: "Content-Type"); req.httpBody = try JSONEncoder().encode(data) }
        let (bytes, res) = try await URLSession.shared.data(for: req)
        guard let http = res as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw TCError(message: (try? JSONDecoder().decode(TCFailure.self, from: bytes).error) ?? "Não foi possível conectar ao chat.")
        }
        return try JSONDecoder().decode(T.self, from: bytes)
    }
    private func checkCurrent(_ id: UUID) throws {
        guard !Task.isCancelled, !stopped, generation == id else { throw CancellationError() }
    }
    private func authenticate() async throws {
        let id = generation
        try checkCurrent(id)
        let revision = profileRevision
        let s: TCSession = try await request("session", data: credentials, authenticated: false)
        try checkCurrent(id)
        token = s.token; expiry = s.expires; if revision == profileRevision && !profileSaving { profile = s.me }; ready = true
    }
    // A foreground session owns its socket and asynchronous updates. A stale
    // task must never close or overwrite a newer connection after resuming.
    func run(key: String, device: String) async {
        stop()
        let id = generation
        stopped = false; credentials = ["key":key,"device":device]; busy = true; error = ""
        defer { if generation == id { stop() } }
        guard !key.isEmpty, !device.isEmpty else { error = "Entre com uma Key válida antes de abrir o chat."; return }
        var nextRefresh = Date.distantPast
        while !Task.isCancelled && !stopped && generation == id {
            do {
                if token.isEmpty || expiry - Date().timeIntervalSince1970 * 1000 < 60000 {
                    disconnect(); try await authenticate()
                    nextRefresh = .distantPast
                }
                try checkCurrent(id)
                busy = false
                if profile != nil {
                    if socket == nil {
                        connect()
                        nextRefresh = .distantPast
                    }
                    if Date() >= nextRefresh {
                        try await refresh()
                        nextRefresh = Date().addingTimeInterval(25)
                    }
                }
                // Check the socket more often, without increasing HTTP polling.
                try await Task.sleep(nanoseconds: 3_000_000_000)
            } catch is CancellationError { return }
            catch {
                guard !Task.isCancelled, generation == id, !stopped else { return }
                self.error = error.localizedDescription; busy = false; disconnect(); token = ""; ready = false
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
            }
        }
    }
    func refresh() async throws {
        let id = generation
        try checkCurrent(id)
        guard !profileSaving else { return }
        if refreshOwner != nil { refreshPending = true; return }
        let owner = UUID(); refreshOwner = owner
        defer { if refreshOwner == owner { refreshOwner = nil } }
        repeat {
            refreshPending = false
            let revision = profileRevision
            let msgRevision = messageRevision
            let s: TCSnapshot = try await request("state")
            try checkCurrent(id)
            guard refreshOwner == owner, revision == profileRevision, !profileSaving else { return }
            if msgRevision == messageRevision {
                messages = s.messages; acceptPin(s.pin); online = s.online; profile = s.me; avatars = s.avatars ?? [:]
            } else { refreshPending = true }
        } while refreshPending
    }
    @discardableResult func saveName(_ name: String, avatar: String? = nil) async -> Bool {
        guard ready, !stopped, !busy, !profileSaving else { error = "Aguarde a conexão do chat."; return false }
        let id = generation
        profileSaving = true; busy = true; profileRevision = UUID()
        defer { if generation == id { profileSaving = false; busy = false } }
        do {
            var payload = ["name":name]
            if let avatar { payload["avatar"] = avatar }
            let result: TCProfileSaved = try await request("profile",data:payload)
            try checkCurrent(id)
            profile = result.me
            avatars[result.me.id] = result.me.avatar
            profileRevision = UUID(); profileSaving = false; refreshOwner = nil
            if socket == nil { connect() }
            try? await refresh()
            return true
        } catch { if generation == id && !stopped { self.error = error.localizedDescription }; return false }
    }
    var isAdmin: Bool { ready && profile?.is_admin == 1 }
    @Published var adminUsers: [TCAdminUser] = []
    func loadAdminUsers() async {
        guard isAdmin else { adminUsers = []; return }
        do { let result: TCAdminUsers = try await request("app-admin/users"); if isAdmin { adminUsers = result.users } }
        catch { self.error = error.localizedDescription }
    }
    @discardableResult func adminAction(_ action: String, _ payload: [String:String]) async -> Bool {
        guard isAdmin, !sending else { return false }
        let id = generation
        sending = true; defer { sending = false }
        do {
            let _: TCOk = try await request("app-admin/" + action, data:payload)
            try checkCurrent(id)
            try? await refresh()
            await loadAdminUsers()
            return true
        } catch { if generation == id { self.error = error.localizedDescription }; return false }
    }
    func send(_ text: String) async -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return await sendPayload(["text":text])
    }
    func sendSticker(_ id: String) async -> Bool {
        await sendPayload(["kind":"sticker", "sticker":id])
    }
    func sendAudio(_ data: Data, duration: Int) async -> Bool {
        guard data.count <= 135000 else { error = "Áudio muito grande. Grave uma mensagem mais curta."; return false }
        return await sendPayload(["kind":"audio", "audio":data.base64EncodedString(), "duration":String(duration)])
    }
    func sendPhoto(_ data: Data) async -> Bool {
        guard data.count <= 240000 else { error = "Foto muito grande."; return false }
        return await sendPayload(["kind":"photo", "photo":data.base64EncodedString()])
    }
    func photo(_ id: Int) async throws -> Data {
        let response: TCPhoto = try await request("photo/\(id)")
        guard let data = Data(base64Encoded:response.photo), data.count <= 240000 else { throw TCError(message:"Foto inválida.") }
        return data
    }
    private func sendPayload(_ payload: [String:String]) async -> Bool {
        guard !readOnly else { error = "Chat fechado pelo administrador."; return false }
        guard !sending else { return false }
        guard ready, !stopped, !token.isEmpty, expiry > Date().timeIntervalSince1970 * 1000 else {
            error = "Reconectando ao chat. Tente enviar novamente em instantes."; return false
        }
        let id = generation
        sending = true; defer { sending = false }
        do {
            let result: TCSent = try await request("send",data:payload)
            guard result.ok else { return false }
            if generation == id && !stopped {
                if let message = result.message {
                    messageRevision = UUID()
                    if !messages.contains(where: { $0.id == message.id }) {
                        messages.append(message)
                        messages.sort { $0.id < $1.id }
                        if messages.count > 80 { messages.removeFirst(messages.count - 80) }
                    }
                }
                error = ""
                // Acknowledge the send now; synchronize separately from the composer.
                Task { [weak self] in
                    guard let self, self.generation == id, !self.stopped else { return }
                    try? await self.refresh()
                }
            }
            return true
        } catch { if generation == id && !stopped { self.error = error.localizedDescription }; return false }
    }
    func audio(_ id: Int) async throws -> Data {
        let clip: TCAudio = try await request("audio/\(id)")
        guard let data = Data(base64Encoded:clip.audio), data.count <= 135000 else { throw TCError(message:"Áudio inválido.") }
        return data
    }
    private func connect() {
        guard !stopped, profile != nil, socket == nil else { return }
        var parts = URLComponents(url: base.appendingPathComponent("ws"), resolvingAgainstBaseURL: false)!
        parts.scheme = "wss"
        guard let url = parts.url else { return }
        var req = URLRequest(url: url); req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let ws = URLSession.shared.webSocketTask(with: req); socket = ws; ws.resume()
        listener = Task { [weak self] in
            while !Task.isCancelled {
                do { _ = try await ws.receive(); guard let self, self.socket === ws, !self.stopped else { return }; self.connected = true; try await self.refresh() }
                catch {
                    guard let self, self.socket === ws else { return }
                    ws.cancel(with: .goingAway, reason: nil)
                    self.socket = nil; self.listener = nil; self.connected = false
                    return
                }
            }
        }
    }
    private func disconnect() { listener?.cancel(); listener = nil; socket?.cancel(with: .goingAway, reason: nil); socket = nil; connected = false }
    func stop() {
        generation = UUID(); stopped = true; disconnect()
        token = ""; expiry = 0; credentials = [:]; ready = false; busy = false; refreshOwner = nil; refreshPending = false; messageRevision = UUID(); profileSaving = false; profileRevision = UUID()
    }
}

private struct TCSticker: Identifiable {
    let id: String; let emoji: String; let title: String; let color: Color
    static let pack: [TCSticker] = [
        .init(id:"fire",emoji:"🔥",title:"BRABO",color:.orange), .init(id:"laugh",emoji:"😂",title:"KKKK",color:.yellow),
        .init(id:"crown",emoji:"👑",title:"REI",color:.orange), .init(id:"heart",emoji:"❤️",title:"TAMO JUNTO",color:.red),
        .init(id:"cool",emoji:"😎",title:"SUAVE",color:.cyan), .init(id:"clap",emoji:"👏",title:"BOA",color:.green),
        .init(id:"skull",emoji:"💀",title:"RIP",color:.purple), .init(id:"wow",emoji:"😮",title:"EITA",color:.pink)
    ]
    var art: some View {
        Text(emoji).font(.system(size:52)).padding(5).accessibilityLabel(title)
    }
}

@MainActor private final class TCVoice: ObservableObject {
    @Published var recording = false
    @Published var permissionPending = false
    @Published var seconds = 0
    @Published var draft: Data?
    @Published var duration = 0
    @Published var playingID: Int?
    @Published var loadingID: Int?
    @Published var error = ""
    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private var file: URL?
    private var started = Date()
    private var timer: Task<Void,Never>?
    private var playTask: Task<Void,Never>?
    private var generation = UUID()
    func begin() async {
        guard !recording, !permissionPending, draft == nil else { return }
        stopPlayback(); error = ""; permissionPending = true
        let request = UUID(); generation = request
        let session = AVAudioSession.sharedInstance()
        let granted = await withCheckedContinuation { (c: CheckedContinuation<Bool,Never>) in session.requestRecordPermission { c.resume(returning:$0) } }
        guard generation == request else { return }
        permissionPending = false
        guard granted else { error = "Permita o microfone nos Ajustes do iPhone."; return }
        do {
            try session.setCategory(.playAndRecord,mode:.default,options:[.defaultToSpeaker,.allowBluetooth])
            try session.setActive(true)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("m4a")
            file = url
            let r = try AVAudioRecorder(url:url,settings:[AVFormatIDKey:kAudioFormatMPEG4AAC,AVSampleRateKey:16000,AVNumberOfChannelsKey:1,AVEncoderBitRateKey:24000,AVEncoderAudioQualityKey:AVAudioQuality.medium.rawValue])
            recorder = r
            guard r.record(forDuration:30) else { throw TCError(message:"Não foi possível gravar.") }
            started = Date(); seconds = 0; recording = true
            timer = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds:200_000_000)
                    guard !Task.isCancelled, let self, self.recording else { return }
                    self.seconds = min(30,Int(Date().timeIntervalSince(self.started)))
                    if self.seconds >= 30 { self.finish(); return }
                }
            }
        } catch { cancel(); self.error = error.localizedDescription }
    }
    func finish() {
        guard recording else { return }
        let elapsed = max(1,min(30,Int(ceil(Date().timeIntervalSince(started)))))
        recorder?.stop(); recorder = nil; recording = false; timer?.cancel(); timer = nil
        if let file { if let bytes = try? Data(contentsOf:file), !bytes.isEmpty, bytes.count <= 135000 { draft = bytes; duration = elapsed } else { error = "Não foi possível salvar o áudio. Grave novamente." }; try? FileManager.default.removeItem(at:file) }
        file = nil; try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
    }
    func cancel() {
        generation = UUID(); permissionPending = false; timer?.cancel(); timer = nil
        recorder?.stop(); recorder = nil; recording = false; draft = nil; duration = 0; seconds = 0
        if let file { try? FileManager.default.removeItem(at:file) }; file = nil
        try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
    }
    func play(_ id: Int, model: TCModel) {
        guard !recording, !permissionPending else { return }
        if playingID == id || loadingID == id { stopPlayback(); return }
        stopPlayback(); loadingID = id; error = ""
        playTask = Task { [weak self] in
            do {
                let data = try await model.audio(id)
                guard !Task.isCancelled, let self, self.loadingID == id else { return }
                let session = AVAudioSession.sharedInstance(); try session.setCategory(.playback,mode:.default); try session.setActive(true)
                let p = try AVAudioPlayer(data:data); self.player = p
                guard p.play() else { throw TCError(message:"Não foi possível reproduzir.") }
                self.loadingID = nil; self.playingID = id
                while p.isPlaying && !Task.isCancelled { try? await Task.sleep(nanoseconds:200_000_000) }
                if !Task.isCancelled, self.playingID == id { self.stopPlayback() }
            } catch { guard !Task.isCancelled, let self else { return }; self.stopPlayback(); self.error = error.localizedDescription }
        }
    }
    func stopPlayback() {
        let hadPlayer = player != nil; playTask?.cancel(); playTask = nil; player?.stop(); player = nil; playingID = nil; loadingID = nil
        if hadPlayer { try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation) }
    }
}

private func tcCompressPhoto(_ bytes: Data, avatar: Bool = false) -> Data? {
    guard let source = CGImageSourceCreateWithData(bytes as CFData, [kCGImageSourceShouldCache:false] as CFDictionary) else { return nil }
    for size in (avatar ? [256, 192, 128, 96] : [1200, 900, 640, 480]) {
        let options: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true, kCGImageSourceCreateThumbnailWithTransform:true, kCGImageSourceThumbnailMaxPixelSize:size, kCGImageSourceShouldCacheImmediately:true]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else { continue }
        let image = UIImage(cgImage:cg)
        for quality: CGFloat in [0.8, 0.6, 0.4] {
            if let data = image.jpegData(compressionQuality:quality), data.count <= (avatar ? 12000 : 240000) { return data }
        }
    }
    return nil
}

private struct TCPhotoRow: View {
    let message: TCMessage
    @ObservedObject var model: TCModel
    let onOpen: (UIImage) -> Void
    @State private var image: UIImage?
    @State private var failed = false
    @State private var loading = false
    var body: some View {
        Group {
            if message.photo_available != 1 { Label("Foto indisponível",systemImage:"photo").font(.caption).foregroundStyle(.gray) }
            else if let image { Button { onOpen(image) } label: { Image(uiImage:image).resizable().scaledToFit().frame(maxWidth:230,maxHeight:250).clipShape(RoundedRectangle(cornerRadius:9)) }.buttonStyle(.plain).accessibilityLabel("Abrir foto") }
            else { Button { Task { await load() } } label: { HStack { if loading { ProgressView() } else { Image(systemName:"photo"); Text(failed ? "Tentar novamente" : "Abrir foto") } }.frame(minHeight:70) }.buttonStyle(.plain).disabled(loading).foregroundStyle(.white) }
        }.task(id:message.photo_available) { if message.photo_available == 1 { await load() } else { image = nil } }
    }
    @MainActor private func load() async {
        guard !loading, image == nil, message.photo_available == 1 else { return }
        loading = true; failed = false; defer { loading = false }
        do { let data = try await model.photo(message.id); guard !Task.isCancelled else { return }; image = UIImage(data:data); failed = image == nil }
        catch { if !Task.isCancelled { failed = true } }
    }
}

struct TeusChatView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("license.savedKey") private var savedKey = ""
    @StateObject private var model = TCModel()
    @StateObject private var voice = TCVoice()
    @Environment(\.scenePhase) private var scenePhase
    @State private var draft = ""
    @State private var name = ""
    @State private var showProfile = false
    @State private var showAdmin = false
    @State private var adminPin = ""
    @State private var adminNotice = ""
    @State private var confirmClear = false
    @State private var avatarSelection: PhotosPickerItem?
    @State private var avatarDraft: String?
    @State private var loadingAvatar = false
    @State private var showEmoji = false
    @State private var showStickers = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var photoDraft: Data?
    @State private var loadingPhoto = false
    @State private var photoPreview: TCPhotoPreview?
    @State private var useLight = false
    @State private var replyTarget: TCMessage?
    @FocusState private var composing: Bool

    private func quotedText(_ message: TCMessage) -> String {
        let content: String
        switch message.kind {
        case "photo": content = "Foto"
        case "audio": content = "Áudio"
        case "sticker": content = "Figurinha"
        default: content = splitReply(message.body).text
        }
        let line = content.split(whereSeparator: { $0.isWhitespace }).joined(separator:" ")
        return String(line.prefix(76)) + (line.count > 76 ? "…" : "")
    }

    private func splitReply(_ body: String) -> (id: Int?, text: String) {
        guard body.hasPrefix("↪ #"), let newline = body.firstIndex(of:"\n"),
              let space = body[..<newline].dropFirst(3).firstIndex(of:" "),
              let id = Int(body[..<space].dropFirst(3)), id > 0,
              body[space...].hasPrefix(" · ") else { return (nil,body) }
        return (id,String(body[body.index(after:newline)...]))
    }

    private func quoteCard(_ original: TCMessage, own: Bool) -> some View {
        let tint = Color.white
        return VStack(alignment:.leading,spacing:3) {
            Label(original.name,systemImage:"arrowshape.turn.up.left.fill")
                .font(.footnote.bold()).lineLimit(1).foregroundStyle(tint)
            Text(quotedText(original)).font(.subheadline).lineLimit(2).foregroundStyle(tint.opacity(0.82))
        }
        .padding(.vertical,5).padding(.horizontal,8)
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(Color(white:0.15),in:RoundedRectangle(cornerRadius:9))
        .overlay(RoundedRectangle(cornerRadius:9).stroke(Color(white:0.24),lineWidth:0.7)).overlay(alignment:.leading) { Capsule().fill(Color.gray).frame(width:3) }
    }

    private func timeLabel(_ m:TCMessage) -> some View {
                HStack(spacing:4) {
                    Text(Date(timeIntervalSince1970:m.created/1000),style:.time)
                    if m.mine { Image(systemName:"checkmark").accessibilityLabel("Enviada") }
                }.font(.caption).monospacedDigit().foregroundStyle(Color.white.opacity(0.82))
                .frame(alignment:.trailing)
    }

    private func messageText(_ item: TCMessage) -> some View {
        let parsed = splitReply(item.body)
        let original = model.messages.first { $0.id == parsed.id && $0.id < item.id }
        let content = original == nil ? item.body : parsed.text
        let label = Text(content).font(.body).foregroundStyle(Color.white).textSelection(.enabled)
        return VStack(alignment:.leading,spacing:3) {
            if let original { quoteCard(original,own:item.mine) }
            ViewThatFits(in:.horizontal) {
                HStack(alignment:.lastTextBaseline,spacing:7) {
                    label
                    timeLabel(item)
                }.fixedSize(horizontal:true,vertical:false)
                VStack(alignment:.trailing,spacing:2) {
                    label.fixedSize(horizontal:false,vertical:true)
                    timeLabel(item)
                }
            }
        }
    }

    private static let emojiList = Array("😂🤣😭😍🥰😘😎🔥❤️💯👏🙏👍🥳😅😁😀😃😄😆🙂🙃😉😊😇🤩😚😋😛😜🤪😝🤑🤗🤭🫢🫣🤫🤔🫡🤐😐😑😶😏😒🙄😬🤥😌😔😪🤤😴😷🤒🤕🤢🤮🤧🥵🥶🥴😵🤯🤠🥸🤓🧐😕😟🙁☹️😮😯😲😳🥺🥹😦😧😨😰😥😢😱😖😣😞😓😩😫🥱😤😡😠🤬😈👿💀☠️🤡👻👽🤖😹😻🙈🙉🙊💋💌💘💝💖💗💓💞💕💟💔❤️‍🔥🧡💛💚💙💜🖤🤍🤎💫💥✨⭐⚡🌈🌙☀️🌹👑🏆🥇🎮🎯🚀🎉🎊🎵👀🧠💪👋🤚✋👌🤌✌️🤞🤟🤘🤙👈👉👆👇👊🤛🤜🙌🫶🤝👎🐶🐱🦊🦁🐼🍕🍔🍟🍿☕⚽🏀🇧🇷").map { String($0) }

    private var emojiPanel: some View {
        ScrollView {
            LazyVGrid(columns:[GridItem(.adaptive(minimum:44),spacing:1)],spacing:3) {
                if replyTarget == nil {
                    Button { showEmoji = false; showStickers = true } label: {
                        Image(systemName:"square.on.square").font(.title3)
                            .foregroundStyle(showStickers ? accent : ink).frame(width:44,height:44)
                    }.accessibilityLabel("Figurinhas")
                }
                ForEach(Self.emojiList,id: \.self) { symbol in
                    Button { draft += symbol } label: {
                        Text(symbol).font(.system(size:28)).frame(width:44,height:44)
                    }.buttonStyle(.plain)
                }
            }.padding(8)
        }.frame(height:190).background(bubble)
    }

    private func sendReply() {
        let text = draft
        let original = replyTarget
        var payload = text
        if let original {
            let author = original.name.split(whereSeparator: { $0.isWhitespace }).joined(separator:" ")
            payload = "↪ #\(original.id) · \(author): \(quotedText(original))\n" + text
        }
        let outgoing = payload
        Task {
            if await model.send(outgoing) {
                if draft == text { draft = "" }
                if replyTarget?.id == original?.id { replyTarget = nil }
            }
        }
    }

    private let accent = Color(red: 0.94, green: 0.12, blue: 0.22)
    private var canvas: Color { useLight ? Color(white:0.955) : Color.black }
    private var bubble: Color { useLight ? .white : Color(red:0.115,green:0.115,blue:0.13) }
    private var ink: Color { useLight ? .black : .white }
    private var ruby: LinearGradient {
        LinearGradient(colors:[Color(red:0.87,green:0.07,blue:0.18),Color(red:0.63,green:0.015,blue:0.105)],startPoint:.topLeading,endPoint:.bottomTrailing)
    }
    private var header: some View {
        HStack(spacing:8) {
            Button { dismiss() } label: {
                Image(systemName:"xmark").font(.system(size:14,weight:.bold)).frame(width:32,height:32).background(ink.opacity(0.11),in:Circle()).frame(width:44,height:44).contentShape(Rectangle())
            }.accessibilityLabel("Fechar chat")
            Image("LoginBrand").resizable().scaledToFill().frame(width:38,height:38)
                .clipShape(Circle()).padding(2).overlay(Circle().stroke(accent,lineWidth:1.5))
            VStack(alignment:.leading,spacing:3) {
                Text("Teus7x Chat").font(.system(.headline,design:.rounded).weight(.bold)).lineLimit(1).minimumScaleFactor(0.75)
                HStack(spacing:5) {
                    Circle().fill(model.connected ? Color.green : Color.orange).frame(width:7,height:7)
                    Text(model.connected ? "\(model.online) online" : "Conectando…")
                        .font(.caption).foregroundStyle(ink.opacity(0.7)).lineLimit(1)
                }
            }
            Spacer(minLength:0)
            Menu {
                Button { useLight.toggle() } label: {
                    Label(useLight ? "Tema escuro":"Tema claro",systemImage:useLight ? "moon.fill":"sun.max.fill")
                }
                if model.isAdmin {
                    Button { adminPin = model.pin; showAdmin = true } label: {
                        Label("Painel ADMIN",systemImage:"checkmark.shield.fill")
                    }
                }
            } label: {
                Image(systemName:"ellipsis").font(.headline).frame(width:38,height:44)
            }.accessibilityLabel("Opções do chat")
            Button { name = model.profile?.name ?? ""; avatarDraft = nil; avatarSelection = nil; showProfile = true } label: {
                avatarView(model.profile?.avatar, name:model.profile?.name ?? "", color:accent, size:34).frame(width:44,height:44)
            }.accessibilityLabel("Meu perfil")
        }
        .foregroundStyle(ink).padding(.horizontal,10).padding(.vertical,8)
        .background(useLight ? Color.white : Color.black)
        .overlay(alignment:.bottom) { Divider() }
    }

    private var conversation: some View {
        let messages = model.messages
        return ScrollView {
            LazyVStack(spacing:7) {
                if model.messages.isEmpty && model.ready {
                    VStack(spacing:10) {
                        Image(systemName:"bubble.left.and.bubble.right.fill").font(.largeTitle).foregroundStyle(ruby)
                        Text("Comece a conversa").font(.headline)
                        Text("Envie uma mensagem para o grupo.").font(.subheadline).foregroundStyle(.secondary)
                    }.padding(.top,64).foregroundStyle(ink)
                }
                ForEach(Array(messages.enumerated()),id: \.element.id) { index,item in
                    let date = Date(timeIntervalSince1970:item.created / 1000)
                    if index == 0 || !Calendar.current.isDate(date,inSameDayAs:Date(timeIntervalSince1970:messages[index-1].created / 1000)) {
                        Text(Calendar.current.isDateInToday(date) ? "Hoje" : Calendar.current.isDateInYesterday(date) ? "Ontem" : date.formatted(date:.abbreviated,time:.omitted))
                            .font(.caption.weight(.semibold)).foregroundStyle(ink.opacity(0.72))
                            .padding(.horizontal,14).padding(.vertical,6).background(bubble,in:Capsule()).padding(.vertical,5)
                    }
                    messageRow(item).id(item.id)
                }
                Color.clear.frame(height:1).id("chat-bottom")
            }.padding(.horizontal,12).padding(.vertical,12)
        }.scrollDismissesKeyboard(.interactively)
        .background { TCConversationWallpaper(light:useLight) }
    }

    var body: some View {
        VStack(spacing:0) {
            header
            if !model.pin.isEmpty {
                HStack(spacing:12) {
                    Image(systemName:"pin.fill").foregroundStyle(accent).frame(width:34,height:34).background(accent.opacity(0.12),in:Circle())
                    VStack(alignment:.leading,spacing:3) {
                        Text("AVISO FIXADO").font(.system(size:10,weight:.bold)).tracking(1.1).foregroundStyle(accent)
                        Text(model.pin).font(.subheadline).foregroundStyle(Color.white).frame(maxWidth:.infinity,alignment:.leading)
                    }
                }.padding(12).background(Color(white:0.205),in:RoundedRectangle(cornerRadius:16)).overlay(RoundedRectangle(cornerRadius:16).stroke(Color(white:0.24),lineWidth:0.8)).padding(.horizontal,12).padding(.top,8)
            }
            if !model.error.isEmpty { Text(model.error).font(.caption).foregroundStyle(accent).padding(8).frame(maxWidth:.infinity) }
            if !voice.error.isEmpty { Text(voice.error).font(.caption).foregroundStyle(accent).padding(8).frame(maxWidth:.infinity) }
            if model.profile == nil {
                Spacer()
                if model.ready { VStack(spacing:14) { Image(systemName:"person.crop.circle.badge.plus").font(.system(size:46)).foregroundStyle(accent); Text("Escolha seu nome").font(.title2.bold()).foregroundStyle(ink); TextField("Seu apelido",text:$name).textFieldStyle(.roundedBorder).autocorrectionDisabled(); Button("Entrar no chat") { Task { await model.saveName(name) } }.buttonStyle(.borderedProminent).tint(accent).disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).count < 2 || model.busy) }.padding(28) }
                else { ProgressView().tint(accent); Text("Conectando ao chat…").foregroundStyle(ink).font(.caption).padding(10) }
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    conversation
                        .onAppear { proxy.scrollTo("chat-bottom",anchor:.bottom) }
                        .onChange(of:model.messages.last?.id) { _ in withAnimation(.easeOut(duration:0.18)) { proxy.scrollTo("chat-bottom",anchor:.bottom) } }
                }
                if model.readOnly {
                    Label("Chat fechado pelo administrador", systemImage:"lock.fill")
                        .font(.subheadline.weight(.medium)).foregroundStyle(ink)
                        .frame(maxWidth:.infinity).padding(.vertical,16).background(bubble)
                        .onAppear {
                            composing = false
                            showEmoji = false
                            showStickers = false
                            if voice.recording { voice.finish() }
                        }
                } else {
                if showEmoji { emojiPanel }
                if showStickers && !showEmoji {
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:4),spacing:8) {
                        ForEach(TCSticker.pack) { sticker in Button { Task { if await model.sendSticker(sticker.id) { showStickers = false } } } label: { sticker.art }.buttonStyle(.plain).disabled(model.sending) }
                    }.padding(8).background(bubble)
                }
                if loadingPhoto {
                    HStack { ProgressView().tint(accent); Text("Preparando foto…").foregroundStyle(ink); Spacer(); Button("Cancelar") { selectedPhoto = nil; loadingPhoto = false } .foregroundStyle(accent) }.padding(12).background(canvas)
                } else if let data = photoDraft, let image = UIImage(data:data) {
                    HStack(spacing:12) {
                        Button { photoDraft = nil } label: { Image(systemName:"trash").font(.title3).foregroundStyle(accent) }.disabled(model.sending).accessibilityLabel("Cancelar foto")
                        Button { photoPreview = TCPhotoPreview(image:image) } label: { Image(uiImage:image).resizable().scaledToFit().frame(width:66,height:66).clipShape(RoundedRectangle(cornerRadius:8)) }.buttonStyle(.plain)
                        Text("Foto pronta").foregroundStyle(ink); Spacer()
                        Button { Task { if await model.sendPhoto(data) { photoDraft = nil } } } label: { Image(systemName:"paperplane.fill").foregroundStyle(.white).frame(width:46,height:46).background(ruby,in:Circle()).shadow(color:accent.opacity(0.22),radius:6,y:3) }.disabled(model.sending).accessibilityLabel("Enviar foto")
                    }.padding(12).background(canvas)
                } else if voice.recording || voice.draft != nil {
                    HStack(spacing:12) {
                        Button { voice.cancel() } label: { Image(systemName:"trash").font(.title3).foregroundStyle(accent) }.disabled(model.sending).accessibilityLabel("Cancelar áudio")
                        Image(systemName:voice.recording ? "mic.fill":"waveform").foregroundStyle(accent)
                        Text(voice.recording ? "Gravando 0:\(String(format:"%02d",voice.seconds))" : "Áudio 0:\(String(format:"%02d",voice.duration))").foregroundStyle(ink).font(.system(.subheadline,design:.monospaced))
                        Spacer()
                        if voice.recording { Button { voice.finish() } label: { Image(systemName:"stop.fill").font(.title2).foregroundStyle(accent) }.accessibilityLabel("Parar gravação") }
                        else { Button { if let data = voice.draft { Task { if await model.sendAudio(data,duration:voice.duration) { voice.cancel() } } } } label: { Image(systemName:"paperplane.fill").foregroundStyle(.white).frame(width:46,height:46).background(ruby,in:Circle()).shadow(color:accent.opacity(0.22),radius:6,y:3) }.disabled(model.sending).accessibilityLabel("Enviar áudio") }
                    }.padding(12).background(canvas)
                } else {
                    if let target = replyTarget {
                        HStack(spacing:6) {
                            quoteCard(target,own:false)
                            Button { replyTarget = nil } label: {
                                Image(systemName:"xmark.circle.fill").font(.title3).foregroundStyle(ink.opacity(0.65)).frame(width:44,height:44)
                            }.accessibilityLabel("Cancelar resposta").disabled(model.sending)
                        }.padding(.leading,12).padding(.top,8)
                    }
                    HStack(alignment:.bottom,spacing:8) {
                        PhotosPicker(selection:$selectedPhoto,matching:.images,photoLibrary:.shared()) {
                            Image(systemName:"photo").font(.system(size:19,weight:.medium)).foregroundStyle(ink).frame(width:44,height:44).background(bubble,in:Circle())
                        }.disabled(loadingPhoto || model.sending || replyTarget != nil).accessibilityLabel("Galeria")
                        HStack(spacing:2) {
                            TextField(replyTarget == nil ? "Mensagem" : "Sua resposta",text:$draft,axis:.vertical).focused($composing).lineLimit(1...4)
                                .font(.body).foregroundStyle(ink).padding(.leading,15).padding(.vertical,10)
                            Button { composing = false; showEmoji.toggle(); showStickers = false } label: {
                                Image(systemName:showEmoji ? "xmark.circle":"face.smiling").font(.system(size:22)).frame(width:44,height:44)
                                    .foregroundStyle(showEmoji ? accent : ink.opacity(0.65))
                            }.accessibilityLabel("Emojis")
                        }.background(bubble,in:RoundedRectangle(cornerRadius:22,style:.continuous))
                         .overlay(RoundedRectangle(cornerRadius:22,style:.continuous).stroke(ink.opacity(0.07)))
                        if replyTarget == nil && draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                            Button { showEmoji = false; showStickers = false; Task { await voice.begin() } } label: { Image(systemName:"mic.fill").font(.system(size:20,weight:.semibold)).foregroundStyle(.white).frame(width:46,height:46).background(ruby,in:Circle()).shadow(color:accent.opacity(0.22),radius:6,y:3) }.disabled(voice.permissionPending || model.sending).accessibilityLabel("Gravar áudio")
                        } else {
                            Button { sendReply() } label: { Image(systemName:"paperplane.fill").font(.system(size:20,weight:.semibold)).foregroundStyle(.white).frame(width:46,height:46).background(ruby,in:Circle()).shadow(color:accent.opacity(0.22),radius:6,y:3) }.disabled(model.sending || draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty).accessibilityLabel("Enviar mensagem")
                        }
                    }.padding(.horizontal,12).padding(.vertical,10).background(canvas).overlay(alignment:.top) { Divider() }
                }
            }
            }
        }.background(canvas.ignoresSafeArea()).preferredColorScheme(useLight ? .light:.dark)
            .onChange(of: composing) { focused in if focused { showEmoji = false; showStickers = false } }
            .task(id: scenePhase == .active) {
                guard scenePhase == .active else { return }
                await model.run(key:savedKey,device:UIDevice.current.identifierForVendor?.uuidString ?? "")
            }
            .task(id:selectedPhoto) {
                guard let item = selectedPhoto else { return }
                loadingPhoto = true; showEmoji = false; showStickers = false
                defer { if selectedPhoto == item { selectedPhoto = nil; loadingPhoto = false } }
                do {
                    guard let raw = try await item.loadTransferable(type:Data.self), raw.count <= 50_000_000 else { throw TCError(message:"Não foi possível abrir esta foto.") }
                    let compressed = await Task.detached(priority:.userInitiated) { tcCompressPhoto(raw) }.value
                    guard !Task.isCancelled, selectedPhoto == item else { return }
                    guard let compressed else { throw TCError(message:"Não foi possível comprimir a foto.") }
                    photoDraft = compressed
                } catch { if !Task.isCancelled, selectedPhoto == item { model.error = error.localizedDescription } }
            }
            .sheet(item:$photoPreview) { preview in
                ZStack(alignment:.topTrailing) { Color.black.ignoresSafeArea(); Image(uiImage:preview.image).resizable().scaledToFit().frame(maxWidth:.infinity,maxHeight:.infinity); Button { photoPreview = nil } label: { Image(systemName:"xmark.circle.fill").font(.largeTitle).foregroundStyle(.white).padding(16) }.accessibilityLabel("Fechar foto") }
            }
            .onDisappear { voice.cancel(); voice.stopPlayback(); model.stop() }
            .onChange(of:scenePhase) { phase in
                if phase != .active { model.stop() }
                if phase == .background {
                    if voice.recording || voice.permissionPending { voice.cancel() }
                    voice.stopPlayback()
                }
            }
            .sheet(isPresented:$showAdmin) {
                TCAdminPanel(model:model, pin:$adminPin, notice:$adminNotice, confirmClear:$confirmClear)
                    .preferredColorScheme(useLight ? .light:.dark)
            }
            .sheet(isPresented:$showProfile) {
                NavigationStack {
                    VStack(spacing:18) {
                        avatarView(avatarDraft ?? model.profile?.avatar, name:name, color:accent, size:100)
                        PhotosPicker(selection:$avatarSelection, matching:.images, photoLibrary:.shared()) {
                            Label("Alterar foto",systemImage:"photo.on.rectangle")
                        }.disabled(loadingAvatar || model.busy)
                        Button("Remover foto",role:.destructive) { avatarSelection = nil; avatarDraft = ""; loadingAvatar = false }.disabled(model.busy)
                        TextField("Nome de usuário",text:$name).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                        if loadingAvatar || model.busy { ProgressView() }
                        if !model.error.isEmpty { Text(model.error).font(.caption).foregroundStyle(accent) }
                        Button("Salvar alterações") { Task { if await model.saveName(name,avatar:avatarDraft) { showProfile = false } } }.buttonStyle(.borderedProminent).tint(accent).disabled(loadingAvatar || model.busy || !model.ready || name.trimmingCharacters(in:.whitespacesAndNewlines).count < 2)
                        Spacer()
                    }.padding(24).navigationTitle("Meu perfil").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Cancelar") { showProfile = false }.disabled(model.busy) } }
                        .task(id:avatarSelection) {
                            guard let item = avatarSelection else { return }
                            loadingAvatar = true
                            defer { if avatarSelection == item { loadingAvatar = false } }
                            do {
                                guard let raw = try await item.loadTransferable(type:Data.self), raw.count <= 50_000_000 else { throw TCError(message:"Não foi possível abrir a foto.") }
                                let data = await Task.detached(priority:.userInitiated) { tcCompressPhoto(raw,avatar:true) }.value
                                guard !Task.isCancelled, avatarSelection == item else { return }
                                guard let data else { throw TCError(message:"Não foi possível comprimir a foto.") }
                                avatarDraft = data.base64EncodedString()
                            } catch { if !Task.isCancelled, avatarSelection == item { model.error = error.localizedDescription } }
                        }
                }.preferredColorScheme(useLight ? .light:.dark)
            }
    }
    private func avatarView(_ encoded: String?, name: String, color: Color, size: CGFloat) -> some View {
        Group {
            if let encoded, let bytes = Data(base64Encoded:encoded), let image = UIImage(data:bytes) {
                Image(uiImage:image).resizable().scaledToFill()
            } else if name.isEmpty {
                Image(systemName:"person.crop.circle").resizable().scaledToFit().foregroundStyle(.white)
            } else {
                Text(String(name.prefix(1)).uppercased()).font(.system(size:size*0.42,weight:.bold)).foregroundStyle(.white)
            }
        }.frame(width:size,height:size).background(color.opacity(0.8),in:Circle()).clipShape(Circle())
    }
    private func messageRow(_ m:TCMessage) -> some View {
        let highlightAdmin = m.is_admin == 1 && !m.mine && !model.isAdmin
        let palette:[Color] = [.cyan,.pink,.purple,.green,.orange,.blue]
        let index = m.author.utf8.reduce(0) { ($0+Int($1)) % 6 }
        let color = m.is_admin == 1 ? accent : palette[index]
        return HStack(alignment:.bottom,spacing:8) {
            if m.mine { Spacer(minLength:42) } else { avatarView(model.avatars[m.author], name:m.name, color:color, size:28) }
            VStack(alignment:m.mine ? .trailing : .leading,spacing:3) {
                if !m.mine || m.is_admin == 1 {
                    HStack(spacing:6) {
                        Text(m.name).font(.subheadline.bold()).foregroundStyle((m.mine || highlightAdmin) ? Color.white : color).lineLimit(1)
                        if m.is_admin == 1 {
                            Label("ADMIN",systemImage:"checkmark.seal.fill")
                                .font(.system(size:10,weight:.bold))
                                .foregroundStyle(Color.white).padding(.horizontal,5).padding(.vertical,2)
                                .background((m.mine || highlightAdmin) ? Color.black.opacity(0.26) : Color(red:0.74,green:0.035,blue:0.13),in:Capsule())
                        }
                    }
                }
                if m.kind == "sticker", let sticker = TCSticker.pack.first(where:{$0.id == m.sticker}) {
                    sticker.art
                } else if m.kind == "photo" {
                    TCPhotoRow(message:m,model:model) { photoPreview = TCPhotoPreview(image:$0) }
                } else if m.kind == "audio" {
                    HStack(spacing:9) {
                        Button { voice.play(m.id,model:model) } label: {
                            if voice.loadingID == m.id { ProgressView().tint(.white).frame(width:36,height:36) }
                            else { Image(systemName:voice.playingID == m.id ? "stop.fill":"play.fill").foregroundStyle(.white).frame(width:36,height:36).background(accent,in:Circle()) }
                        }.disabled(m.audio_available != 1 || voice.recording).accessibilityLabel("Reproduzir áudio")
                        Image(systemName:"waveform").font(.title2).foregroundStyle(Color.white)
                        Text(m.audio_available == 1 ? "0:\(String(format:"%02d",m.duration ?? 0))":"Indisponível").font(.caption).foregroundStyle(Color.white)
                    }
                } else {
                    messageText(m)
                }
                if m.kind == "sticker" || m.kind == "photo" || m.kind == "audio" {
                    timeLabel(m)
                }
            }
            .padding(.horizontal,10).padding(.vertical,6)
            .background {
                let shape = RoundedRectangle(cornerRadius:14,style:.continuous)
                if m.mine {
                    shape.fill(Color(red:0.025,green:0.42,blue:0.265))
                } else if highlightAdmin {
                    shape.fill(ruby)
                } else {
                    shape.fill(Color(white:0.205)).overlay(shape.stroke(Color(white:0.28),lineWidth:0.65))
                }
                
            }
            .shadow(color:Color.black.opacity(0.08),radius:4,y:2)
            .frame(maxWidth:285,alignment:m.mine ? .trailing:.leading)
            .fixedSize(horizontal:false,vertical:true)
            if !m.mine { Spacer(minLength:35) }
        }.contextMenu {
            Button {
                replyTarget = m
                showEmoji = false
                showStickers = false
                composing = true
            } label: { Label("Responder",systemImage:"arrowshape.turn.up.left") }
            .disabled(model.sending || voice.recording || voice.draft != nil || loadingPhoto || photoDraft != nil)
            if model.isAdmin {
                Button(role:.destructive) { Task { await model.adminAction("delete", ["id":String(m.id)]) } } label: { Label("Excluir mensagem",systemImage:"trash") }
            }
        }
    }
}

private struct TCAdminPanel: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: TCModel
    @Binding var pin: String
    @Binding var notice: String
    @Binding var confirmClear: Bool
    var body: some View {
        NavigationStack {
            List {
                if model.isAdmin {
                    Section("Permissões do chat") {
                        Button {
                            Task { await model.updateNotice(model.pin, closed: !model.chatClosed) }
                        } label: {
                            Label(model.chatClosed ? "Reabrir chat" : "Fechar chat para clientes",
                                  systemImage:model.chatClosed ? "lock.open.fill" : "lock.fill")
                        }
                        Text(model.chatClosed ? "Somente administradores podem enviar mensagens." : "Clientes podem enviar mensagens.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section("Aviso fixado") {
                        TextField("Aviso",text:$pin,axis:.vertical)
                        Button("Fixar aviso") { Task { await model.updateNotice(pin, closed:model.chatClosed) } }
                        Button("Remover aviso") { Task { if await model.updateNotice("", closed:model.chatClosed) { pin = "" } } }
                    }
                    Section("Mensagem oficial") {
                        TextField("Mensagem do ADMIN",text:$notice,axis:.vertical)
                        Button("Enviar como ADMIN") { Task { if await model.adminAction("send",["text":notice]) { notice = "" } } }.disabled(notice.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    }
                    Section("Usuários") {
                        Button("Atualizar usuários") { Task { await model.loadAdminUsers() } }
                        ForEach(model.adminUsers) { user in
                            VStack(alignment:.leading,spacing:8) {
                                Text(user.name).font(.headline)
                                Text(user.banned == 1 ? "Banido" : user.muted_until > Date().timeIntervalSince1970*1000 ? "Silenciado" : "Liberado").font(.caption).foregroundStyle(.secondary)
                                HStack {
                                    Button(user.banned == 1 ? "Desbanir":"Banir",role:user.banned == 1 ? nil:.destructive) { Task { await model.adminAction("moderate",["id":user.id,"action":user.banned == 1 ? "unban":"ban"]) } }.buttonStyle(.borderless)
                                    Spacer()
                                    Button(user.muted_until > Date().timeIntervalSince1970*1000 ? "Reativar":"Silenciar 1h") { Task { await model.adminAction("moderate",["id":user.id,"action":user.muted_until > Date().timeIntervalSince1970*1000 ? "unmute":"mute"]) } }.buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                    Section { Button("Limpar chat",role:.destructive) { confirmClear = true } }
                } else { Text("Acesso restrito ao ADMIN.") }
                if !model.error.isEmpty { Text(model.error).foregroundStyle(.red).font(.caption) }
            }.disabled(model.sending).navigationTitle("Painel ADMIN").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Fechar") { dismiss() } } }
                .task { await model.loadAdminUsers() }
                .alert("Limpar todas as mensagens?",isPresented:$confirmClear) {
                    Button("Cancelar",role:.cancel) {}
                    Button("Limpar",role:.destructive) { Task { await model.adminAction("clear",["confirm":"LIMPAR"]) } }
                } message: { Text("Esta ação apaga o histórico e as mídias das mensagens para todos. Os perfis e o aviso fixado são preservados.") }
        }.tint(.red)
    }
}


// MARK: - ChatGPT-style entry screen shown before the license gate
struct ChatGPTHomeView: View {
    let onSubmit: (String) -> Void
    @State private var selectedTab = 0
    @State private var draft = ""
    private struct AIMessage: Codable { let role: String; let content: String }
    private struct AIRequest: Encodable { let messages: [AIMessage] }
    private struct AIResponse: Decodable { let response: String }
    @State private var sentMessages: [AIMessage] = []
    @State private var loading = false
    @State private var chatError = ""
    @State private var generation = UUID()
    @State private var requestTask: Task<Void, Never>?
    private let endpoint = "https://chat-ai.teus7x.workers.dev"
    @State private var showMenu = false
    @State private var showAttachmentOptions = false
    @FocusState private var inputFocused: Bool

    private let background = Color(red: 0.0, green: 0.0, blue: 0.0)
    private let panel = Color(red: 0.105, green: 0.105, blue: 0.105)
    private let suggestions: [(String, String, String)] = [
        ("folder", "Explorar arquivos", "Encontre arquivos e pastas"),
        ("square.grid.2x2", "Organizar projetos", "Acesse seus projetos"),
        ("paintpalette", "Personalizar", "Ajuste a interface"),
        ("questionmark.circle", "Ajuda e suporte", "Veja opções de ajuda")
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            Group {
                if selectedTab == 0 { chatContent }
                else if selectedTab == 1 { exploreContent }
                else { libraryContent }
            }
            bottomBar
        }
        .background(background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .confirmationDialog("Adicionar", isPresented: $showAttachmentOptions, titleVisibility: .visible) {
            Button("Enviar imagem") { draft = "Analise esta imagem: "; inputFocused = true }
            Button("Enviar arquivo") { draft = "Quero analisar um arquivo: "; inputFocused = true }
            Button("Cancelar", role: .cancel) {}
        }
        .confirmationDialog("Menu", isPresented: $showMenu, titleVisibility: .visible) {
            Button("Nova conversa") { newChat() }
            Button("Explorar") { selectedTab = 1 }
            Button("Biblioteca") { selectedTab = 2 }
            Button("Cancelar", role: .cancel) {}
        }
    }

    private var header: some View {
        HStack {
            Button { showMenu = true } label: {
                Image(systemName: "line.3.horizontal").font(.system(size: 21, weight: .medium))
                    .frame(width: 42, height: 42)
            }.accessibilityLabel("Abrir menu")
            Spacer()
            Text(selectedTab == 0 ? "ChatGPT" : selectedTab == 1 ? "Explorar" : "Biblioteca")
                .font(.system(size: 17, weight: .semibold))
            Spacer()
            Button { newChat() } label: {
                Image(systemName: "square.and.pencil").font(.system(size: 20, weight: .medium))
                    .frame(width: 42, height: 42)
            }.accessibilityLabel("Nova conversa")
        }
        .foregroundStyle(.white).padding(.horizontal, 14).padding(.top, 5).padding(.bottom, 8)
    }

    private var chatContent: some View {
        VStack(spacing: 0) {
            if sentMessages.isEmpty {
                Spacer()
                VStack(spacing: 18) {
                    Image(systemName: "sparkle").font(.system(size: 42, weight: .regular)).foregroundStyle(.white)
                    Text("Como posso ajudar?").font(.system(size: 27, weight: .semibold)).foregroundStyle(.white)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .trailing, spacing: 14) {
                        ForEach(Array(sentMessages.enumerated()), id: \.offset) { item in
                            Text(item.element.content).font(.system(size: 16)).foregroundStyle(.white)
                                .padding(.horizontal, 16).padding(.vertical, 11)
                                .background(panel, in: RoundedRectangle(cornerRadius: 20))
                                .frame(maxWidth: .infinity, alignment: item.element.role == "user" ? .trailing : .leading)
                        }
                    }.padding(16)
                }
            }
            if loading { ProgressView("Gerando resposta…").padding(8) }
            if !chatError.isEmpty { Text(chatError).font(.caption).foregroundStyle(.red).padding(8) }
            composer
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
        }
    }

    private var exploreContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Explore suas opções").font(.system(size: 24, weight: .semibold)).foregroundStyle(.white)
                ForEach(suggestions, id: \.0) { item in
                    Button {
                        selectedTab = 0
                        draft = "\(item.1): "
                        inputFocused = true
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: item.0).font(.system(size: 21)).frame(width: 34)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.1).font(.system(size: 16, weight: .semibold))
                                Text(item.2).font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
                        }.foregroundStyle(.white).padding(16).background(panel, in: RoundedRectangle(cornerRadius: 16))
                    }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 18)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private var libraryContent: some View {
        Group {
            if sentMessages.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "books.vertical").font(.system(size: 38)).foregroundStyle(.white.opacity(0.8))
                    Text("Sua biblioteca está vazia").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                    Text("As mensagens enviadas nesta sessão aparecerão aqui.").font(.system(size: 14)).foregroundStyle(.white.opacity(0.55)).multilineTextAlignment(.center)
                    Spacer()
                }.padding(24)
            } else {
                List {
                    ForEach(Array(sentMessages.enumerated()), id: \.offset) { item in
                        Text(item.element.content).foregroundStyle(.white).listRowBackground(background)
                    }
                }.scrollContentBackground(.hidden)
            }
        }
    }

    private var composer: some View {
        HStack(spacing: 7) {
            Button { showAttachmentOptions = true } label: {
                Image(systemName: "plus").font(.system(size: 18, weight: .medium)).foregroundStyle(.white)
                    .frame(width: 30, height: 34)
            }.accessibilityLabel("Adicionar conteúdo")
            TextField("Pergunte alguma coisa", text: $draft, axis: .vertical)
                .font(.system(size: 14)).foregroundStyle(.white).tint(.white)
                .lineLimit(1...3).focused($inputFocused).submitLabel(.send).onSubmit(send)
                .accessibilityIdentifier("homeCommandField")
            Button(action: send) {
                Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold)).foregroundStyle(.black)
                    .frame(width: 32, height: 32).background(.white, in: Circle())
            }.disabled(loading || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
                .accessibilityLabel("Enviar mensagem")
        }
        .padding(.leading, 10).padding(.trailing, 7).padding(.vertical, 5)
        .frame(minHeight: 44)
        .background(Color(red: 0.13, green: 0.13, blue: 0.13), in: RoundedRectangle(cornerRadius: 23, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 23, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1) }
    }

    private var bottomBar: some View {
        HStack(spacing: 0) {
            tabButton("Chat", icon: "bubble.left.and.bubble.right.fill", index: 0)
            tabButton("Explorar", icon: "safari", index: 1)
            tabButton("Biblioteca", icon: "books.vertical", index: 2)
        }
        .padding(.top, 9).padding(.bottom, 5)
        .background(Color.black.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
    }

    private func tabButton(_ title: String, icon: String, index: Int) -> some View {
        Button { withAnimation(.easeInOut(duration: 0.16)) { selectedTab = index }; inputFocused = false } label: {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 19, weight: selectedTab == index ? .semibold : .regular))
                Text(title).font(.system(size: 11, weight: selectedTab == index ? .semibold : .regular))
            }.foregroundStyle(selectedTab == index ? .white : .white.opacity(0.48))
                .frame(maxWidth: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @StateObject private var chatCalls = PhoneCallMonitor()

    private func send() {
        let message = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, !loading else { return }
        if message.caseInsensitiveCompare("external") == .orderedSame {
            chatCalls.refresh()
            guard !chatCalls.blocked else {
                draft = ""
                return
            }
            onSubmit(message)
        }
        else {
            guard let url = URL(string: endpoint), url.scheme == "https", url.host != nil else {
                chatError = "URL da IA inválida."; return
            }
            guard message.count <= 8000 else { chatError = "Mensagem muito longa."; return }
            sentMessages.append(AIMessage(role: "user", content: message))
            chatError = ""; loading = true
            let current = generation
            let history = Array(sentMessages.suffix(20))
            requestTask = Task { @MainActor in
                defer { if generation == current { loading = false } }
                do {
                    var request = URLRequest(url: url)
                    request.httpMethod = "POST"
                    request.timeoutInterval = 90
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.httpBody = try JSONEncoder().encode(AIRequest(messages: history))
                    let (data, response) = try await URLSession.shared.data(for: request)
                    guard generation == current, !Task.isCancelled else { return }
                    if (response as? HTTPURLResponse)?.statusCode == 429 { chatError = "Limite de mensagens atingido. Aguarde um minuto."; return }
                    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                        chatError = "Falha no Worker (HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0))."; return
                    }
                    let answer = try JSONDecoder().decode(AIResponse.self, from: data)
                    sentMessages.append(AIMessage(role: "assistant", content: answer.response))
                } catch {
                    if generation == current && !Task.isCancelled { chatError = "Não foi possível obter resposta. Verifique a conexão." }
                }
            }
        }
        draft = ""; inputFocused = false
    }

    private func newChat() {
        requestTask?.cancel(); generation = UUID(); loading = false; chatError = ""
        sentMessages.removeAll(); draft = ""; selectedTab = 0; inputFocused = false
    }
}


@MainActor
final class RecursosOnlineSync: ObservableObject {
    static let shared = RecursosOnlineSync()
    @Published private(set) var nomes: [String] = []
    @Published private(set) var erro = ""
    @Published private(set) var carregando = false
    private(set) var catalogoCompleto = false
    func origem(_ data: Data) -> PatchPackageOrigin {
        PatchPackageOrigin(repositoryName: "KV 3105",
            repositoryURL: URL(string: "https://arquivos-api.teus7x.workers.dev/3105/catalogo")!,
            packageIdentifier: Data(SHA256.hash(data: data)).base64EncodedString())
    }
    func gerenciado(_ item: PatchLibraryItem) -> Bool {
        guard !item.isAuthorCopy, let fonte = item.origin, fonte.repositoryName == "KV 3105",
              let data = try? PatchProjectLibrary.readPackage(at: item.packageURL) else { return false }
        return fonte == origem(data)
    }
    func pendente() {
        let aviso = "Arquivo ativo ou local preservado. Desative os ativos e toque em Atualizar."
        if erro != aviso { erro = aviso }
    }
    var deveConferirServidor = false
    private(set) var pacotes3105: [URL] = []
    @Published private(set) var revisao3105 = 0
    private struct EstadoVazio: Decodable {
        let app: String
        let vazio: Bool
    }
    private func confirmarVazio(_ app: String, key: String, device: String) async throws -> Bool {
        var req = URLRequest(url: URL(string: "https://teus7x-api.teus7x.workers.dev/validate")!,
                             cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(["key":key, "device":device, "confirmarVazio":app])
        let (data, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return false }
        let state = try JSONDecoder().decode(EstadoVazio.self, from: data)
        return state.app == app && state.vazio
    }
    private struct Item: Decodable {
        let nome: String
        let sha256: String?
    }
    private struct Versao: Decodable {
        let versao: String
        let quantidade: Int?
        enum CodingKeys: String, CodingKey { case versao, quantidade }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            if let v = try? c.decode(String.self, forKey: .versao) { versao = v }
            else { versao = String(try c.decode(Int64.self, forKey: .versao)) }
            quantidade = try c.decodeIfPresent(Int.self, forKey: .quantidade)
        }
    }

    struct SkinPhoto: Codable {
        let nome: String
        let titulo: String
        let jpg: Data
        let rev: String
    }
    private struct SkinDelta: Decodable {
        let rev: String
        let nome: String?
        let titulo: String?
        let jpg: Data?
    }
    private struct PhotoPage: Decodable {
        let fotos: [SkinDelta]
        let cursor: String?
    }
    private struct PhotoQuery: Encodable {
        let key: String
        let device: String
        let fotosApp: String
        let conhecidas: [String: Bool]
        let cursor: String?
    }
    @Published private var photos: [String: SkinPhoto] = [:]
    private var requestedPhotos = false
    private var photoJob: Task<Void, Never>?
    func skin(_ filename: String) -> SkinPhoto? {
        photos[filename.precomposedStringWithCanonicalMapping.lowercased()]
    }
    private func refreshPhotos(app: String, key: String, device: String, manual: Bool) {
        guard manual || !requestedPhotos else { return }
        requestedPhotos = true
        photoJob?.cancel()
        photoJob = Task { [weak self] in
            guard let self else { return }
            let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
                .appendingPathComponent("skin-photos-" + app + ".json")
            if photos.isEmpty, let file, let raw = try? Data(contentsOf: file),
               let saved = try? JSONDecoder().decode([String: SkinPhoto].self, from: raw) {
                photos = saved
            }
            let prior = Dictionary(photos.values.map { ($0.rev, $0) }, uniquingKeysWith: { a, _ in a })
            var updated: [String: SkinPhoto] = [:]
            var cursor: String?
            var seen = Set<String>()
            do {
                repeat {
                    try Task.checkCancellation()
                    var req = URLRequest(url: URL(string: "https://teus7x-api.teus7x.workers.dev/validate")!,
                                         cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
                    req.httpMethod = "POST"
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    req.httpBody = try JSONEncoder().encode(PhotoQuery(key: key, device: device, fotosApp: app,
                        conhecidas: prior.mapValues { _ in true }, cursor: cursor))
                    let (raw, response) = try await URLSession.shared.data(for: req)
                    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                    let page = try JSONDecoder().decode(PhotoPage.self, from: raw)
                    for item in page.fotos {
                        let photo: SkinPhoto
                        if let cached = prior[item.rev] { photo = cached }
                        else if let nome = item.nome, let data = item.jpg, data.count <= 75000,
                                let image = UIImage(data: data), image.size.width == 256, image.size.height == 256 {
                            photo = SkinPhoto(nome: nome, titulo: item.titulo ?? "", jpg: data, rev: item.rev)
                        } else { throw URLError(.cannotDecodeContentData) }
                        updated[photo.nome.precomposedStringWithCanonicalMapping.lowercased()] = photo
                    }
                    cursor = page.cursor
                    if let cursor, !seen.insert(cursor).inserted { throw URLError(.badServerResponse) }
                } while cursor != nil
                try Task.checkCancellation()
                photos = updated
                if let file, let bytes = try? JSONEncoder().encode(updated) {
                    try? bytes.write(to: file, options: .atomic)
                }
            } catch {
                if !Task.isCancelled { requestedPhotos = false }
            }
        }
    }

    func atualizar(projeto: String, key: String, device: String, manual: Bool) async {
        guard !carregando, !key.isEmpty, !device.isEmpty, projeto == "3105" else { return }
        refreshPhotos(app: projeto, key: key, device: device, manual: manual)
        carregando = true
        erro = ""
        defer { carregando = false }
        do {
            let fm = FileManager.default
            let pasta = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("RecursosOnline", isDirectory: true).appendingPathComponent(projeto, isDirectory: true)
            try fm.createDirectory(at: pasta, withIntermediateDirectories: true)
            let indiceLocal = pasta.deletingLastPathComponent().appendingPathComponent(projeto + "-catalogo-v1.json")
            let versaoLocal = pasta.deletingLastPathComponent().appendingPathComponent(projeto + "-versao-v1.txt")
            if !manual, fm.fileExists(atPath: indiceLocal.path),
               !deveConferirServidor {
                let salvos = try JSONDecoder().decode([String].self, from: Data(contentsOf: indiceLocal))
                let disponiveis = salvos.filter { nome in
                    !nome.isEmpty && nome != "." && nome != ".." &&
                    !nome.contains("/") && !nome.contains("\\") && !nome.contains("\0") &&
                    fm.fileExists(atPath: pasta.appendingPathComponent(nome).path)
                }
                nomes = disponiveis
                if projeto == "3105" {
                    catalogoCompleto = disponiveis.count == salvos.count
                    pacotes3105 = disponiveis.map { pasta.appendingPathComponent($0) }
                        .filter { $0.pathExtension.lowercased() == "3105" }
                    revisao3105 += 1
                }
                if disponiveis.count != salvos.count {
                    erro = "Faltam arquivos locais. Toque em Atualizar."
                }
                return
            }
            let base = URL(string: "https://arquivos-api.teus7x.workers.dev")!.appendingPathComponent(projeto)
            let obter: @Sendable (String) async throws -> Data = { nome in
                var request = URLRequest(url: base.appendingPathComponent(nome), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
                request.setValue(Data(key.utf8).base64EncodedString(), forHTTPHeaderField: "x-license-key")
                request.setValue(device, forHTTPHeaderField: "x-device-id")
                let (data, response) = try await URLSession.shared.data(for: request)
                if nome == "catalogo", (response as? HTTPURLResponse)?.statusCode == 409 {
                    return Data("[]".utf8) // A confirmação independente abaixo continua obrigatória.
                }
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw URLError(.badServerResponse) }
                return data
            }
            let remota = try? JSONDecoder().decode(Versao.self, from: try await obter("versao"))
            try Task.checkCancellation()
            if !manual, let remota, !remota.versao.isEmpty,
               (try? String(contentsOf: versaoLocal, encoding: .utf8)) == remota.versao,
               let bytes = try? Data(contentsOf: indiceLocal),
               let salvos = try? JSONDecoder().decode([String].self, from: bytes),
               remota.quantidade == nil || remota.quantidade == salvos.count,
               salvos.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("/") && !$0.contains("\\") && !$0.contains("\0") && fm.fileExists(atPath: pasta.appendingPathComponent($0).path) }) {
                nomes = salvos
                if projeto == "3105" {
                    catalogoCompleto = true
                    pacotes3105 = salvos.map { pasta.appendingPathComponent($0) }.filter { $0.pathExtension.lowercased() == "3105" }
                }
                return
            }
            let items = try JSONDecoder().decode([Item].self, from: try await obter("catalogo"))
            guard Set(items.map { $0.nome.lowercased() }).count == items.count,
                  items.allSatisfy({ !$0.nome.isEmpty && !$0.nome.contains("/") && !$0.nome.contains("\\") && !$0.nome.contains("\0") }) else {
                throw URLError(.cannotParseResponse)
            }
            if items.isEmpty {
                guard try await confirmarVazio(projeto, key: key, device: device) else {
                    erro = "Catálogo vazio ainda não confirmado pelo painel. Tente atualizar novamente."
                    return
                }
            }
            let raiz = pasta.deletingLastPathComponent()
            let temporaria = raiz.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: temporaria, withIntermediateDirectories: false)
            defer { try? fm.removeItem(at: temporaria) }
            var baixados: [String] = []

            var falhas: [String] = []
            var fila: [String] = []
            var destinos = Set<String>()
            for item in items {
                try Task.checkCancellation()
                let nome = item.nome
                guard !nome.isEmpty, nome != ".", nome != "..", !nome.contains("/"),
                      !nome.contains("\\"), !nome.contains("\0"),
                      destinos.insert(nome.lowercased()).inserted else {
                    falhas.append(nome)
                    continue
                }
                fila.append(nome)
            }

            let hashes = Dictionary(uniqueKeysWithValues: items.compactMap { item in item.sha256.map { (item.nome, $0) } })
            let baixar: @Sendable (String) async -> Bool = { nome in
                do {
                    try Task.checkCancellation()
                    let data: Data
                    if let hash = hashes[nome], let local = try? Data(contentsOf: pasta.appendingPathComponent(nome)),
                       SHA256.hash(data: local).map({ String(format: "%02x", $0) }).joined() == hash.lowercased() {
                        data = local
                    } else {
                        data = try await obter(nome)
                    }
                    try Task.checkCancellation()
                    let destino = temporaria.appendingPathComponent(nome)
                    if projeto == "3105" && destino.pathExtension.lowercased() == "3105" {
                        _ = try PatchPackageCodec.inspect(data)
                    }
                    try Task.checkCancellation()
                    try data.write(to: destino, options: .atomic)
                    return true
                } catch {
                    return false
                }
            }
            let pedidos = fila
            let sucessos = await withTaskGroup(of: (Int, Bool).self, returning: Set<Int>.self) { grupo in
                var ok = Set<Int>()
                var proximo = min(4, pedidos.count)
                for indice in 0..<proximo {
                    grupo.addTask { (indice, await baixar(pedidos[indice])) }
                }
                while let (indice, sucesso) = await grupo.next() {
                    if Task.isCancelled {
                        grupo.cancelAll()
                        break
                    }
                    if sucesso { ok.insert(indice) }
                    if proximo < pedidos.count {
                        let seguinte = proximo
                        proximo += 1
                        grupo.addTask { (seguinte, await baixar(pedidos[seguinte])) }
                    }
                }
                return ok
            }
            for (indice, nome) in pedidos.enumerated() {
                guard sucessos.contains(indice) else {
                    falhas.append(nome)
                    continue
                }
                baixados.append(nome)
            }
            try Task.checkCancellation()
            guard falhas.isEmpty else {
                erro = "Catálogo anterior mantido. Falha em " + falhas.joined(separator: ", ")
                return
            }
            let pacotes = baixados.filter { ($0 as NSString).pathExtension.lowercased() == "3105" }
            guard items.isEmpty || !pacotes.isEmpty else {
                erro = "O catálogo não trouxe pacotes .3105 válidos. Os arquivos atuais foram mantidos."
                return
            }
            var ids = Set<UUID>()
            for nome in pacotes {
                let bytes = try PatchProjectLibrary.readPackage(at: temporaria.appendingPathComponent(nome))
                let id = try PatchPackageCodec.inspect(bytes).packageID
                guard ids.insert(id).inserted else {
                    erro = "Há dois pacotes com o mesmo identificador. Catálogo anterior mantido."
                    return
                }
            }
            let anterior = raiz.appendingPathComponent(UUID().uuidString)
            try fm.moveItem(at: pasta, to: anterior)
            do {
                try fm.moveItem(at: temporaria, to: pasta)
                try JSONEncoder().encode(baixados).write(to: indiceLocal, options: .atomic)
            } catch {
                if fm.fileExists(atPath: pasta.path) { try? fm.moveItem(at: pasta, to: temporaria) }
                try? fm.moveItem(at: anterior, to: pasta)
                throw error
            }
            try? fm.removeItem(at: anterior)
            if let remota, !remota.versao.isEmpty {
                try? remota.versao.write(to: versaoLocal, atomically: true, encoding: .utf8)
            } else {
                try? fm.removeItem(at: versaoLocal)
            }
            nomes = baixados.sorted()
            if projeto == "3105" {
                catalogoCompleto = true
                pacotes3105 = pacotes.map { pasta.appendingPathComponent($0) }
                revisao3105 += 1
            }
        } catch { erro = error.localizedDescription }
    }
}

private struct BotaoAtualizar3105: View {
    @AppStorage("license.savedKey") private var key = ""
    @ObservedObject private var sync = RecursosOnlineSync.shared
    @State private var mensagem = ""
    @State private var mostrarAviso = false

    var body: some View {
        Button {
            Task { @MainActor in
                guard !sync.carregando else { return }
                guard !key.isEmpty, let device = UIDevice.current.identifierForVendor?.uuidString else {
                    mensagem = "Valide sua key antes de atualizar."
                    mostrarAviso = true
                    return
                }
                await sync.atualizar(projeto: "3105", key: key, device: device, manual: true)
                mensagem = sync.erro.isEmpty
                    ? "Pacotes válidos encontrados: \(sync.pacotes3105.count)"
                    : sync.erro
                mostrarAviso = true
            }
        } label: {
            HStack(spacing: 8) {
                if sync.carregando {
                    ProgressView().tint(.red)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
                Text(sync.carregando ? "Atualizando…" : "Atualizar")
            }
            .font(.headline)
            .foregroundStyle(.red)
            .padding(.horizontal, 18)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(sync.carregando)
        .alert("Atualização", isPresented: $mostrarAviso) {
            Button("OK", role: .cancel) {}
        } message: { Text(mensagem) }
    }
}

import CallKit

@MainActor
private final class PhoneCallMonitor: NSObject, ObservableObject, CXCallObserverDelegate {
    @Published private(set) var blocked = true
    private let observer = CXCallObserver()

    override init() {
        super.init()
        observer.setDelegate(self, queue: .main)
        refresh()
    }

    func refresh() {
        blocked = observer.calls.contains { !$0.hasEnded }
    }

    nonisolated func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        Task { @MainActor [weak self] in self?.refresh() }
    }
}

@MainActor
private struct CallProtectedDashboard: View {
    @StateObject private var monitor = PhoneCallMonitor()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if monitor.blocked {
                ZStack {
                    Color.black.ignoresSafeArea()
                    VStack(spacing: 16) {
                        Image(systemName: "phone.fill").font(.largeTitle).foregroundColor(.red)
                        Text("Ligação em andamento").font(.title2.bold())
                        Text("O injetor ficará disponível quando a ligação terminar.")
                            .foregroundColor(.secondary)
                    }
                    .multilineTextAlignment(.center)
                    .padding(28)
                }
                .preferredColorScheme(.dark)
            } else {
                RoyalDashboardView()
            }
        }
        .onAppear { monitor.refresh() }
        .onChange(of: phase) { state in
            if state == .active { monitor.refresh() }
        }
    }
}

private struct CommunityLinksButton: View {
    private struct Community: Identifiable {
        let name: String
        let url: URL
        var id: String { url.absoluteString }
        var icon: String {
            let host = url.host?.lowercased() ?? ""
            if host == "t.me" || host == "telegram.me" { return "paperplane.fill" }
            if host.hasSuffix("whatsapp.com") { return "phone.bubble.left.fill" }
            return "person.2.fill"
        }
    }

    private static let invitations: [(String,String)] = [
        ("Grupo de chat", "https://chat.whatsapp.com/GqofVhibOEC5xQOHjH9a17?s=cl&p=i&iam=2"),
        ("Canal de atualizações", "https://whatsapp.com/channel/0029VbDxKHz11ulJbTQFFV0P")
    ]

    private var groups: [Community] {
        Self.invitations.compactMap { name, link in
            guard let url = URL(string:link), url.scheme == "https", url.host != nil else { return nil }
            return Community(name:name,url:url)
        }
    }

    @State private var showing = false
    private let crimson = Color(red:0.87,green:0.035,blue:0.105)

    var body: some View {
        Button { showing = true } label: {
            HStack(spacing:12) {
                Image(systemName:"person.3.fill").font(.title3)
                Text("Meus grupos").font(.system(.headline,design:.rounded))
                Spacer()
                Image(systemName:"chevron.up").font(.footnote.bold())
            }
            .foregroundStyle(.white).padding(.horizontal,18)
            .frame(maxWidth:.infinity,minHeight:54)
            .background(LinearGradient(colors:[crimson,Color(red:0.58,green:0.01,blue:0.06)],startPoint:.leading,endPoint:.trailing),in:RoundedRectangle(cornerRadius:17,style:.continuous))
        }
        .buttonStyle(.plain)
        .sheet(isPresented:$showing) {
            VStack(spacing:18) {
                HStack {
                    Text("Meus grupos").font(.title2.bold())
                    Spacer()
                    Button { showing = false } label: {
                        Image(systemName:"xmark.circle.fill").font(.title2).foregroundStyle(.secondary).frame(width:44,height:44)
                    }.accessibilityLabel("Fechar")
                }
                ScrollView {
                    VStack(spacing:12) {
                        if groups.isEmpty {
                            Text("Os convites estarão disponíveis em breve.").foregroundStyle(.secondary).padding(.top,24)
                        }
                        ForEach(groups) { group in
                            Link(destination:group.url) {
                                HStack(spacing:12) {
                                    Image(systemName:group.icon).foregroundStyle(.white).frame(width:40,height:40).background(crimson,in:Circle())
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(group.name).font(.headline).foregroundStyle(.white)
                                        Text(group.url.host ?? "").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName:"arrow.up.right").foregroundStyle(.white)
                                }.padding(14).background(Color(white:0.11),in:RoundedRectangle(cornerRadius:18))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(20).background(Color(white:0.05).ignoresSafeArea())
            .presentationDetents([.medium,.large]).presentationDragIndicator(.visible)
            .preferredColorScheme(.dark)
        }
    }
}

private struct TCConversationWallpaper: View {
    let light: Bool
    private static let icons = [
        "gamecontroller", "star", "paperplane", "bubble.left", "crown",
        "bolt", "message", "sparkles", "headphones", "heart",
        "music.note", "moon.stars", "target", "bubble.left.and.bubble.right", "die.face.5"
    ]

    var body: some View {
        Canvas { context, size in
            let area = CGRect(origin: .zero, size: size)
            context.fill(Path(area), with: .color(light ? Color(white: 0.96) : Color.black))
            let tint: Color = light ? Color(white: 0.81) : Color(white: 0.16)
            let symbols = Self.icons.map { name -> GraphicsContext.ResolvedImage in
                var image = context.resolve(Image(systemName: name))
                image.shading = .color(tint)
                return image
            }
            let rows = Int(size.height / 45) + 2
            let columns = Int(size.width / 53) + 2
            for row in 0..<rows {
                for column in 0..<columns {
                    let seed = row * 37 + column * 17 + row * column * 3
                    let symbol = symbols[(row * 7 + column * 4 + row / 3) % symbols.count]
                    let x = CGFloat(column * 53 + (row % 2) * 26 + seed % 9 - 4)
                    let y = CGFloat(row * 45 + 18 + (seed * 5) % 11 - 5)
                    let side = CGFloat(17 + (seed * 7) % 10)
                    let scale = side / max(1, max(symbol.size.width, symbol.size.height))
                    let w = symbol.size.width * scale
                    let h = symbol.size.height * scale
                    var tile = context
                    tile.translateBy(x: x, y: y)
                    tile.rotate(by: .degrees(Double((seed * 13) % 55 - 27)))
                    tile.opacity = 0.72 + Double(seed % 5) * 0.07
                    tile.draw(symbol, in: CGRect(x: -w/2, y: -h/2, width: w, height: h))
                }
            }
        }
        .clipped().allowsHitTesting(false).accessibilityHidden(true)
    }
}


private struct CatalogSkinIcon: View {
    let photo: RecursosOnlineSync.SkinPhoto?
    let texture: Bool
    var body: some View {
        Group {
            if let photo, let image = UIImage(data: photo.jpg) {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: 60, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else if texture {
                Image("ChristmasFileIcon").resizable().interpolation(.high).scaledToFit()
                    .frame(width: 60, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                Image("ChristmasFileIcon").resizable().interpolation(.high).scaledToFit()
            }
        }.accessibilityHidden(true)
    }
}


// Native document picker returns temporary copies owned by this app.
private struct LocalDocumentCopyPicker: UIViewControllerRepresentable {
    let onPick: ([URL]) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data, .item], asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        var parent: LocalDocumentCopyPicker
        init(_ parent: LocalDocumentCopyPicker) { self.parent = parent }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            parent.onPick(urls)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}
