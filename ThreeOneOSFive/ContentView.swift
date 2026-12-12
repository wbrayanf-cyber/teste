import SwiftUI
import UIKit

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
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                Image(systemName: "person.2.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.red)
                    .accessibilityHidden(true)
                Text("USUÁRIOS ATIVOS")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.78))
                Text(licenseActiveUsers)
                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.red)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background(Color.black)
            .accessibilityIdentifier("topActiveUsersCounter")
        }
        .overlay(alignment: .bottomTrailing) {
            Button { showChat = true } label: {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 35, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 72, height: 72)
                    .background {
                        Circle().fill(LinearGradient(
                            colors: [Color(red: 1, green: 0.28, blue: 0.30), Color(red: 0.85, green: 0.12, blue: 0.16)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ))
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
        RoyalDashboardView()
    }

    private var regularLayout: some View {
        RoyalDashboardView()
    }

    @ViewBuilder
    private func sectionContent(_ section: AppSection) -> some View {
        switch section {
        case .home:
            RepositoryHomeView(
                onOpenSettings: openSettings,
                onOpenLogs: openLogs
            )
        case .new:
            RepositoryNewView(
                onOpenSettings: openSettings,
                onOpenLogs: openLogs
            )
        case .sources:
            RepositorySourcesView(
                onOpenSettings: openSettings,
                onOpenLogs: openLogs
            )
        case .installed:
            PatchProjectsView(
                onOpenSettings: openSettings,
                onOpenLogs: openLogs
            )
        case .files:
            AppDataBrowserView(
                tabSession: filesTabSession,
                onOpenSettings: openSettings,
                onOpenLogs: openLogs
            )
        case .search:
            RepositorySearchView(
                onOpenSettings: openSettings,
                onOpenLogs: openLogs
            )
        }
    }

    private var tabSelection: Binding<Int> {
        Binding(
            get: { tabNavigation.selectedTab },
            set: { tabNavigation.select($0) }
        )
    }

    private var filesTabSession: Binding<FilesTabSession> {
        Binding(
            get: { tabNavigation.filesTabs },
            set: { tabNavigation.setFilesTabs($0) }
        )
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

    private var selectedVisibleSection: AppSection {
        let selected = AppSection(rawValue: tabNavigation.selectedTab)
        return selected.flatMap {
            featureVisibility.isVisible($0) ? $0 : nil
        } ?? .installed
    }

    private func openSettings() {
        showSettings = true
    }

    private func openLogs() {
        showLogs = true
    }
}

private struct CompactTabLabel: View {
    let title: String
    let systemImage: String

    @ViewBuilder
    var body: some View {
        if let image = UIImage(
            systemName: systemImage,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        )?.withRenderingMode(.alwaysTemplate) {
            Image(uiImage: image)
        } else {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
        }
        Text(title)
    }
}

private extension AppSection {
    var titleKey: String {
        switch self {
        case .home: return "tab.home"
        case .new: return "tab.new"
        case .sources: return "tab.sources"
        case .installed: return "tab.installed"
        case .files: return "tab.files"
        case .search: return "tab.search"
        }
    }

    var systemImage: String {
        switch self {
        case .home: return "house.fill"
        case .new: return "clock.fill"
        case .sources: return "shippingbox.fill"
        case .installed: return "tray.full.fill"
        case .files: return "folder.fill"
        case .search: return "magnifyingglass"
        }
    }
}


// Custom dashboard presentation. Existing Installed functionality remains available.
private struct RoyalDashboardView: View {
    @Environment(\.licenseExpiry) private var licenseExpiry
    @EnvironmentObject private var patchStore: PatchProjectStore
    @State private var selectedCategory = "FF NORMAL"

    @State private var matchingAssetFiles: [URL] = []
    @State private var bundledHSFiles: [URL] = []
    private func cleanPatchName(_ name: String) -> String {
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
        let id: String
        let name: String
    }
    private var listedFiles: [ListedFile] {
        guard bundledImportPrepared else { return [] }
        let assetId = selectedCategory == "FF MAX"
            ? "YJ~2FW7EkU5pRkVg51NrKyx4LXid8~3D"
            : "U6Zffc4YIR3DslNj3cXvYGAqz58~3D"
        // Show .3105 packages, not arbitrary asset files. Classify installed
        // projects by their declared target directory rather than package name.
        // Bundled .3105 files live at the root of BundledPatches, not in
        // Documents/assetindexer.*. Display them immediately in both game tabs.
        // Packages explicitly named FFMAX belong to FF MAX; the others to FF NORMAL.
        let categoryPackages = bundledHSFiles.filter { url in
            let stem = url.deletingPathExtension().lastPathComponent.lowercased()
            if stem == "pers dimitri" || stem == "pers alok22" || stem == "pers alok2" || stem == "pers santino-2" || stem.hasPrefix("optionalab_avatar") { return selectedCategory == "TEXTURA" }
            let isApostado = url.deletingPathExtension().lastPathComponent.hasSuffix(" APOSTADO")
            if isApostado { return selectedCategory == "APOSTADO" }
            let isMax = url.deletingPathExtension().lastPathComponent
                .localizedCaseInsensitiveContains("MAX")
            switch selectedCategory {
            case "FF MAX": return isMax
            case "FF NORMAL": return !isMax
            case "HS VIPS": return false
            default: return false
            }
        }
        // The bundled file is the canonical row. A previously imported copy
        // must not create a second row with a different display name.
        let bundledPackageIDs = Set(bundledHSFiles.compactMap { url -> UUID? in
            guard let data = try? PatchProjectLibrary.readPackage(at: url),
                  let summary = try? PatchPackageCodec.inspect(data) else { return nil }
            return summary.packageID
        })
        let documents = (categoryPackages + matchingAssetFiles).map { url -> ListedFile in
            if let data = try? PatchProjectLibrary.readPackage(at: url),
               let summary = try? PatchPackageCodec.inspect(data),
               let existing = patchStore.items.first(where: { $0.id == summary.packageID && $0.project != nil }) {
                return ListedFile(id: "project-\(existing.id)", name: cleanPatchName(url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: " APOSTADO", with: "")))
            }
            return ListedFile(id: url.path, name: cleanPatchName(url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: " APOSTADO", with: "")))
        }
        let installed = patchStore.items.compactMap { item -> ListedFile? in
            guard let project = item.project, item.canInspectContents,
                  !bundledPackageIDs.contains(item.id) else { return nil }
            let paths = project.rules.map(\.relativePath) + project.directories.map(\.relativePath)
            guard paths.contains(where: { path in
                if selectedCategory == "TEXTURA" { return path.split(separator: "/").contains { $0.lowercased().hasPrefix("optionalab_avatar") } }
                if selectedCategory == "APOSTADO" { return ("/" + path.lowercased() + "/").contains("/documents/contentcache/compulsory/ios/gameassetbundles/cache_res.gkllyqzsx4attde55sdmrh9sjoi~3d/") }
                return path.split(separator: "/").contains(where: { component in
                    String(component).lowercased() == "assetindexer.\(assetId.lowercased())"
                })
            }) else { return nil }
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
    @State private var bundledImportPrepared = false
    @State private var activationMessage: String? = nil
    @State private var showActivationMessage = false
    @State private var showSupport = false
    private let red = Color(red: 1, green: 0, blue: 0)
    private let panel = Color.clear
    private let outline = Color(red: 0.26, green: 0.035, blue: 0.055)
    private let categories: [(String, String)] = [
        ("FF NORMAL", "crown.fill"), ("FF MAX", "crown.fill"),
        // ("APOSTADO", "bolt.fill"), // Temporariamente ocultada
        ("TEXTURA", "gearshape.fill")
    ]

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 22) {
                    statusPanel
                    categoryPanel

                }
                .padding(.horizontal, 18)
                .padding(.top, 20)
                .padding(.bottom, 112)
            }

        }
        .preferredColorScheme(.dark)
        .onAppear { prepareBundledImports() }
        .onChange(of: patchStore.isBusy) { busy in
            if !busy && bundledImportInProgress {
                bundledImportInProgress = false
                patchStore.reload()
                importNextBundledPackage()
                return
            }
            // The store loads asynchronously on launch. Resume the bundled
            // import queue when that initial load (or another task) completes.
            if !busy && !bundledImportQueue.isEmpty {
                importNextBundledPackage()
                return
            }
            guard !busy, let packageID = pendingActivationPackageID else { return }
            pendingActivationPackageID = nil
            patchStore.reload()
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
        VStack(spacing: 18) {
            HStack {
                Text("STATUS DO DISPOSITIVO").font(.system(size: 17, weight: .bold, design: .rounded)).tracking(2)
                    .foregroundStyle(.white)
                Spacer()
                Circle().fill(red).frame(width: 9, height: 9)
            }
            statusRow("iphone.gen3", "Device", iphoneModelName, red)
            Button { showSupport = true } label: {
                statusRow("checkmark.seal.fill", "Suporte", dispositivoSuportado ? "SUPORTADO" : "NÃO SUPORTADO", dispositivoSuportado ? .green : .red)
            }.buttonStyle(.plain)
            statusRow("lock.shield.fill", "Version", "iOS \(UIDevice.current.systemVersion)", .green)
            if let deadline = licenseExpiry {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let seconds = Int(max(0, deadline.timeIntervalSince(context.date)).rounded(.up))
                    let days = seconds / 86400
                    let hours = (seconds % 86400) / 3600
                    let minutes = (seconds % 3600) / 60
                    let remainder = seconds % 60
                    statusRow("clock.fill", "Validade", String(format: "%dd %02dh %02dm %02ds", days, hours, minutes, remainder), red)
                }
            }


        }
        .padding(20)
        .background(panel, in: RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).stroke(outline, lineWidth: 1.2))
    }

    private func statusRow(_ symbol: String, _ label: String, _ value: String, _ tint: Color) -> some View {
        HStack(spacing: 15) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 53, height: 53)
                .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 15))
                .overlay(RoundedRectangle(cornerRadius: 15).stroke(outline))
            Text(label).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(Color(white: 0.72))
            Spacer(minLength: 4)
            Text(value).font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(label == "Suporte" ? tint : .white).lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private var categoryPanel: some View {
        VStack(alignment: .leading, spacing: 18) {
            ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(categories, id: \.0) { item in
                    Button { selectedCategory = item.0; if item.0 == "FF NORMAL" || item.0 == "FF MAX" || item.0 == "APOSTADO" || item.0 == "TEXTURA" { refreshAssetFiles() } } label: {
                        HStack(spacing: 8) {
                            Image(systemName: item.1).font(.system(size: 13, weight: .bold))
                            Text(item.0).font(.system(size: 12, weight: .bold))
                                .lineLimit(1).minimumScaleFactor(0.75)
                        }
                        .foregroundStyle(selectedCategory == item.0 ? Color.white : Color.gray)
                        .padding(.horizontal, 6)
                        .frame(height: 46)
                        .padding(.horizontal, item.0 == "APOSTADO" ? 8 : 10)
                        .background(selectedCategory == item.0 ? Color(red: 1, green: 0, blue: 0) : Color(white: 0.06), in: Capsule())
                    }.buttonStyle(.plain)
                }
            }
            }
            if selectedCategory == "FF NORMAL" || selectedCategory == "FF MAX" {
                HStack(alignment: .center, spacing: 12) {
                    Capsule()
                        .fill(red)
                        .frame(width: 4, height: 46)
                        .accessibilityHidden(true)
                    Text("Entre no jogo até 40%, volte aqui e ative o patch escolhido. Retorne ao jogo e espere chegar ao lobby; quando chegar, volte aqui, desative o patch e retorne ao jogo.")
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
            if selectedCategory == "FF NORMAL" || selectedCategory == "FF MAX" || selectedCategory == "APOSTADO" || selectedCategory == "TEXTURA" {
                if listedFiles.isEmpty {
                    Text("Nenhum arquivo .3105 disponível para \(selectedCategory).")
                        .foregroundStyle(Color(white: 0.72)).font(.system(size: 13))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity).padding(.vertical, 36)
                } else {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(listedFiles) { file in
                            Button {
                                activateListedFile(file)
                            } label: {
                                HStack(spacing: 14) {
                                    Image(selectedCategory == "TEXTURA" ? (["PERS - DIMITRI": "DimitriSkin", "PERS - ALOK 22": "Alok22Skin", "PERS - ALOK 2": "AlokSkin", "PERS - SANTINO": "SantinoSkin"][file.name] ?? "HSCardIcon") : "HSCardIcon")
                                        .resizable()
                                        .scaledToFit()
                                        .padding(2)
                                        .frame(width: selectedCategory == "TEXTURA" ? 64 : 47, height: selectedCategory == "TEXTURA" ? 80 : 47)
                                        .background(Color.black, in: RoundedRectangle(cornerRadius: 12))
                                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(outline.opacity(selectedCategory == "TEXTURA" ? 0 : 0.8), lineWidth: 1))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(file.name == "PERS - ALOK 22" ? "PERS - ALOK 2" : file.name)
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
                                .background(Color.black, in: RoundedRectangle(cornerRadius: 20))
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

        }
        .padding(20)
        .background(panel, in: RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).stroke(outline, lineWidth: 1.2))
        .onAppear { refreshAssetFiles() }
    }

    // Load the HS VIPS files shipped inside the app into the patch library.
    // They are imported only when not already present; activation remains a
    // separate user action and only reports success after a real apply.
    private func prepareBundledImports() {
        guard !bundledImportPrepared else { return }
        guard let root = Bundle.main.resourceURL?.appendingPathComponent("BundledPatches", isDirectory: true),
              let urls = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        bundledImportPrepared = true
        // Display bundled files immediately, even if their import or validation fails.
        bundledHSFiles = urls.filter { $0.pathExtension.lowercased() == "3105" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        bundledImportQueue = urls.filter { url in
            guard url.pathExtension.lowercased() == "3105",
                  let data = try? PatchProjectLibrary.readPackage(at: url),
                  let summary = try? PatchPackageCodec.inspect(data) else { return false }
            return !patchStore.items.contains(where: { $0.id == summary.packageID })
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        importNextBundledPackage()
    }

    private func importNextBundledPackage() {
        guard !patchStore.isBusy, !bundledImportInProgress else { return }
        while !bundledImportQueue.isEmpty {
            let url = bundledImportQueue.removeFirst()
            guard let data = try? PatchProjectLibrary.readPackage(at: url),
                  let summary = try? PatchPackageCodec.inspect(data),
                  !patchStore.items.contains(where: { $0.id == summary.packageID }) else { continue }
            bundledImportInProgress = true
            patchStore.importPackage(at: url)
            return
        }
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

    // Match parent directory components, never the filename. Limited to app-accessible Documents.
    private func refreshAssetFiles() {
        let assetId = selectedCategory == "FF MAX"
            ? "YJ~2FW7EkU5pRkVg51NrKyx4LXid8~3D"
            : "U6Zffc4YIR3DslNj3cXvYGAqz58~3D"
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let enumerator = FileManager.default.enumerator(at: documents,
                  includingPropertiesForKeys: [.isRegularFileKey],
                  options: [.skipsHiddenFiles]) else {
            matchingAssetFiles = []
            return
        }
        var found: [URL] = []
        for case let url as URL in enumerator {
            guard url.pathExtension.lowercased() == "3105",
                  (selectedCategory == "TEXTURA" ? url.lastPathComponent.lowercased().hasPrefix("optionalab_avatar") : selectedCategory == "APOSTADO" ? (url.deletingLastPathComponent().path.lowercased() + "/").contains("/documents/contentcache/compulsory/ios/gameassetbundles/cache_res.gkllyqzsx4attde55sdmrh9sjoi~3d/") : url.deletingLastPathComponent().pathComponents.contains(where: { component in
                      let name = component.lowercased()
                      return name == "assetindexer.\(assetId.lowercased())"
                  })),
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            found.append(url)
            if found.count >= 200 { break }
        }
        matchingAssetFiles = Array(Set(found)).sorted { $0.lastPathComponent < $1.lastPathComponent }

    }

    private func heading(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 17, weight: .bold))
                .foregroundStyle(red).frame(width: 55, height: 55)
                .background(red.opacity(0.12), in: RoundedRectangle(cornerRadius: 17))
                .overlay(RoundedRectangle(cornerRadius: 17).stroke(outline))
            Text(title).font(.custom("Montserrat-Bold", size: 18))
                .tracking(2).foregroundStyle(.white).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            Circle().fill(red).frame(width: 8, height: 8)
        }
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
private struct TCFailure: Decodable { let error: String }
private struct TCError: LocalizedError { let message: String; var errorDescription: String? { message } }

@MainActor private final class TCModel: ObservableObject {
    // Update this URL if your Cloudflare workers.dev subdomain differs.
    private let base = URL(string: "https://teus7x-chat.teus7x.workers.dev")!
    @Published var messages: [TCMessage] = []
    @Published var pin = ""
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
        guard refreshOwner == nil, !profileSaving else { return }
        let revision = profileRevision
        let owner = UUID(); refreshOwner = owner
        defer { if refreshOwner == owner { refreshOwner = nil } }
        let s: TCSnapshot = try await request("state")
        try checkCurrent(id)
        guard revision == profileRevision, !profileSaving else { return }
        messages = s.messages; pin = s.pin; online = s.online; profile = s.me; avatars = s.avatars ?? [:]; error = ""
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
        guard !sending else { return false }
        guard ready, !stopped, !token.isEmpty, expiry > Date().timeIntervalSince1970 * 1000 else {
            error = "Reconectando ao chat. Tente enviar novamente em instantes."; return false
        }
        let id = generation
        sending = true; defer { sending = false }
        do { let _: TCOk = try await request("send",data:payload); if generation == id { try? await refresh() }; return true }
        catch { if generation == id && !stopped { self.error = error.localizedDescription }; return false }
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
        token = ""; expiry = 0; credentials = [:]; ready = false; busy = false; refreshOwner = nil; profileSaving = false; profileRevision = UUID()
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
        VStack(spacing:0) {
            Text(emoji).font(.system(size:52)).shadow(color:color.opacity(0.5),radius:5)
            Text(title).font(.system(size:12,weight:.black,design:.rounded)).foregroundStyle(.white)
                .padding(.horizontal,7).padding(.vertical,4).background(color.opacity(0.75),in:Capsule())
        }.padding(5).accessibilityLabel(title)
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
    private let accent = Color(red: 0.95, green: 0.08, blue: 0.15)
    private var canvas: Color { useLight ? Color(white: 0.94) : Color(red:0.055,green:0.045,blue:0.05) }
    private var bubble: Color { useLight ? .white : Color(red:0.15,green:0.105,blue:0.115) }
    private var ink: Color { useLight ? .black : .white }
    private var header: some View {
        HStack(spacing: 11) {
            Button { dismiss() } label: { Image(systemName:"chevron.left").font(.system(size:20,weight:.bold)).frame(width:36,height:44) }
            Image("LoginBrand").resizable().scaledToFill().frame(width:42,height:42).clipShape(Circle())
            VStack(alignment:.leading,spacing:3) {
                Text("TROPA TEUS7X").font(.system(size:18,weight:.heavy,design:.rounded)).lineLimit(1)
                HStack(spacing:5) { Circle().fill(model.connected ? Color.green : Color.gray).frame(width:7,height:7); Text("\(model.online) online").font(.caption).lineLimit(1) }
            }
            Spacer(minLength:4)
            if model.isAdmin {
                Button { adminPin = model.pin; showAdmin = true } label: { Image(systemName:"checkmark.shield.fill").font(.system(size:22)).foregroundStyle(.white) }.accessibilityLabel("Painel ADMIN")
            }
            Button { useLight.toggle() } label: { Image(systemName:useLight ? "moon.fill":"sun.max.fill").font(.system(size:21)) }.accessibilityLabel("Alternar tema")
            Button { name = model.profile?.name ?? ""; avatarDraft = nil; avatarSelection = nil; showProfile = true } label: { avatarView(model.profile?.avatar, name:model.profile?.name ?? "", color:accent, size:34) }.accessibilityLabel("Meu perfil")
        }.foregroundStyle(.white).padding(.horizontal,12).padding(.vertical,10).background(Color(red:0.35,green:0.025,blue:0.045))
    }
    var body: some View {
        VStack(spacing:0) {
            header
            if !model.pin.isEmpty { HStack(alignment:.top,spacing:9) { Image(systemName:"pin.fill").foregroundStyle(accent); Text(model.pin).font(.system(size:13,weight:.semibold)).foregroundStyle(ink).frame(maxWidth:.infinity,alignment:.leading) }.padding(12).background(bubble) }
            if !model.error.isEmpty { Text(model.error).font(.caption).foregroundStyle(accent).padding(8).frame(maxWidth:.infinity) }
            if !voice.error.isEmpty { Text(voice.error).font(.caption).foregroundStyle(accent).padding(8).frame(maxWidth:.infinity) }
            if model.profile == nil {
                Spacer()
                if model.ready { VStack(spacing:14) { Image(systemName:"person.crop.circle.badge.plus").font(.system(size:46)).foregroundStyle(accent); Text("Escolha seu nome").font(.title2.bold()).foregroundStyle(ink); TextField("Seu apelido",text:$name).textFieldStyle(.roundedBorder).autocorrectionDisabled(); Button("Entrar no chat") { Task { await model.saveName(name) } }.buttonStyle(.borderedProminent).tint(accent).disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).count < 2 || model.busy) }.padding(28) }
                else { ProgressView().tint(accent); Text("Conectando ao chat…").foregroundStyle(ink).font(.caption).padding(10) }
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView { LazyVStack(spacing:8) { ForEach(model.messages) { item in messageRow(item).id(item.id) }; Color.clear.frame(height:1).id("chat-bottom") }.padding(.horizontal,12).padding(.vertical,10) }
                        .background { GeometryReader { g in ZStack { canvas; ForEach(0..<30,id:\.self) { i in Image(systemName:["heart.fill","star.fill","bolt.fill","bubble.left.fill","paperplane.fill"][i % 5]).font(.system(size:16)).foregroundStyle(ink.opacity(0.035)).position(x: CGFloat((i*79)%max(1,Int(g.size.width))),y:CGFloat((i*113)%max(1,Int(g.size.height)))) } } } }
                        .onAppear { proxy.scrollTo("chat-bottom",anchor:.bottom) }
                        .onChange(of:model.messages.last?.id) { _ in withAnimation(.easeOut(duration:0.18)) { proxy.scrollTo("chat-bottom",anchor:.bottom) } }
                }
                if showEmoji { VStack(spacing:8) {
                    PhotosPicker(selection:$selectedPhoto, matching:.images, photoLibrary:.shared()) { Label("Galeria de fotos",systemImage:"photo.on.rectangle").font(.system(size:14,weight:.semibold)).foregroundStyle(ink).frame(maxWidth:.infinity).padding(10) }.disabled(loadingPhoto || model.sending)
                    HStack { ForEach(["😀","😂","🔥","❤️","👍","😎","🙌"],id:\.self) { emoji in Button(emoji) { draft += emoji; showEmoji = false }.font(.title2) } }.padding(8) }.frame(maxWidth:.infinity).background(bubble) }
                if showStickers {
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
                        Button { Task { if await model.sendPhoto(data) { photoDraft = nil } } } label: { Image(systemName:"paperplane.fill").foregroundStyle(.white).frame(width:46,height:46).background(accent,in:Circle()) }.disabled(model.sending).accessibilityLabel("Enviar foto")
                    }.padding(12).background(canvas)
                } else if voice.recording || voice.draft != nil {
                    HStack(spacing:12) {
                        Button { voice.cancel() } label: { Image(systemName:"trash").font(.title3).foregroundStyle(accent) }.disabled(model.sending).accessibilityLabel("Cancelar áudio")
                        Image(systemName:voice.recording ? "mic.fill":"waveform").foregroundStyle(accent)
                        Text(voice.recording ? "Gravando 0:\(String(format:"%02d",voice.seconds))" : "Áudio 0:\(String(format:"%02d",voice.duration))").foregroundStyle(ink).font(.system(.subheadline,design:.monospaced))
                        Spacer()
                        if voice.recording { Button { voice.finish() } label: { Image(systemName:"stop.fill").font(.title2).foregroundStyle(accent) }.accessibilityLabel("Parar gravação") }
                        else { Button { if let data = voice.draft { Task { if await model.sendAudio(data,duration:voice.duration) { voice.cancel() } } } } label: { Image(systemName:"paperplane.fill").foregroundStyle(.white).frame(width:46,height:46).background(accent,in:Circle()) }.disabled(model.sending).accessibilityLabel("Enviar áudio") }
                    }.padding(12).background(canvas)
                } else {
                    HStack(spacing:10) {
                        Button { showEmoji.toggle(); showStickers = false } label: { Image(systemName:"plus").font(.system(size:25,weight:.medium)).foregroundStyle(accent) }.accessibilityLabel("Galeria e emojis")
                        Button { showStickers.toggle(); showEmoji = false } label: { Image(systemName:"face.smiling").font(.system(size:23)).foregroundStyle(accent) }.accessibilityLabel("Figurinhas")
                        TextField("Mensagem",text:$draft,axis:.vertical).lineLimit(1...4).padding(12).foregroundStyle(ink).background(bubble,in:RoundedRectangle(cornerRadius:24))
                        if draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                            Button { showEmoji = false; showStickers = false; Task { await voice.begin() } } label: { Image(systemName:"mic.fill").font(.system(size:20,weight:.semibold)).foregroundStyle(.white).frame(width:46,height:46).background(accent,in:Circle()) }.disabled(voice.permissionPending || model.sending).accessibilityLabel("Gravar áudio")
                        } else {
                            Button { let text = draft; Task { if await model.send(text), draft == text { draft = "" } } } label: { Image(systemName:"paperplane.fill").font(.system(size:20,weight:.semibold)).foregroundStyle(.white).frame(width:46,height:46).background(accent,in:Circle()) }.disabled(model.sending).accessibilityLabel("Enviar mensagem")
                        }
                    }.padding(.horizontal,12).padding(.vertical,9).background(canvas)
                }
            }
        }.background(canvas.ignoresSafeArea()).preferredColorScheme(useLight ? .light:.dark)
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
        let palette:[Color] = [.cyan,.pink,.purple,.green,.orange,.blue]
        let index = m.author.utf8.reduce(0) { ($0+Int($1)) % 6 }
        let color = m.is_admin == 1 ? accent : palette[index]
        return HStack(alignment:.bottom,spacing:8) {
            if m.mine { Spacer(minLength:42) } else { avatarView(model.avatars[m.author], name:m.name, color:color, size:33) }
            VStack(alignment:.leading,spacing:4) {
                if !m.mine || m.is_admin == 1 { HStack(spacing:4) { Text(m.name).font(.system(size:13,weight:.bold)).foregroundStyle(color); if m.is_admin == 1 { Image(systemName:"checkmark.seal.fill").font(.caption).foregroundStyle(accent); Text("ADMIN").font(.system(size:10,weight:.bold)).foregroundStyle(accent) } } }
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
                        Image(systemName:"waveform").font(.title2).foregroundStyle(m.mine ? .white:ink)
                        Text(m.audio_available == 1 ? "0:\(String(format:"%02d",m.duration ?? 0))":"Indisponível").font(.caption).foregroundStyle(m.mine ? .white:ink)
                    }
                } else {
                    Text(m.body).font(.system(size:16)).foregroundStyle(m.mine ? .white:ink).textSelection(.enabled)
                }
                HStack(spacing:4) { Spacer(minLength:8); Text(Date(timeIntervalSince1970:m.created/1000),style:.time).font(.system(size:10)).foregroundStyle(m.mine ? .white.opacity(0.65):.gray); if m.mine { Image(systemName:"checkmark").font(.system(size:10)).foregroundStyle(.white.opacity(0.65)).accessibilityLabel("Enviada") } }
            }.padding(.horizontal,12).padding(.vertical,8).frame(maxWidth:260,alignment:.leading).fixedSize(horizontal:false,vertical:true).background(m.mine ? Color(red:0.4,green:0.035,blue:0.065):bubble,in:RoundedRectangle(cornerRadius:14))
            if !m.mine { Spacer(minLength:35) }
        }.contextMenu {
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
                    Section("Aviso fixado") {
                        TextField("Aviso",text:$pin,axis:.vertical)
                        Button("Fixar aviso") { Task { await model.adminAction("pin",["text":pin]) } }
                        Button("Remover aviso") { Task { if await model.adminAction("pin",["text":""]) { pin = "" } } }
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
