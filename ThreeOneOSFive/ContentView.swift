import CryptoKit
import QuartzCore
import Foundation
import ImageIO
import SwiftUI
import UIKit

private let dashboardOutlineRed = Color(red: 0.35, green: 0.07, blue: 0.12)

struct ContentView: View {
    @EnvironmentObject private var patchStore: PatchProjectStore
    @EnvironmentObject private var repositoryStore: PackageRepositoryStore
    @State private var showSettings = false

    init() {
#if targetEnvironment(simulator)
        _showSettings = State(initialValue: ProcessInfo.processInfo.arguments.contains("--simulate-settings"))
#endif
    }

    var body: some View {
        CallProtectedDashboard()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.ignoresSafeArea())
            .tint(AppTheme.accent)
            .imageScale(.small)
            .sheet(isPresented: $showSettings) { SettingsView() }
            .patchStorePresentation(patchStore)
            .repositoryStorePresentation(repositoryStore, patchStore: patchStore)
    }
}

// The live active-user count remains visible above the scrolling catalog.
private struct DashboardActiveUsersHeader: View {
    @Environment(\.licenseActiveUsers) private var licenseActiveUsers

    var body: some View {
        ExternalActiveUsersBadge(count: licenseActiveUsers, identifier: "topActiveUsersCounter")
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

// Native compositing keeps the LED off the SwiftUI view update loop.
private struct DashboardLEDBorder: View {
    let active: Bool
    let animated: Bool
    @State private var visible = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(active ? Color(red: 0.48, green: 0.075, blue: 0.13) : dashboardOutlineRed,
                              lineWidth: 0.9)
            if animated && visible {
                DashboardNativeLEDStroke(active: active)
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct DashboardNativeLEDStroke: UIViewRepresentable {
    let active: Bool

    func makeUIView(context: Context) -> DashboardLEDLayerView {
        let view = DashboardLEDLayerView(frame: .zero)
        view.configure(active: active)
        return view
    }

    func updateUIView(_ uiView: DashboardLEDLayerView, context: Context) {
        uiView.configure(active: active)
    }

    static func dismantleUIView(_ uiView: DashboardLEDLayerView, coordinator: ()) {
        uiView.stopLED()
    }
}

private final class DashboardLEDLayerView: UIView {
    private let borderContainer = CALayer()
    private let gradient = CAGradientLayer()
    private let outline = CAShapeLayer()
    private var configuredActive: Bool?
    private let animationKey = "dashboard-led"

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        isUserInteractionEnabled = false
        backgroundColor = .clear
        gradient.type = .conic
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradient.endPoint = CGPoint(x: 0.5, y: 0)
        gradient.locations = [0, 0.64, 0.73, 0.81, 0.85, 0.87, 0.90, 0.95, 1]
        outline.fillColor = UIColor.clear.cgColor
        outline.strokeColor = UIColor.white.cgColor
        outline.lineWidth = 1.0
        borderContainer.mask = outline
        borderContainer.addSublayer(gradient)
        layer.addSublayer(borderContainer)
    }

    required init?(coder: NSCoder) { fatalError("DashboardLEDLayerView is programmatic") }

    func configure(active: Bool) {
        guard configuredActive != active else { return }
        configuredActive = active
        let base = UIColor.clear
        let highlight = UIColor(red: 1, green: active ? 0.065 : 0.025, blue: 0.035, alpha: 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.colors = [
            base.cgColor, base.cgColor,
            highlight.withAlphaComponent(0.25).cgColor,
            highlight.withAlphaComponent(0.85).cgColor,
            highlight.cgColor,
            UIColor(red: 1, green: 0.12, blue: 0.08, alpha: 1).cgColor,
            highlight.cgColor,
            highlight.withAlphaComponent(0.20).cgColor,
            base.cgColor
        ]
        CATransaction.commit()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 2, bounds.height > 2 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        borderContainer.frame = bounds
        outline.frame = borderContainer.bounds
        outline.path = UIBezierPath(roundedRect: borderContainer.bounds.insetBy(dx: 0.5, dy: 0.5),
                                    cornerRadius: 17.5).cgPath
        let side = hypot(bounds.width, bounds.height) + 2
        gradient.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        gradient.position = CGPoint(x: borderContainer.bounds.midX, y: borderContainer.bounds.midY)
        CATransaction.commit()
        startLEDIfNeeded()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stopLED() } else { startLEDIfNeeded() }
    }

    private func startLEDIfNeeded() {
        guard window != nil, bounds.width > 2, bounds.height > 2,
              gradient.animation(forKey: animationKey) == nil else { return }
        let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
        rotation.fromValue = 0
        rotation.toValue = Double.pi * 2
        rotation.duration = 3.5
        rotation.repeatCount = .infinity
        rotation.timingFunction = CAMediaTimingFunction(name: .linear)
        rotation.beginTime = gradient.convertTime(CACurrentMediaTime(), from: nil)
            - CACurrentMediaTime().truncatingRemainder(dividingBy: rotation.duration)
        gradient.add(rotation, forKey: animationKey)
    }

    func stopLED() { gradient.removeAnimation(forKey: animationKey) }
}

private struct CategoryActionButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var enabled: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(enabled && configuration.isPressed && !reduceMotion ? 0.975 : 1)
            .opacity(enabled && configuration.isPressed ? 0.82 : 1)
            .animation(enabled && !reduceMotion ? .easeOut(duration: 0.14) : nil,
                       value: configuration.isPressed)
    }
}

// Equal measured status-card widths and heights, independent of their labels.
private struct EqualStatusCardGrid: Layout {
    private let spacing: CGFloat = 8
    private let minimumCardHeight: CGFloat = 64

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let width: CGFloat
        if let proposedWidth = proposal.width, proposedWidth.isFinite {
            width = max(0, proposedWidth)
        } else {
            let idealCardWidth = subviews.map { $0.sizeThatFits(.unspecified).width }
                .filter { $0.isFinite }.max() ?? 0
            width = idealCardWidth * 2 + spacing
        }
        let cardWidth = max(0, (width - spacing) / 2)
        let cardProposal = ProposedViewSize(width: cardWidth, height: nil)
        let cardHeight = max(minimumCardHeight,
                             subviews.map { $0.sizeThatFits(cardProposal).height }
                                 .filter { $0.isFinite }.max() ?? 0)
        let rows = (subviews.count + 1) / 2
        return CGSize(width: width,
                      height: CGFloat(rows) * cardHeight + CGFloat(max(0, rows - 1)) * spacing)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = (subviews.count + 1) / 2
        guard rows > 0 else { return }
        let cardWidth = max(0, (bounds.width - spacing) / 2)
        let cardHeight = max(0, (bounds.height - CGFloat(rows - 1) * spacing) / CGFloat(rows))
        let cardProposal = ProposedViewSize(width: cardWidth, height: cardHeight)
        for (index, card) in subviews.enumerated() {
            card.place(at: CGPoint(x: bounds.minX + CGFloat(index % 2) * (cardWidth + spacing),
                                    y: bounds.minY + CGFloat(index / 2) * (cardHeight + spacing)),
                       anchor: .topLeading, proposal: cardProposal)
        }
    }
}

// Custom dashboard presentation. Existing Installed functionality remains available.
private struct RoyalDashboardView: View {
    @Environment(\.licenseExpiry) private var licenseExpiry
    @Environment(\.licenseIsLifetime) private var licenseIsLifetime
    private var dispositivoSuportado: Bool {
        let version = AppInfo.versionTuple
        return ExploitSupportPolicy.isSupported(
            major: version.major,
            minor: version.minor,
            patch: version.patch,
            build: AppInfo.osBuild
        )
    }

    private static let phoneModelName: String = {
        let identifier = AppInfo.displayMachineName
        let names = [
            "iPhone11,2": "iPhone XS", "iPhone11,4": "iPhone XS Max",
            "iPhone11,6": "iPhone XS Max", "iPhone11,8": "iPhone XR",
            "iPhone12,1": "iPhone 11", "iPhone12,3": "iPhone 11 Pro",
            "iPhone12,5": "iPhone 11 Pro Max", "iPhone12,8": "iPhone SE (2ª geração)",
            "iPhone13,1": "iPhone 12 mini", "iPhone13,2": "iPhone 12",
            "iPhone13,3": "iPhone 12 Pro", "iPhone13,4": "iPhone 12 Pro Max",
            "iPhone14,2": "iPhone 13 Pro", "iPhone14,3": "iPhone 13 Pro Max",
            "iPhone14,4": "iPhone 13 mini", "iPhone14,5": "iPhone 13",
            "iPhone14,6": "iPhone SE (3ª geração)", "iPhone14,7": "iPhone 14",
            "iPhone14,8": "iPhone 14 Plus", "iPhone15,2": "iPhone 14 Pro",
            "iPhone15,3": "iPhone 14 Pro Max", "iPhone15,4": "iPhone 15",
            "iPhone15,5": "iPhone 15 Plus", "iPhone16,1": "iPhone 15 Pro",
            "iPhone16,2": "iPhone 15 Pro Max", "iPhone17,1": "iPhone 16 Pro",
            "iPhone17,2": "iPhone 16 Pro Max", "iPhone17,3": "iPhone 16",
            "iPhone17,4": "iPhone 16 Plus", "iPhone17,5": "iPhone 16e"
        ]
        return names[identifier] ?? identifier
    }()

    private func infoTile(_ symbol: String, tint: Color, size: CGFloat = 34) -> some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(tint.opacity(0.20), lineWidth: 0.8)
            }
            .accessibilityHidden(true)
    }

    // The actual device and license values are unchanged; only their layout changes.
    private func infoRow(_ icon: String, label: String, value: String,
                         tint: Color, color: Color = .white,
                         compactValue: Bool = false) -> some View {
        HStack(spacing: 8) {
            infoTile(icon, tint: tint, size: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(label.uppercased())
                    .font(.system(size: 9, weight: .heavy, design: .rounded))
                    .tracking(1.05)
                    .foregroundStyle(Color(white: 0.62))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Text(value)
                    .font(.system(size: compactValue ? 11 : 13, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .lineLimit(compactValue ? 1 : 2)
                    .minimumScaleFactor(compactValue ? 0.68 : 0.74)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 64, maxHeight: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 14)
                .fill(Color.black)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(tint.opacity(0.26), lineWidth: 1)
        }
        .overlay(alignment: .leading) {
            Capsule()
                .fill(tint)
                .frame(width: 3, height: 22)
                .shadow(color: tint.opacity(0.28), radius: 5)
                .padding(.leading, 1)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var remainingDaysRow: some View {
        if licenseIsLifetime {
            infoRow("key.fill", label: "Licença", value: "Vitalícia", tint: Color(red: 1, green: 0.78, blue: 0.15), color: .green)
        } else if let deadline = licenseExpiry {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let seconds = Int(max(0, deadline.timeIntervalSince(context.date)).rounded(.up))
                // Keep the complete countdown on one line in the license tile.
                let remaining = seconds <= 0 ? "Expirada" :
                    String(format: "%02dD %02dH %02dM %02dS",
                           seconds / 86400, (seconds % 86400) / 3600,
                           (seconds % 3600) / 60, seconds % 60)
                infoRow("key.fill", label: "Licença", value: remaining, tint: Color(red: 1, green: 0.78, blue: 0.15),
                        color: seconds <= 86400 ? .red : .green,
                        compactValue: seconds > 0)
            }
        } else {
            infoRow("key.fill", label: "Licença", value: "—", tint: Color(red: 1, green: 0.78, blue: 0.15), color: Color(white: 0.65))
        }
    }

    private var twoColumnGrid: [GridItem] {
        [GridItem(.flexible(minimum: 0), spacing: 8),
         GridItem(.flexible(minimum: 0), spacing: 8)]
    }

    private func sectionHeading(_ title: String, icon: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(
                    LinearGradient(colors: [Color(red: 1, green: 0.17, blue: 0.20),
                                            Color(red: 0.66, green: 0.025, blue: 0.11)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 10))
                .shadow(color: .red.opacity(0.28), radius: 7)
                .accessibilityHidden(true)

            Text(title)
                .font(.system(size: 14, weight: .heavy, design: .rounded))
                .tracking(1.0)
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.74)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 2)
        }
    }

    private var deviceInfoList: some View {
        let supported = dispositivoSuportado
        return VStack(alignment: .leading, spacing: 10) {
            sectionHeading("STATUS DO IPHONE", icon: "iphone")

            EqualStatusCardGrid {
                infoRow("apple.logo", label: "iOS", value: AppInfo.osVersion, tint: .red)
                infoRow("iphone", label: "Dispositivo", value: Self.phoneModelName, tint: .red)
                infoRow(supported ? "checkmark.shield.fill" : "xmark.shield.fill",
                        label: "Suporte", value: supported ? "Suportado" : "Não suportado",
                        tint: supported ? .green : .red, color: supported ? .green : .red)
                remainingDaysRow
            }
            .padding(8)
            .overlay {
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(dashboardOutlineRed, lineWidth: 0.9)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 1)
    }

    @State private var catalogRefreshPending = true

    @EnvironmentObject private var patchStore: PatchProjectStore
    @ObservedObject private var recursos = RecursosOnlineSync.shared
    @State private var selectedCategory = "FF NORMAL"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var dashboardScenePhase
    private var shouldAnimateFileLEDs: Bool {
        // Keep LED layers mounted when the native alert closes.
        !reduceMotion && dashboardScenePhase == .active && !listedFiles.isEmpty
    }
    @State private var listedFilesByCategory: [String: [ListedFile]] = [:]
    private var listedFiles: [ListedFile] { listedFilesByCategory[selectedCategory] ?? [] }
    @State private var activeListedFileIDs: Set<String> = []
    @State private var listRefreshTask: Task<([String: [ListedFile]], Set<String>), Never>?
    @State private var listRefreshID = UUID()
    @State private var listLoading = false
    @AppStorage("license.savedKey") private var onlineKey = ""
    @State private var catalogPackageFiles: [OnlineCatalogPackage] = []
    @State private var catalogPreparationTask: Task<[OnlineCatalogPackage], Never>?
    @State private var catalogPreparationID = UUID()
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

    private struct ListedFile: Identifiable, Equatable {
        var sourceName: String = ""
        let id: String
        let name: String
    }
    private nonisolated static func buildCategoryLists(
        catalogPackageFiles: [OnlineCatalogPackage],
        libraryItems: [PatchLibraryItem]
    ) -> [String: [ListedFile]] {
        guard !Task.isCancelled else { return [:] }
        let categoryNames = ["FF NORMAL", "FF MAX", "AP", "TEXTURA", "HOLOGRAMA", "OUTROS"]
        let normalAsset = "assetindexer.dpzcmlmuumo4oalw5h6onbhz1ei~3d"
        let maxAsset = "assetindexer.jv5ox4jagwmtes~2bqunuamjqr5s8~3d"
        var rows = Dictionary(uniqueKeysWithValues: categoryNames.map { ($0, [ListedFile]()) })
        let installedByID = Dictionary(libraryItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // Classify a decoded package once for all visible categories.
        func categoriesForProject(_ project: PatchProject) -> Set<String> {
            let paths = project.rules.map(\.relativePath) + project.directories.map(\.relativePath)
            // Keep the original AP classification separate from the other tabs.
            if paths.contains(where: { path in
                let normalized = path.replacingOccurrences(of: "\\", with: "/").lowercased()
                return ("/" + normalized + "/").contains("/documents/contentcache/compulsory/ios/gameassetbundles/cache_res.gkllyqzsx4attde55sdmrh9sjoi~3d/")
            }) { return ["AP"] }
            var targets = Set<String>()
            for path in paths {
                for component in path.lowercased().split(separator: "/") {
                    if component == Substring(normalAsset) { targets.insert("FF NORMAL") }
                    if component == Substring(maxAsset) { targets.insert("FF MAX") }
                }
            }
            if paths.contains(where: Self.isHologramPath) { targets.insert("HOLOGRAMA") }
            else if Self.isTexturePackage(paths) { targets.insert("TEXTURA") }
            // Only unmatched, authenticated catalog entries belong to Outros.
            return targets.isEmpty ? ["OUTROS"] : targets
        }

        // Only catalog entries whose authenticated bytes match the already
        // decoded library item can be listed. No repeated file reads or decoding.
        for entry in catalogPackageFiles {
            if Task.isCancelled { return [:] }
            guard let existing = installedByID[entry.summary.packageID],
                  existing.packageDigest == entry.digest,
                  let project = existing.project else { continue }
            let url = entry.url
            let baseName = url.deletingPathExtension().lastPathComponent
            let targets = categoriesForProject(project)
            guard !targets.isEmpty else { continue }
            let name = cleanPatchName(baseName.replacingOccurrences(of: " APOSTADO", with: ""))
            let row = ListedFile(sourceName: url.lastPathComponent, id: "project-\(existing.id)", name: name)
            for target in targets { rows[target, default: []].append(row) }
        }

        // De-duplicate in each category independently, preserving the first canonical row.
        for category in categoryNames {
            if Task.isCancelled { return [:] }
            var seenIDs = Set<String>()
            var seenNames = Set<String>()
            rows[category] = (rows[category] ?? []).filter { file in
                let nameKey = file.name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
                    .replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)
                return seenIDs.insert(file.id).inserted && seenNames.insert(nameKey).inserted
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        return rows
    }

    // The checked state is derived from a real, restorable transaction,
    // rather than from an in-memory selection that survives failed restores.
    @State private var activationBusy = false
    @State private var bundledImportQueue: [OnlineCatalogPackage] = []
    @State private var bundledImportInProgress = false
    @State private var aguardaCatalogo = false
    @State private var bundledImportPrepared = false
    @State private var activationMessage: String? = nil
    @State private var activationCategory = "FF NORMAL"
    @State private var showActivationMessage = false
    private let categories: [(String, String, String)] = [
        ("FF NORMAL", "flame.fill", "FF Normal"),
        ("FF MAX", "flame.fill", "FF MAX"),
        ("TEXTURA", "square.grid.2x2.fill", "Skins / Texturas"),
        ("HOLOGRAMA", "wand.and.stars", "Hologramas")
    ]

    var body: some View {
        GeometryReader { geometry in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 16) {
                    deviceInfoList
                    catalogPanel
                    CommunityLinksButton()
                        .padding(.top, 3)
                    if !recursos.erro.isEmpty { Text(recursos.erro).font(.caption).foregroundStyle(.red) }
                    if !recursos.avisoMigracao.isEmpty { Text(recursos.avisoMigracao).font(.caption).foregroundStyle(Color(white: 0.72)) }
                }
                .animation(nil, value: selectedCategory)
                .padding(.horizontal, 16)
                // At rest, leave room for the system status bar and the badge.
                .padding(.top, geometry.safeAreaInsets.top + 43)
                .padding(.bottom, 32)
            }
            .accessibilityIdentifier("externalDashboardScroll")
            // The list extends to the top screen edge during scrolling.
            .ignoresSafeArea(.container, edges: .top)
        }
        .overlay(alignment: .top) {
            // Float only the badge; no opaque full-width header.
            DashboardActiveUsersHeader()
                .padding(.horizontal, 16)
                .padding(.top, 5)
                .allowsHitTesting(false)
        }
        .background { ForestVisualTheme(screen: .files).ignoresSafeArea() }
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

        }
        .alert(activationAlertTitle, isPresented: $showActivationMessage) {
            Button("OK", role: .cancel) {
                showActivationMessage = false
            }
        } message: {
            Text(activationAlertText)
        }

    }


    private var activationAlertTitle: String {
        if activationMessage == "ARQUIVO ATIVADO COM SUCESSO" { return "ATIVADO" }
        if activationMessage == "ARQUIVO DESATIVADO COM SUCESSO" { return "DESATIVADO" }
        return "Ativação do arquivo"
    }

    private var activationAlertText: String {
        let activated = activationMessage == "ARQUIVO ATIVADO COM SUCESSO"
        let deactivated = activationMessage == "ARQUIVO DESATIVADO COM SUCESSO"
        guard activated || deactivated else {
            return activationMessage ?? "Não foi possível concluir a operação."
        }
        switch activationCategory {
        case "FF NORMAL", "FF MAX":
            return activated ? "HS INJETADO COM SUCESSO!" : "HS DESATIVADO COM SUCESSO!"
        case "HOLOGRAMA":
            return activated ? "HOLOGRAMA INJETADO COM SUCESSO!" : "HOLOGRAMA DESATIVADO COM SUCESSO!"
        case "TEXTURA":
            return activated ? "TEXTURA ATIVADA COM SUCESSO!" : "TEXTURA DESATIVADA COM SUCESSO!"
        default:
            return activated ? "ARQUIVO ATIVADO COM SUCESSO!" : "ARQUIVO DESATIVADO COM SUCESSO!"
        }
    }

    private var catalogPanel: some View {
        // Enclose the tabs, file list and refresh button.
        // The community button is outside this boundary.
        VStack(alignment: .leading, spacing: 16) {
            middleCategoryBar
            categoryPanel
            BotaoAtualizar3105()
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 7)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black, in: RoundedRectangle(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .strokeBorder(dashboardOutlineRed, lineWidth: 0.9)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var middleCategoryBar: some View {
        LazyVGrid(columns: twoColumnGrid, alignment: .leading, spacing: 8) {
            ForEach(categories, id: \.0) { item in
                categoryButton(item)
            }
        }
    }

    private func categoryButton(_ item: (String, String, String)) -> some View {
        let selected = selectedCategory == item.0
        return Button {
            selectedCategory = item.0
        } label: {
            HStack(spacing: 8) {
                Image(systemName: item.1)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(selected ? Color.white : Color(white: 0.84))
                    .frame(width: 32, height: 32)
                    .background(selected ? Color.white.opacity(0.18) : Color.white.opacity(0.07),
                                in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)

                Text(item.2.uppercased())
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .tracking(0.55)
                    .foregroundStyle(Color.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.80)
                    .frame(maxWidth: .infinity, alignment: .leading)

            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 13)
                        .fill(LinearGradient(colors: [Color(red: 0.70, green: 0.035, blue: 0.11),
                                                      Color(red: 0.99, green: 0.10, blue: 0.16)],
                                             startPoint: .leading, endPoint: .trailing))
                } else {
                    RoundedRectangle(cornerRadius: 13)
                        .fill(Color.black)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 13)
                    .strokeBorder(selected ? Color.white.opacity(0.19) : Color.white.opacity(0.11),
                                  lineWidth: 1)
            }
            .shadow(color: selected ? Color.red.opacity(0.25) : .clear, radius: 7, y: 3)
            .contentShape(RoundedRectangle(cornerRadius: 13))
        }
        .buttonStyle(CategoryActionButtonStyle())
        .accessibilityLabel(item.2)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("dashboardCategory.\(item.0)")
    }

    @ViewBuilder
    private var categoryPanel: some View {
        if let category = categories.first(where: { $0.0 == selectedCategory }) {
            let categoryTitle = category.2.uppercased()
            let texture = selectedCategory == "TEXTURA"
            HStack {
                Text(categoryTitle)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(Color(white: 0.65))
                Spacer()
                Text("\(listedFiles.count) \(listedFiles.count == 1 ? "item" : "itens")")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Color(white: 0.60))
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
            if ["FF NORMAL", "FF MAX", "HOLOGRAMA"].contains(selectedCategory) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.red)
                        .padding(.top, 1)
                        .accessibilityHidden(true)
                    Text("Entre no jogo até 40%, volte aqui e ative o patch escolhido. Retorne ao jogo e espere chegar ao lobby; quando chegar, volte aqui, desative o patch e retorne ao jogo.")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color(white: 0.80))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 13))
                .overlay {
                    RoundedRectangle(cornerRadius: 13)
                        .strokeBorder(dashboardOutlineRed, lineWidth: 0.9)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .accessibilityIdentifier("categoryInstructions")
            }
            if listedFiles.isEmpty && listedFilesByCategory[selectedCategory] == nil && (listLoading || !bundledImportPrepared || bundledImportInProgress || !bundledImportQueue.isEmpty) {
                ProgressView("Carregando arquivos…")
                    .tint(.red)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 36)
            } else if listedFiles.isEmpty {
                Text("Nenhum arquivo disponível na aba \(selectedCategory).")
                    .foregroundStyle(Color(white: 0.72)).font(.system(size: 13))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(.vertical, 36)
            } else {
                LazyVStack(spacing: 11) {
                    ForEach(listedFiles) { file in
                        let photo = texture ? recursos.skin(file.sourceName) : nil
                        let name = file.name == "PERS - ALOK 22" ? "PERS - ALOK 2" : file.name
                        let title = photo?.titulo.isEmpty == false ? (photo?.titulo ?? name) : name
                        Button {
                            activateListedFile(file)
                        } label: {
                            DashboardFileRowContent(title: title, category: categoryTitle,
                                                    texture: texture, active: activeListedFileIDs.contains(file.id),
                                                    photo: photo)
                                .equatable()
                                .overlay {
                                    DashboardLEDBorder(active: activeListedFileIDs.contains(file.id),
                                                       animated: shouldAnimateFileLEDs)
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(activeListedFileIDs.contains(file.id) ? .isSelected : [])
                        .disabled(activationBusy || showActivationMessage)
                    }
                }
            }
        } else {
            Text("Nenhum arquivo nesta categoria.")
                .foregroundStyle(Color(white: 0.72)).font(.system(size: 15))
                .frame(maxWidth: .infinity).padding(.vertical, 36)
        }
    }

    // Process catalog notifications without reloading an unchanged package list.
    @MainActor
    private func sincronizacaoAutomatica() async {
        // O WebSocket é gerenciado pelo gate de licença.
        // Este loop apenas processa eventos pendentes, sem polling HTTP.
        while !Task.isCancelled {
            let chave = onlineKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if UIApplication.shared.applicationState == .active, !chave.isEmpty,
               let device = UIDevice.current.identifierForVendor?.uuidString,
               catalogRefreshPending, !recursos.carregando,
               !patchStore.isBusy, bundledImportQueue.isEmpty, catalogPreparationTask == nil {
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
        catalogPreparationTask?.cancel()
        let id = UUID()
        catalogPreparationID = id
        let sourceURLs = recursos.pacotes3105
        let revision = recursos.revisao3105
        let complete = recursos.catalogoCompleto
        listLoading = true
        let worker = Task.detached(priority: .userInitiated) {
            var seen = Set<UUID>()
            var packages: [OnlineCatalogPackage] = []
            for url in sourceURLs {
                if Task.isCancelled { return [] as [OnlineCatalogPackage] }
                guard url.pathExtension.lowercased() == "3105",
                      let entry = try? OnlineCatalogPackage.inspect(url),
                      seen.insert(entry.summary.packageID).inserted else { continue }
                packages.append(entry)
            }
            return packages
        }
        catalogPreparationTask = worker
        Task { @MainActor in
            let packages = await worker.value
            guard catalogPreparationID == id else { return }
            catalogPreparationTask = nil
            guard !worker.isCancelled, ProtectedOnlineStorage.isUnlocked else { return }
            guard revision == recursos.revisao3105, sourceURLs == recursos.pacotes3105 else {
                prepareBundledImports()
                return
            }
            guard !patchStore.isBusy else {
                aguardaCatalogo = true
                return
            }
            applyCatalogPreparation(packages, sourceCount: sourceURLs.count, complete: complete)
        }
    }

    private func applyCatalogPreparation(_ packages: [OnlineCatalogPackage], sourceCount: Int, complete: Bool) {
        let ids = Set(packages.map { $0.summary.packageID })
        let installedByID = Dictionary(patchStore.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var files: [OnlineCatalogPackage] = []
        var queue: [OnlineCatalogPackage] = []
        for entry in packages {
            if let existing = installedByID[entry.summary.packageID] {
                if existing.packageDigest != entry.digest {
                    // Keep the pre-existing protection against replacing locally edited or active data.
                    guard recursos.gerenciado(existing), DevicePatchService.latestReceipt(projectID: existing.id) == nil else {
                        recursos.pendente()
                        continue
                    }
                    queue.append(entry)
                }
            } else {
                queue.append(entry)
            }
            files.append(entry)
        }
        if complete && ids.count == sourceCount {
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
        catalogPackageFiles = files.sorted {
            $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
        }
        bundledImportQueue = queue
        if !queue.isEmpty {
            listRefreshTask?.cancel()
            listRefreshID = UUID()
            listedFilesByCategory = [:]
            listLoading = true
        }
        importNextBundledPackage()
    }

    private func importNextBundledPackage() {
        guard !patchStore.isBusy, !bundledImportInProgress else { return }
        guard ProtectedOnlineStorage.isUnlocked else { return }
        let catalogURLs = Set(recursos.pacotes3105)
        let installedByID = Dictionary(patchStore.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Ordinary online packages are processed together, but only one package
        // is decrypted at a time. Password-protected packages keep the existing
        // interactive import path.
        var batch: [OnlineImportEntry] = []
        while let next = bundledImportQueue.first {
            if next.summary.isPasswordProtected && !batch.isEmpty { break }
            let entry = bundledImportQueue.removeFirst()
            guard catalogURLs.contains(entry.url) else { continue }
            let item = installedByID[entry.summary.packageID]
            if let item {
                if item.packageDigest == entry.digest { continue }
                guard recursos.gerenciado(item),
                      DevicePatchService.latestReceipt(projectID: item.id) == nil else { continue }
            }
            if entry.summary.isPasswordProtected {
                guard let bytes = try? entry.readVerified() else { continue }
                bundledImportInProgress = patchStore.importPackage(data: bytes, origin: recursos.origem(digest: entry.digest))
                return
            }
            batch.append(OnlineImportEntry(package: entry, origin: recursos.origem(digest: entry.digest),
                                           existingURL: item?.packageURL, expectedExistingDigest: item?.packageDigest))
        }
        if !batch.isEmpty {
            bundledImportInProgress = patchStore.importOnlineBatch(batch)
            if bundledImportInProgress { return }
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

    private func deactivateListedFile(_ file: ListedFile, receipt: PatchTransactionReceipt) {
        activationBusy = true
        Task.detached(priority: .userInitiated) {
            do {
                try DevicePatchService.restore(receipt: receipt)
                await MainActor.run {
                    activationBusy = false
                    activeListedFileIDs.remove(file.id)
                    patchStore.reload()
                    refreshAssetFiles()
                    activationMessage = "ARQUIVO DESATIVADO COM SUCESSO"
                    showActivationMessage = true
                }
            } catch {
                await MainActor.run {
                    activationBusy = false
                    refreshAssetFiles()
                    activationMessage = "Não foi possível desativar o arquivo: \(error.localizedDescription). O arquivo permanece marcado como ativo enquanto a restauração não for concluída."
                    showActivationMessage = true
                }
            }
        }
    }

    private func activateListedFile(_ file: ListedFile) {
        guard !activationBusy else { return }
        activationCategory = selectedCategory
        if let id = packageID(for: file),
           let receipt = DevicePatchService.latestReceipt(projectID: id) {
            deactivateListedFile(file, receipt: receipt)
            return
        }
        guard file.id.hasPrefix("project-") else { return }
        guard let item = patchStore.items.first(where: { "project-\($0.id)" == file.id }),
              let baseProject = item.project else {
            activationMessage = "O arquivo ainda não está disponível na biblioteca."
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
                    activationBusy = false
                    activeListedFileIDs.insert(file.id)
                    patchStore.reload()
                    refreshAssetFiles()
                    activationMessage = "ARQUIVO ATIVADO COM SUCESSO"
                    showActivationMessage = true
                }
            } catch {
                await MainActor.run {
                    activationBusy = false
                    refreshAssetFiles()
                    activationMessage = "Não foi possível ativar o arquivo: \(error.localizedDescription)"
                    showActivationMessage = true
                }
            }
        }
    }

    // The shader marker takes precedence over the general texture directory.
    private nonisolated static func isHologramPath(_ path: String) -> Bool {
        let normalized = path.lowercased()
        return normalized.contains("optionalavatarres_commonab_shader.huqjngnfgzzlkb4fsl7l9fg0are~3d")
    }

    private nonisolated static func isTextureDirectory(_ path: String) -> Bool {
        let expected = "documents/contentcache/optional/ios/optionalavatarres/gameassetbundles/"
        let normalized = path.replacingOccurrences(of: "\\", with: "/").lowercased()
        return normalized.hasPrefix(expected)
            && normalized.count > expected.count
            && !isHologramPath(normalized)
    }

    // Keep hologram targets out of the texture category, even when another
    // target in the same package is within the texture directory.
    private nonisolated static func isTexturePackage(_ paths: [String]) -> Bool {
        !paths.contains(where: isHologramPath) && paths.contains(where: isTextureDirectory)
    }

    private func refreshAssetFiles() {
        guard bundledImportPrepared else { return }
        listRefreshTask?.cancel()
        let packages = catalogPackageFiles
        let items = patchStore.items
        let refreshID = UUID()
        listRefreshID = refreshID
        listLoading = true
        let worker = Task.detached(priority: .utility) {
            let rows = Self.buildCategoryLists(catalogPackageFiles: packages,
                                              libraryItems: items)
            // Compute presentation state once, outside the main thread.
            // The actual operation still verifies current state independently.
            let ids = Set(rows.values.flatMap { $0.map(\.id) })
            var active = Set<String>()
            for id in ids {
                if Task.isCancelled { break }
                guard id.hasPrefix("project-"),
                      let uuid = UUID(uuidString: String(id.dropFirst("project-".count))) else { continue }
                if DevicePatchService.latestReceipt(projectID: uuid) != nil {
                    active.insert(id)
                }
            }
            return (rows, active)
        }
        listRefreshTask = worker
        Task { @MainActor in
            let (rows, active) = await worker.value
            guard listRefreshID == refreshID, !worker.isCancelled else { return }
            if listedFilesByCategory != rows { listedFilesByCategory = rows }
            if activeListedFileIDs != active { activeListedFileIDs = active }
            listLoading = false
            listRefreshTask = nil
        }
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
    @Published var avisoMigracao = ""
    @Published private(set) var carregando = false
    private(set) var catalogoCompleto = false
    func origem(_ data: Data) -> PatchPackageOrigin {
        origem(digest: Data(SHA256.hash(data: data)))
    }
    func origem(digest: Data) -> PatchPackageOrigin {
        PatchPackageOrigin(repositoryName: "KV 3105",
            repositoryURL: URL(string: "https://arquivos-api.teus7x.workers.dev/3105/catalogo")!,
            packageIdentifier: digest.base64EncodedString())
    }
    func gerenciado(_ item: PatchLibraryItem) -> Bool {
        guard !item.isAuthorCopy, let fonte = item.origin, fonte.repositoryName == "KV 3105",
              let data = try? PatchProjectLibrary.readPackage(at: item.packageURL) else { return false }
        return fonte == origem(data)
    }
    func pendente() {
        let aviso = "Os arquivos ativos ou locais foram preservados. Desative os arquivos ativos e toque em Atualizar."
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
        let (data, response) = try await ProtectedOnlineStorage.session.data(for: req)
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
            if photos.isEmpty, let file, let raw = try? ProtectedOnlineStorage.read(file),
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
                    let (raw, response) = try await ProtectedOnlineStorage.session.data(for: req)
                    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                    let decodePage = Task.detached(priority: .utility) {
                        try JSONDecoder().decode(PhotoPage.self, from: raw)
                    }
                    let page = try await withTaskCancellationHandler {
                        try await decodePage.value
                    } onCancel: {
                        decodePage.cancel()
                    }
                    try Task.checkCancellation()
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
                    try? ProtectedOnlineStorage.write(bytes, to: file)
                }
            } catch {
                if !Task.isCancelled { requestedPhotos = false }
            }
        }
    }

    func atualizar(projeto: String, key: String, device: String, manual: Bool) async {
        guard !carregando, !key.isEmpty, !device.isEmpty, projeto == "3105",
              ProtectedOnlineStorage.isUnlocked else { return }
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
            if !manual, !deveConferirServidor,
               let bytes = try? ProtectedOnlineStorage.read(indiceLocal),
               let salvos = try? JSONDecoder().decode([String].self, from: bytes) {
                let disponiveis = salvos.filter { nome in
                    !nome.isEmpty && nome != "." && nome != ".." &&
                    !nome.contains("/") && !nome.contains("\\") && !nome.contains("\0") &&
                    ProtectedOnlineStorage.isProtectedFile(pasta.appendingPathComponent(nome))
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
                let (data, response) = try await ProtectedOnlineStorage.session.data(for: request)
                if nome == "catalogo", (response as? HTTPURLResponse)?.statusCode == 409 {
                    return Data("[]".utf8) // A confirmação independente abaixo continua obrigatória.
                }
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw URLError(.badServerResponse) }
                return data
            }
            let remota = try? JSONDecoder().decode(Versao.self, from: try await obter("versao"))
            try Task.checkCancellation()
            if !manual, let remota, !remota.versao.isEmpty,
               let versionBytes = try? ProtectedOnlineStorage.read(versaoLocal),
               String(data: versionBytes, encoding: .utf8) == remota.versao,
               let bytes = try? ProtectedOnlineStorage.read(indiceLocal),
               let salvos = try? JSONDecoder().decode([String].self, from: bytes),
               remota.quantidade == nil || remota.quantidade == salvos.count,
               salvos.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("/") && !$0.contains("\\") && !$0.contains("\0") && ProtectedOnlineStorage.isProtectedFile(pasta.appendingPathComponent($0)) }) {
                nomes = salvos
                if projeto == "3105" {
                    let cached = salvos.map { pasta.appendingPathComponent($0) }
                        .filter { $0.pathExtension.lowercased() == "3105" }
                    let changed = !catalogoCompleto || pacotes3105 != cached
                    catalogoCompleto = true
                    pacotes3105 = cached
                    if changed { revisao3105 += 1 }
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
                    erro = "O painel ainda não confirmou que o catálogo está vazio. Tente atualizar novamente."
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
                    if let hash = hashes[nome], let local = try? ProtectedOnlineStorage.read(pasta.appendingPathComponent(nome)),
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
                    try ProtectedOnlineStorage.write(data, to: destino)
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
                erro = "O catálogo anterior foi mantido. Falha nos arquivos: " + falhas.joined(separator: ", ")
                return
            }
            let pacotes = baixados.filter { ($0 as NSString).pathExtension.lowercased() == "3105" }
            guard items.isEmpty || !pacotes.isEmpty else {
                erro = "O catálogo não contém arquivos .3105 válidos. Os arquivos atuais foram mantidos."
                return
            }
            var ids = Set<UUID>()
            for nome in pacotes {
                let bytes = try PatchProjectLibrary.readPackage(at: temporaria.appendingPathComponent(nome))
                let id = try PatchPackageCodec.inspect(bytes).packageID
                guard ids.insert(id).inserted else {
                    erro = "Há dois arquivos com o mesmo identificador. O catálogo anterior foi mantido."
                    return
                }
            }
            let anterior = raiz.appendingPathComponent(UUID().uuidString)
            try fm.moveItem(at: pasta, to: anterior)
            do {
                try fm.moveItem(at: temporaria, to: pasta)
                try ProtectedOnlineStorage.write(JSONEncoder().encode(baixados), to: indiceLocal)
            } catch {
                if fm.fileExists(atPath: pasta.path) { try? fm.moveItem(at: pasta, to: temporaria) }
                try? fm.moveItem(at: anterior, to: pasta)
                throw error
            }
            try? fm.removeItem(at: anterior)
            if let remota, !remota.versao.isEmpty {
                try? ProtectedOnlineStorage.write(Data(remota.versao.utf8), to: versaoLocal)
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
                    mensagem = "Valide sua chave antes de atualizar."
                    mostrarAviso = true
                    return
                }
                await sync.atualizar(projeto: "3105", key: key, device: device, manual: true)
                mensagem = sync.erro.isEmpty
                    ? "Arquivos válidos encontrados: \(sync.pacotes3105.count)"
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
                .safeAreaInset(edge: .top, spacing: 0) {
                    DashboardActiveUsersHeader()
                        .padding(.horizontal, 16)
                        .padding(.top, 5)
                        .padding(.bottom, 7)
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
    @State private var showing = false
    private let crimson = Color(red: 0.87, green: 0.035, blue: 0.105)
    private let links = [
        ("Grupo de chat", "person.3.fill", "https://chat.whatsapp.com/GqofVhibOEC5xQOHjH9a17?s=cl&p=i&iam=2"),
        ("Canal de atualizações", "megaphone.fill", "https://whatsapp.com/channel/0029VbDxKHz11ulJbTQFFV0P")
    ]

    var body: some View {
        Button { showing = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.3.fill").font(.system(size: 17, weight: .semibold))
                Text("Meus grupos").font(.system(size: 16, weight: .semibold, design: .rounded))
                Spacer()
                Image(systemName: "chevron.up").font(.system(size: 12, weight: .bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(LinearGradient(colors: [crimson.opacity(0.85), Color(red: 0.58, green: 0.01, blue: 0.06).opacity(0.85)],
                                       startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 15))
        }
        .buttonStyle(CategoryActionButtonStyle())
        .sheet(isPresented: $showing) {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Meus grupos").font(.title2.bold())
                    Spacer()
                    Button { showing = false } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2).foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                    }.accessibilityLabel("Fechar")
                }
                ForEach(links.indices, id: \.self) { index in
                    let item = links[index]
                    if let url = URL(string: item.2) {
                        Link(destination: url) {
                            HStack(spacing: 12) {
                                Image(systemName: item.1)
                                    .foregroundStyle(.white)
                                    .frame(width: 40, height: 40)
                                    .background(crimson, in: Circle())
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.0).font(.headline).foregroundStyle(.white)
                                    Text("WhatsApp").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "arrow.up.right").foregroundStyle(.white)
                            }
                            .padding(14)
                            .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 18))
                        }.buttonStyle(.plain)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(20)
            .background(Color(white: 0.05).ignoresSafeArea())
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .preferredColorScheme(.dark)
        }
    }
}

// Keep the file label and its presentation independent of the catalog container.
private struct DashboardFileRowContent: View, Equatable {
    let title: String
    let category: String
    let texture: Bool
    let active: Bool
    let photo: RecursosOnlineSync.SkinPhoto?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.title == rhs.title && lhs.category == rhs.category &&
        lhs.texture == rhs.texture && lhs.active == rhs.active &&
        lhs.photo?.nome == rhs.photo?.nome && lhs.photo?.rev == rhs.photo?.rev &&
        lhs.photo?.jpg.count == rhs.photo?.jpg.count
    }

    var body: some View {
        HStack(spacing: 13) {
            CatalogSkinIcon(photo: photo, texture: texture)
                .equatable()
                .frame(width: texture ? 78 : 47, height: texture ? 78 : 47)
                .clipShape(RoundedRectangle(cornerRadius: texture ? 13 : 12))
                .overlay {
                    RoundedRectangle(cornerRadius: texture ? 13 : 12)
                        .strokeBorder(Color(red: 0.26, green: 0.035, blue: 0.055), lineWidth: 1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                    .tracking(0.45)
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(category)
                    .font(.system(size: 10, weight: .black, design: .rounded))
                    .tracking(1.8)
                    .foregroundStyle(.red)
            }
            Spacer(minLength: 4)
            Image(systemName: active ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 27, weight: .medium))
                .foregroundStyle(active ? Color.red : Color(white: 0.21))
                .fixedSize()
        }
        .padding(.leading, 14)
        .padding(.trailing, 18)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: texture ? 112 : 81)
        .background(Color.black, in: RoundedRectangle(cornerRadius: 18))
        .contentShape(RoundedRectangle(cornerRadius: 18))
    }
}

// Decode texture thumbnails only once per revision, away from UI rendering.
private enum CatalogThumbnailCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let value = NSCache<NSString, UIImage>()
        value.countLimit = 80
        value.totalCostLimit = 18 * 1024 * 1024
        return value
    }()

    static func cached(_ key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    static func thumbnail(_ data: Data, key: String) -> UIImage? {
        if let image = cached(key) { return image }
        guard !Task.isCancelled,
              let source = CGImageSourceCreateWithData(data as CFData,
                  [kCGImageSourceShouldCache: false] as CFDictionary),
              let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true,
                  kCGImageSourceThumbnailMaxPixelSize: 276
              ] as CFDictionary) else { return nil }
        guard !Task.isCancelled else { return nil }
        let image = UIImage(cgImage: bitmap)
        cache.setObject(image, forKey: key as NSString, cost: bitmap.bytesPerRow * bitmap.height)
        return image
    }
}

private actor CatalogThumbnailDecoder {
    static let shared = CatalogThumbnailDecoder()

    func decode(_ data: Data, key: String) -> UIImage? {
        guard !Task.isCancelled else { return nil }
        return CatalogThumbnailCache.thumbnail(data, key: key)
    }
}

private struct CatalogSkinIcon: View, Equatable {
    let photo: RecursosOnlineSync.SkinPhoto?
    let texture: Bool
    @State private var loadedKey: String?
    @State private var thumbnail: UIImage?

    private var photoKey: String? {
        guard texture, let photo else { return nil }
        return photo.nome + "|" + photo.rev + "|" + String(photo.jpg.count)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.texture == rhs.texture && lhs.photoKey == rhs.photoKey
    }

    var body: some View {
        Group {
            if texture {
                Group {
                    if loadedKey == photoKey, let thumbnail {
                        Image(uiImage: thumbnail).resizable().scaledToFill()
                    } else {
                        Image("ExternalFileIcon")
                            .resizable()
                            .interpolation(.high)
                            .scaledToFill()
                            .frame(width: 78, height: 78)
                            .clipShape(RoundedRectangle(cornerRadius: 13))
                    }
                }
                .frame(width: 78, height: 78, alignment: .top)
                .clipShape(RoundedRectangle(cornerRadius: 13))
                .task(id: photoKey) {
                    guard let key = photoKey, let photo else {
                        loadedKey = nil
                        thumbnail = nil
                        return
                    }
                    if let cached = CatalogThumbnailCache.cached(key) {
                        thumbnail = cached
                        loadedKey = key
                        return
                    }
                    let image = await CatalogThumbnailDecoder.shared.decode(photo.jpg, key: key)
                    guard !Task.isCancelled else { return }
                    thumbnail = image
                    loadedKey = key
                }
                .onDisappear {
                    thumbnail = nil
                    loadedKey = nil
                }
            } else {
                Image("ExternalFileIcon")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: 47, height: 47)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
        .accessibilityHidden(true)

    }
}

// Shared indicator for login and file dashboard.
struct ExternalActiveUsersBadge: View {
    let count: String
    let identifier: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "key.fill")
                .font(.system(size: 12, weight: .bold))
                .rotationEffect(.degrees(-45))
                .foregroundStyle(Color(red: 0.24, green: 0.82, blue: 0.37))
                .accessibilityHidden(true)
            Text(count)
                .font(.system(size: 13, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.white)
            Text("ATIVOS")
                .font(.system(size: 10, weight: .bold))
                .tracking(0.7)
                .foregroundStyle(Color(white: 0.72))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 7)
        .frame(width: 108, height: 26)
        .background(Capsule().fill(Color(white: 0.105)))
        .overlay { Capsule().strokeBorder(Color(white: 0.22), lineWidth: 1) }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }
}


// MARK: - Integrated animated crimson forest visual theme

// Decorative, self-contained theme. It has no network, filesystem or device-access logic.
public struct ForestVisualTheme: View {
    public enum Screen: Equatable {
        case login
        case files
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let screen: Screen

    public init(screen: Screen = .login) {
        self.screen = screen
    }

    public var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                Color.black
                Image("ForestBackdrop")
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .clipped()

                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
                    let elapsed = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                    Canvas { context, canvas in
                        drawMoon(in: context, size: canvas, time: elapsed)
                        drawCanopy(in: context, size: canvas, time: elapsed)
                        drawFallingLeaves(in: context, size: canvas, time: elapsed)
                    }
                }

                // Keep the original screen controls readable, without adding opaque cards.
                LinearGradient(
                    colors: [Color.black.opacity(screen == .files ? 0.44 : 0.12),
                             Color.black.opacity(screen == .files ? 0.68 : 0.35),
                             Color.black.opacity(screen == .files ? 0.55 : 0.18)],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // Position relative to the original artwork after aspect-fill cropping.
    private func artworkPoint(_ x: CGFloat, _ y: CGFloat, in size: CGSize) -> CGPoint {
        let source = CGSize(width: 852, height: 1846)
        let scale = max(size.width / source.width, size.height / source.height)
        return CGPoint(x: (size.width - source.width * scale) * 0.5 + x * scale,
                       y: (size.height - source.height * scale) * 0.5 + y * scale)
    }

    private func drawMoon(in context: GraphicsContext, size: CGSize, time: Double) {
        let center = artworkPoint(670, 195, in: size)
        let radius = max(size.width / 852, size.height / 1846) * 110
        let intensity = 0.14 + 0.07 * sin(time * 1.3)
        let region = CGRect(x: center.x - radius * 1.6, y: center.y - radius * 1.6,
                            width: radius * 3.2, height: radius * 3.2)
        context.fill(Path(ellipseIn: region), with: .radialGradient(
            Gradient(colors: [.red.opacity(intensity), .red.opacity(intensity * 0.32), .clear]),
            center: center, startRadius: radius * 0.25, endRadius: radius * 1.6
        ))
    }

    private func leafPath(at p: CGPoint, length: CGFloat, width: CGFloat, angle: Double) -> Path {
        var leaf = Path()
        leaf.move(to: CGPoint(x: -length * 0.54, y: 0))
        leaf.addQuadCurve(to: CGPoint(x: length * 0.54, y: 0),
                          control: CGPoint(x: -length * 0.04, y: -width))
        leaf.addQuadCurve(to: CGPoint(x: -length * 0.54, y: 0),
                          control: CGPoint(x: length * 0.08, y: width))
        leaf.closeSubpath()
        let transform = CGAffineTransform(rotationAngle: CGFloat(angle))
            .concatenating(CGAffineTransform(translationX: p.x, y: p.y))
        return leaf.applying(transform)
    }

    // A small foreground canopy. Each branch pivots as one rigid shape:
    // no warping, stretching, or transformation of the background image.
    private func drawCanopy(in context: GraphicsContext, size: CGSize, time: Double) {
        let specs: [(CGPoint, CGFloat, CGFloat, Double)] = [
            (CGPoint(x: -size.width * 0.065, y: size.height * 0.19), size.width * 0.25, 1, 0.2),
            (CGPoint(x: size.width * 1.04, y: size.height * 0.36), size.width * 0.22, -1, 2.0),
            (CGPoint(x: -size.width * 0.04, y: size.height * 0.65), size.width * 0.23, 1, 4.1)
        ]
        for (anchor, length, direction, phase) in specs {
            var local = context
            local.translateBy(x: anchor.x, y: anchor.y)
            local.rotate(by: .radians(0.045 * sin(time * 1.65 + phase)))
            local.scaleBy(x: direction, y: 1)
            var twig = Path()
            twig.move(to: .zero)
            twig.addQuadCurve(to: CGPoint(x: length, y: -length * 0.23),
                              control: CGPoint(x: length * 0.46, y: length * 0.08))
            local.stroke(twig, with: .color(Color(red: 0.055, green: 0.018, blue: 0.014)),
                         style: StrokeStyle(lineWidth: max(1.2, length * 0.026), lineCap: .round))
            for index in 0..<9 {
                let t = CGFloat(index + 1) / 10
                let stem = CGPoint(x: length * t, y: length * (-0.23 * t * t + 0.06 * sin(t * .pi)))
                let side: CGFloat = index.isMultiple(of: 2) ? -1 : 1
                let tip = CGPoint(x: stem.x + length * 0.11, y: stem.y + side * length * (0.09 + 0.05 * t))
                var branch = Path()
                branch.move(to: stem)
                branch.addLine(to: tip)
                local.stroke(branch, with: .color(Color(red: 0.09, green: 0.021, blue: 0.018)),
                             lineWidth: max(0.6, length * 0.010))
                let red = 0.26 + 0.12 * Double(index % 3)
                let color = Color(red: red, green: 0.032, blue: 0.018).opacity(0.8)
                local.fill(leafPath(at: tip, length: length * 0.115, width: length * 0.04,
                                    angle: Double(side) * 0.75),
                           with: .color(color))
            }
        }
    }

    // Deterministic trajectories: no timer-driven state, no spawning allocations;
    // leaves descend continuously, drift sideways and rotate without changing shape.
    private func drawFallingLeaves(in context: GraphicsContext, size: CGSize, time: Double) {
        guard size.width > 0, size.height > 0 else { return }
        let count = screen == .files ? 13 : 24
        let unit = min(size.width, size.height)
        for index in 0..<count {
            let seed = Double(index + 1)
            let speed = 0.055 + 0.012 * Double(index % 5)
            let progress = (time * speed + seed * 0.61803398875).truncatingRemainder(dividingBy: 1)
            let y = (CGFloat(progress) * 1.18 - 0.09) * size.height
            let xBase = CGFloat((seed * 0.38196601125).truncatingRemainder(dividingBy: 1))
            let drift = CGFloat(sin(time * 1.05 + seed * 2.1)) * unit * 0.055
            let x = xBase * size.width + drift
            let length = unit * (0.016 + CGFloat(index % 4) * 0.005)
            let angle = time * (index.isMultiple(of: 2) ? 0.65 : -0.47) + seed
            let alpha = min(0.78, max(0, min(progress * 6, (1 - progress) * 6)))
            let color = Color(red: 0.65 + 0.07 * Double(index % 3),
                              green: 0.065, blue: 0.035).opacity(alpha)
            let shape = leafPath(at: CGPoint(x: x, y: y), length: length,
                                 width: length * 0.32, angle: angle)
            context.fill(shape, with: .color(color))
        }
    }
}

public struct ForestBrandTitle: View {
    public init() {}
    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("External")
                .font(.system(size: 34, weight: .heavy, design: .rounded))
                .tracking(-0.8)
                .foregroundStyle(LinearGradient(colors: [.white, Color(red: 0.94, green: 0.34, blue: 0.30)],
                                                startPoint: .top, endPoint: .bottom))
            Text("iOS")
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.84))
        }
        .shadow(color: .red.opacity(0.48), radius: 11)
        .accessibilityElement(children: .combine)
    }
}

public struct ForestGlassSurface: ViewModifier {
    var radius: CGFloat = 14

    public func body(content: Content) -> some View {
        content.background {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.black.opacity(0.53))
        }
        .overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
        }
    }
}

public extension View {
    func forestGlassSurface(radius: CGFloat = 14) -> some View {
        modifier(ForestGlassSurface(radius: radius))
    }
}

