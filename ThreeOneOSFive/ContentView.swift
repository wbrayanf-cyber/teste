import CryptoKit
import AVFoundation
import PhotosUI
import QuartzCore
import Foundation
import ImageIO
import SwiftUI
import UIKit

private let dashboardOutline = Color(white: 0.18)
let externalThinOutline = Color(white: 0.18)
private let dashboardSectionOutline = Color(red: 0.28, green: 0.012, blue: 0.025)
private let dashboardFileOutline = Color(red: 0.36, green: 0.018, blue: 0.026)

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

// Animação original em Core Animation, com a paleta vermelha atual.
// Substitui o componente visual anterior DashboardLEDBorder.

private struct DashboardLEDBorder: View {
    let active: Bool
    let animated: Bool
    @State private var visible = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(active ? Color(red: 0.48, green: 0.022, blue: 0.036) : dashboardFileOutline,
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
        gradient.locations = [0, 0.34, 0.42, 0.52, 0.62, 0.75, 0.845, 0.861, 0.87, 0.879, 0.91, 0.96, 1]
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
        let highlight = UIColor(red: active ? 0.96 : 0.84, green: 0.012, blue: 0.025, alpha: 1)
        let peak = UIColor(red: 1.0, green: 0.035, blue: 0.055, alpha: 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.colors = [
            base.cgColor, base.cgColor,
            highlight.withAlphaComponent(0.12).cgColor,
            highlight.withAlphaComponent(0.46).cgColor,
            highlight.withAlphaComponent(0.83).cgColor,
            highlight.cgColor,
            peak.cgColor, peak.cgColor,
            UIColor(red: 1, green: 0.86, blue: 0.87, alpha: 1).cgColor,
            peak.cgColor,
            highlight.withAlphaComponent(0.30).cgColor,
            base.cgColor, base.cgColor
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
    private let minimumCardHeight: CGFloat = 54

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
            .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(dashboardOutline.opacity(0.75), lineWidth: 0.65)
            }
            .accessibilityHidden(true)
    }

    // The actual device and license values are unchanged; only their layout changes.
    private func infoRow(_ icon: String, label: String, value: String,
                         tint: Color, color: Color = .white,
                         compactValue: Bool = false) -> some View {
        HStack(spacing: 6) {
            infoTile(icon, tint: tint, size: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(label.uppercased())
                    .font(.system(size: 9, weight: .heavy, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(Color(white: 0.82))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Text(value)
                    .font(.system(size: compactValue ? 10 : 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .lineLimit(compactValue ? 1 : 2)
                    .minimumScaleFactor(compactValue ? 0.68 : 0.74)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .shadow(color: Color.black.opacity(0.65), radius: 1, x: 0, y: 1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 54, maxHeight: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 11)
                .fill(Color.black.opacity(0.50))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 11)
                .strokeBorder(dashboardOutline, lineWidth: 0.9)
        }
        .overlay(alignment: .leading) {
            Capsule()
                .fill(tint)
                .frame(width: 2, height: 22)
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
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 18)
                .fill(Color.black.opacity(0.12))
        }
        .accessibilityIdentifier("dashboardStatusSection")
    }

    @State private var catalogRefreshPending = true

    @EnvironmentObject private var patchStore: PatchProjectStore
    @ObservedObject private var recursos = RecursosOnlineSync.shared
    @State private var showCommunityChat = false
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
        ("TEXTURA", "square.grid.2x2.fill", "Texturas"),
        ("HOLOGRAMA", "wand.and.stars", "Hologramas")
    ]

    var body: some View {
        // One vertical scroll surface, matching the reference recording:
        // the status, tabs and files all move together. No pinned section headers.
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 16) {
                deviceInfoList
                    .overlay {
                        RoundedRectangle(cornerRadius: 18)
                            .strokeBorder(dashboardSectionOutline, lineWidth: 0.9)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    .padding(.top, 43)

                catalogPanel
                    .overlay {
                        RoundedRectangle(cornerRadius: 18)
                            .strokeBorder(dashboardSectionOutline, lineWidth: 0.9)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    .accessibilityIdentifier("dashboardCatalogPanel")

                CommunityLinksButton().padding(.top, 3)
                if !recursos.erro.isEmpty { Text(recursos.erro).font(.caption).foregroundStyle(.red) }
                if !recursos.avisoMigracao.isEmpty { Text(recursos.avisoMigracao).font(.caption).foregroundStyle(Color(white: 0.72)) }
            }
            .animation(nil, value: selectedCategory)
            .padding(.horizontal, 16)
            .padding(.bottom, 76)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .accessibilityIdentifier("externalDashboardScroll")
        .overlay(alignment: .top) {
            // Float only the badge; no opaque full-width header.
            DashboardActiveUsersHeader()
                .padding(.horizontal, 16)
                .padding(.top, 5)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .bottomTrailing) {
            Button {
                showCommunityChat = true
            } label: {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 54, height: 54)
                    .background(Color.red, in: Circle())
                    .shadow(color: .black.opacity(0.25), radius: 5, y: 3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Chat da comunidade")
            .padding(.trailing, 16)
            .padding(.bottom, 16)
        }
        .background { Color.black.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true) }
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
        .fullScreenCover(isPresented: $showCommunityChat) { TeusChatView() }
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
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeading("CATEGORIAS", icon: "square.grid.2x2.fill")
                middleCategoryBar
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("dashboardTabsSection")

            VStack(alignment: .leading, spacing: 16) {
                categoryPanel
                BotaoAtualizar3105()
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 7)
            }
            .padding(.top, 8)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("dashboardFilesSection")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var middleCategoryBar: some View {
        VStack(spacing: 8) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 8) {
                    categoryButton(categories[row * 2])
                    categoryButton(categories[row * 2 + 1])
                }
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
            .padding(.horizontal, 12)
            if texture {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.red)
                        .padding(.top, 1)
                        .accessibilityHidden(true)
                    Text("Apenas ative e mantenha ativado. Se o pacote do personagem não estiver baixado, a textura não funcionará.")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 13))
                .overlay {
                    RoundedRectangle(cornerRadius: 13)
                        .strokeBorder(externalThinOutline, lineWidth: 0.9)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 12)
                .accessibilityIdentifier("textureInstructions")
            }
            if ["FF NORMAL", "FF MAX", "HOLOGRAMA"].contains(selectedCategory) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.red)
                        .padding(.top, 1)
                        .accessibilityHidden(true)
                    Text("Entre no jogo e aguarde até atingir 40%. Volte aqui e ative o patch desejado. Em seguida, retorne ao jogo e aguarde até chegar ao lobby. Quando chegar, volte aqui, desative o patch e retorne ao jogo.")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 13))
                .overlay {
                    RoundedRectangle(cornerRadius: 13)
                        .strokeBorder(externalThinOutline, lineWidth: 0.9)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 12)
                .accessibilityIdentifier("categoryInstructions")
            }
            if listedFiles.isEmpty && listedFilesByCategory[selectedCategory] == nil && (listLoading || !bundledImportPrepared || bundledImportInProgress || !bundledImportQueue.isEmpty) {
                ProgressView("Carregando arquivos…")
                    .tint(.red)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 36).padding(.horizontal, 12)
            } else if listedFiles.isEmpty {
                Text("Nenhum arquivo está disponível na aba \(selectedCategory).")
                    .foregroundStyle(Color(white: 0.72)).font(.system(size: 13))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(.vertical, 36).padding(.horizontal, 12)
            } else {
                LazyVStack(spacing: DashboardFileMetrics.rowSpacing) {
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
                .padding(.horizontal, DashboardFileMetrics.listHorizontalInset)
            }
        } else {
            Text("Nenhum arquivo nesta categoria.")
                .foregroundStyle(Color(white: 0.72)).font(.system(size: 15))
                .frame(maxWidth: .infinity).padding(.vertical, 36).padding(.horizontal, 12)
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
                    activationMessage = "Não foi possível desativar o arquivo: \(error.localizedDescription). O arquivo continuará marcado como ativo até que a restauração seja concluída."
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
            activationMessage = "Este arquivo ainda não está disponível na biblioteca."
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
                    activationMessage = "Não foi possível ativar o arquivo: \(error.localizedDescription)."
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
    @State private var keyboardVisible = false

    private let background = Color(red: 0.0, green: 0.0, blue: 0.0)
    private let panel = Color(red: 0.105, green: 0.105, blue: 0.105)
    private let suggestions: [(String, String, String)] = [
        ("folder", "Explorar arquivos", "Encontre arquivos e pastas"),
        ("square.grid.2x2", "Organizar projetos", "Acesse seus projetos"),
        ("paintpalette", "Personalizar", "Ajuste a interface"),
        ("questionmark.circle", "Ajuda e suporte", "Confira as opções de ajuda")
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            Group {
                if selectedTab == 0 { chatContent }
                else if selectedTab == 1 { exploreContent }
                else { libraryContent }
            }
            if !keyboardVisible || selectedTab != 0 {
                bottomBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.18), value: keyboardVisible)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardVisible = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardVisible = false }
        .onChange(of: selectedTab) { tab in if tab != 0 { inputFocused = false; keyboardVisible = false } }
        .onDisappear { inputFocused = false; keyboardVisible = false }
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
            if selectedTab != 0 {
                Text(selectedTab == 1 ? "Explorar" : "Biblioteca")
                    .font(.system(size: 17, weight: .semibold))
            }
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
                Text("Explore as opções disponíveis").font(.system(size: 24, weight: .semibold)).foregroundStyle(.white)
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
                    Text("As mensagens enviadas nesta sessão serão exibidas aqui.").font(.system(size: 14)).foregroundStyle(.white.opacity(0.55)).multilineTextAlignment(.center)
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
            TextField("Enviar mensagem", text: $draft, axis: .vertical)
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
        .overlay { RoundedRectangle(cornerRadius: 23, style: .continuous).strokeBorder(externalThinOutline, lineWidth: 0.9) }
    }

    private var bottomBar: some View {
        HStack(spacing: 16) {
            tabButton("Chat", icon: "house.fill", index: 0)
            tabButton("Explorar", icon: "explore-mark", index: 1)
            tabButton("Biblioteca", icon: "grid-mark", index: 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6).padding(.bottom, 4)
        .background(Color.black.ignoresSafeArea(edges: .bottom))
    }

    private func tabButton(_ title: String, icon: String, index: Int) -> some View {
        Button { withAnimation(.easeInOut(duration: 0.16)) { selectedTab = index }; inputFocused = false } label: {
            Group {
                if icon == "explore-mark" {
                    ExploreTabMark().stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                        .frame(width: 20, height: 20)
                } else if icon == "grid-mark" {
                    VStack(spacing: 3) {
                        ForEach(0..<2) { _ in
                            HStack(spacing: 3) {
                                ForEach(0..<2) { _ in Circle().strokeBorder(lineWidth: 1.7).frame(width: 7, height: 7) }
                            }
                        }
                    }
                } else {
                    Image(systemName: icon).font(.system(size: 19, weight: .semibold))
                }
            }
            .foregroundStyle(selectedTab == index ? Color.white : Color(white: 0.52))
            .frame(width: 62, height: 38)
            .background(selectedTab == index ? Color(white: 0.27) : Color.clear, in: Capsule())
            .frame(width: 62, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selectedTab == index ? .isSelected : [])
    }

    private struct ExploreTabMark: Shape {
        func path(in rect: CGRect) -> Path {
            let w = rect.width, h = rect.height
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x*w, y: y*h) }
            var path = Path()
            path.move(to: p(0.5, 0.09))
            path.addQuadCurve(to: p(0.76, 0.15), control: p(0.64, -0.01))
            path.addQuadCurve(to: p(0.91, 0.39), control: p(0.95, 0.17))
            path.addQuadCurve(to: p(0.91, 0.65), control: p(1.02, 0.53))
            path.addQuadCurve(to: p(0.68, 0.87), control: p(0.92, 0.86))
            path.addQuadCurve(to: p(0.39, 0.91), control: p(0.55, 1.02))
            path.addQuadCurve(to: p(0.15, 0.75), control: p(0.17, 0.96))
            path.addQuadCurve(to: p(0.09, 0.47), control: p(0.01, 0.64))
            path.addQuadCurve(to: p(0.23, 0.23), control: p(0.02, 0.27))
            path.addQuadCurve(to: p(0.5, 0.09), control: p(0.30, 0.03))
            path.closeSubpath()
            path.move(to: p(0.25, 0.48))
            path.addQuadCurve(to: p(0.43, 0.48), control: p(0.34, 0.35))
            path.move(to: p(0.57, 0.43))
            path.addQuadCurve(to: p(0.75, 0.43), control: p(0.66, 0.30))
            return path
        }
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
                chatError = "O endereço da IA é inválido."; return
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
                        chatError = "Falha no servidor da IA (HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0))."; return
                    }
                    let answer = try JSONDecoder().decode(AIResponse.self, from: data)
                    sentMessages.append(AIMessage(role: "assistant", content: answer.response))
                } catch {
                    if generation == current && !Task.isCancelled { chatError = "Não foi possível obter uma resposta. Verifique sua conexão." }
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
                erro = "O catálogo anterior foi mantido. Falha ao carregar os arquivos: " + falhas.joined(separator: ", ")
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
    private struct ResourceLink: Identifiable {
        let title: String
        let icon: String
        let destination: String
        var id: String { destination }
    }

    @State private var showing = false
    private let crimson = Color(red: 0.87, green: 0.035, blue: 0.105)
    private let youtubeRed = Color(red: 1, green: 0.12, blue: 0.16)
    private let whatsappGreen = Color(red: 0.15, green: 0.82, blue: 0.40)

    // Add the user's YouTube URLs here once supplied. An empty list never opens a fake link.
    private let tutorials: [ResourceLink] = []
    private let groups: [ResourceLink] = [
        ResourceLink(title: "Grupo de chat", icon: "person.3.fill", destination: "https://chat.whatsapp.com/GqofVhibOEC5xQOHjH9a17?s=cl&p=i&iam=2")
    ]

    var body: some View {
        Button { showing = true } label: {
            HStack(spacing: 9) {
                Image(systemName: "headphones").font(.system(size: 15, weight: .semibold))
                Text("Tutoriais e Grupos").font(.system(size: 14, weight: .semibold, design: .rounded))
                Spacer(minLength: 4)
                Image(systemName: "chevron.up").font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(LinearGradient(colors: [crimson.opacity(0.85), Color(red: 0.58, green: 0.01, blue: 0.06).opacity(0.85)],
                                       startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 11))
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(CategoryActionButtonStyle())
        .frame(maxWidth: .infinity, alignment: .center)
        .sheet(isPresented: $showing) {
            VStack(spacing: 12) {
                HStack {
                    Text("Tutoriais e Grupos")
                        .font(.system(.title3, design: .rounded).weight(.bold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button { showing = false } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(Color(white: 0.62))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Fechar")
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 12) {
                        if !tutorials.isEmpty {
                            resourceSection(title: "Tutoriais", icon: "play.rectangle.fill",
                                            platform: "YouTube", tint: youtubeRed, items: tutorials,
                                            emptyMessage: "Nenhum tutorial cadastrado.")
                        }
                        resourceSection(title: "Meus grupos", icon: "person.3.fill",
                                        platform: "WhatsApp", tint: whatsappGreen, items: groups,
                                        emptyMessage: "Nenhum grupo cadastrado.")
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color.black.ignoresSafeArea())
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .preferredColorScheme(.dark)
        }
    }

    private func resourceSection(title: String, icon: String, platform: String,
                                 tint: Color, items: [ResourceLink], emptyMessage: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(title, systemImage: icon)
                .font(.system(.subheadline, design: .rounded).weight(.bold))
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)

            if items.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 34, height: 34)
                        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                    Text(emptyMessage)
                        .font(.footnote)
                        .foregroundStyle(Color(white: 0.65))
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(white: 0.055), in: RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(externalThinOutline, lineWidth: 0.9)
                        .allowsHitTesting(false)
                }
            } else {
                ForEach(items) { item in
                    if let url = URL(string: item.destination),
                       url.scheme?.lowercased() == "https" {
                        Link(destination: url) {
                            HStack(spacing: 10) {
                                Image(systemName: item.icon)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(tint)
                                    .frame(width: 34, height: 34)
                                    .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                    Text(platform)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(Color(white: 0.60))
                                }
                                Spacer(minLength: 6)
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Color(white: 0.58))
                            }
                            .padding(9)
                            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                            .background(Color(white: 0.055), in: RoundedRectangle(cornerRadius: 12))
                            .overlay {
                                RoundedRectangle(cornerRadius: 12)
                                    .strokeBorder(externalThinOutline, lineWidth: 0.9)
                                    .allowsHitTesting(false)
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(externalThinOutline, lineWidth: 0.9)
                .allowsHitTesting(false)
        }
    }
}

// Shared file-row dimensions (points) for the card and its thumbnails.
private enum DashboardFileMetrics {
    static let regularIcon: CGFloat = 47
    // Give individual texture photos extra space without changing regular files.
    static let textureIcon: CGFloat = 76
    static let rowHeight: CGFloat = 80
    static let textureRowHeight: CGFloat = 104
    static let rowSpacing: CGFloat = 12
    // Original 12pt section padding + 6.5pt list inset.
    static let listHorizontalInset: CGFloat = 18.5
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
                .frame(width: texture ? DashboardFileMetrics.textureIcon : DashboardFileMetrics.regularIcon,
                       height: texture ? DashboardFileMetrics.textureIcon : DashboardFileMetrics.regularIcon)
                .clipShape(RoundedRectangle(cornerRadius: texture ? 13 : 12))
                .overlay {
                    if texture {
                        RoundedRectangle(cornerRadius: 13)
                            .strokeBorder(externalThinOutline, lineWidth: 0.9)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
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
        .frame(height: texture ? DashboardFileMetrics.textureRowHeight : DashboardFileMetrics.rowHeight)
        .background(Color.black.opacity(0.50), in: RoundedRectangle(cornerRadius: 18))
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
                            .frame(width: DashboardFileMetrics.textureIcon, height: DashboardFileMetrics.textureIcon)
                            .clipShape(RoundedRectangle(cornerRadius: 13))
                    }
                }
                .frame(width: DashboardFileMetrics.textureIcon, height: DashboardFileMetrics.textureIcon, alignment: .top)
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
                    .frame(width: DashboardFileMetrics.regularIcon, height: DashboardFileMetrics.regularIcon)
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
                .strokeBorder(externalThinOutline, lineWidth: 0.9)
        }
    }
}

public extension View {
    func forestGlassSurface(radius: CGFloat = 14) -> some View {
        modifier(ForestGlassSurface(radius: radius))
    }
}

// Chat UI — independent of the app's other tools.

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
            error = "Este prefixo de aviso é reservado à moderação."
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
    private var connectionDeadline: Task<Void, Never>?
    private var nextSocketAttempt = Date.distantPast
    private var socketRetryDelay: Double = 3
    private let connectionWarning = "Reconectando ao chat em tempo real…"
    private var initialHistoryError: String?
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
        guard !key.isEmpty, !device.isEmpty else { error = "Entre com uma chave válida antes de abrir o chat."; return }
        var sessionRetryDelay: UInt64 = 5
        while !Task.isCancelled && !stopped && generation == id {
            do {
                if token.isEmpty || expiry - Date().timeIntervalSince1970 * 1000 < 60000 {
                    disconnect(); try await authenticate()
                    sessionRetryDelay = 5
                    // Load the history independently of the socket handshake.
                    // A temporarily unavailable socket must not hide the chat.
                    if profile != nil {
                        do { try await refresh() }
                        catch is CancellationError { throw CancellationError() }
                        catch {
                            try checkCurrent(id)
                            initialHistoryError = error.localizedDescription
                            self.error = error.localizedDescription
                        }
                    }
                    try checkCurrent(id)
                    nextSocketAttempt = .distantPast
                    socketRetryDelay = 3
                }
                try checkCurrent(id)
                busy = false
                if profile != nil, socket == nil, Date() >= nextSocketAttempt { connect() }
                // This is a local retry/expiry check, not an HTTP polling loop.
                try await Task.sleep(nanoseconds: 3_000_000_000)
            } catch is CancellationError { return }
            catch {
                guard !Task.isCancelled, generation == id, !stopped else { return }
                self.error = error.localizedDescription; busy = false; disconnect(); token = ""; ready = false
                let delay = sessionRetryDelay
                sessionRetryDelay = min(sessionRetryDelay * 2, 60)
                do { try await Task.sleep(nanoseconds: delay * 1_000_000_000) } catch { return }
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
                if let initialHistoryError, error == initialHistoryError { error = "" }
                initialHistoryError = nil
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
            if socket == nil {
                nextSocketAttempt = .distantPast
                connect()
            }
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
        guard data.count <= 135000 else { error = "O áudio é muito grande. Grave uma mensagem mais curta."; return false }
        return await sendPayload(["kind":"audio", "audio":data.base64EncodedString(), "duration":String(duration)])
    }
    func sendPhoto(_ data: Data) async -> Bool {
        guard data.count <= 240000 else { error = "A foto é muito grande."; return false }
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
            error = "Reconectando ao chat. Tente enviar a mensagem novamente em instantes."; return false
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
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let ws = URLSession.shared.webSocketTask(with: req)
        socket = ws
        ws.resume()

        // The chat Worker broadcasts "changed" immediately upon acceptance.
        // Do not block the receive loop on a separate ping/pong exchange.
        connectionDeadline = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 15_000_000_000) }
            catch { return }
            guard let self, self.socket === ws, !self.connected, !self.stopped else { return }
            self.socketFailed(ws)
        }
        listener = Task { [weak self] in
            do {
                while !Task.isCancelled {
                    _ = try await ws.receive()
                    guard let self, self.socket === ws, !self.stopped, !Task.isCancelled else { return }
                    self.connectionDeadline?.cancel()
                    self.connectionDeadline = nil
                    self.connected = true
                    self.socketRetryDelay = 3
                    if self.error == self.connectionWarning { self.error = "" }
                    // Refresh on the initial event and later notifications.
                    // A transient history error reconnects to recover missed events.
                    try await self.refresh()
                }
            } catch {
                guard let self, self.socket === ws, !self.stopped, !Task.isCancelled else { return }
                self.socketFailed(ws)
            }
        }
    }
    private func socketFailed(_ ws: URLSessionWebSocketTask) {
        guard socket === ws, !stopped else { return }
        disconnect()
        nextSocketAttempt = Date().addingTimeInterval(socketRetryDelay)
        socketRetryDelay = min(socketRetryDelay * 2, 60)
        if error.isEmpty { error = connectionWarning }
    }
    private func disconnect() {
        connectionDeadline?.cancel(); connectionDeadline = nil
        let task = listener; listener = nil
        let ws = socket; socket = nil; connected = false
        task?.cancel()
        ws?.cancel(with: .goingAway, reason: nil)
    }
    func stop() {
        generation = UUID(); stopped = true; disconnect()
        nextSocketAttempt = .distantPast; socketRetryDelay = 3; initialHistoryError = nil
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
        guard granted else { error = "Permita o acesso ao microfone nos Ajustes do iPhone."; return }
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
        if let file { if let bytes = try? Data(contentsOf:file), !bytes.isEmpty, bytes.count <= 135000 { draft = bytes; duration = elapsed } else { error = "Não foi possível salvar o áudio. Grave a mensagem novamente." }; try? FileManager.default.removeItem(at:file) }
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
                guard p.play() else { throw TCError(message:"Não foi possível reproduzir o áudio.") }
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
    @Environment(\.dynamicTypeSize) private var adminDynamicType
    @AppStorage("license.savedKey") private var savedKey = ""
    @StateObject private var model = TCModel()
    @StateObject private var voice = TCVoice()
    @Environment(\.scenePhase) private var scenePhase
    @State private var draft = ""
    @State private var name = ""
    @State private var showProfile = false
    @State private var showGroupInfo = false
    @State private var groupMessageSearch = ""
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
        .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(externalThinOutline,lineWidth:0.9)).overlay(alignment:.leading) { Capsule().fill(Color.gray).frame(width:3) }
    }

    private func timeLabel(_ m:TCMessage) -> some View {
                HStack(spacing:4) {
                    Text(Date(timeIntervalSince1970:m.created/1000),style:.time)
                    if m.mine { Image(systemName:"checkmark").accessibilityLabel("Enviada") }
                }.font(.caption2).monospacedDigit().foregroundStyle(Color.white.opacity(0.70))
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
            Button { showGroupInfo = true } label: {
                HStack(spacing:8) {
                    Image("ChatGroupBrand").resizable().scaledToFill().frame(width:38,height:38)
                        .clipShape(Circle()).padding(2).overlay(Circle().stroke(externalThinOutline,lineWidth:1.5))
                    VStack(alignment:.leading,spacing:3) {
                        Text("Comunidade TEUS7X").font(.system(size:17,weight:.bold,design:.rounded)).lineLimit(1).minimumScaleFactor(0.75)
                        HStack(spacing:5) {
                            Circle().fill(model.connected ? Color.green : Color.orange).frame(width:7,height:7)
                            Text(model.connected ? "\(model.online) online" : "Conectando…")
                                .font(.caption).foregroundStyle(ink.opacity(0.7)).lineLimit(1)
                        }
                    }
                    Image(systemName:"chevron.right").font(.system(size:11,weight:.bold)).foregroundStyle(ink.opacity(0.45))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Informações da Comunidade TEUS7X")
            Spacer(minLength:0)
            Menu {
                Button { useLight.toggle() } label: {
                    Label(useLight ? "Tema escuro":"Tema claro",systemImage:useLight ? "moon.fill":"sun.max.fill")
                }
            } label: {
                Image(systemName:"ellipsis").font(.headline).frame(width:38,height:44)
            }.accessibilityLabel("Opções do chat")
            Button { name = model.profile?.name ?? ""; avatarDraft = nil; avatarSelection = nil; showProfile = true } label: {
                avatarView(model.profile?.avatar, name:model.profile?.name ?? "", color:accent, size:34).frame(width:44,height:44)
            }.accessibilityLabel("Meu perfil")
        }
        .foregroundStyle(ink).padding(.horizontal,12).padding(.vertical,9)
        .background(useLight ? Color.white : Color(white:0.035))
    }

    private var conversation: some View {
        let messages = model.messages
        return ScrollView {
            LazyVStack(spacing:10) {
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
        .background(Color.clear)
    }

    var body: some View {
        VStack(spacing:0) {
            header
            if !model.pin.isEmpty {
                HStack(spacing:12) {
                    Image(systemName:"pin.fill").foregroundStyle(Color.white).frame(width:34,height:34).background(Color(white:0.12),in:Circle())
                    VStack(alignment:.leading,spacing:3) {
                        Text("AVISO FIXADO").font(.system(size:10,weight:.bold)).tracking(1.1).foregroundStyle(Color.white)
                        Text(model.pin).font(.subheadline).foregroundStyle(Color.white).frame(maxWidth:.infinity,alignment:.leading)
                    }
                }.padding(12).background(Color.black,in:RoundedRectangle(cornerRadius:16)).overlay(RoundedRectangle(cornerRadius:16).strokeBorder(externalThinOutline,lineWidth:0.9)).padding(.horizontal,12).padding(.top,8)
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
                            TextField(replyTarget == nil ? "Enviar mensagem" : "Sua resposta",text:$draft,axis:.vertical).focused($composing).lineLimit(1...4)
                                .font(.body).foregroundStyle(ink).padding(.leading,15).padding(.vertical,10)
                            Button { composing = false; showEmoji.toggle(); showStickers = false } label: {
                                Image(systemName:showEmoji ? "xmark.circle":"face.smiling").font(.system(size:22)).frame(width:44,height:44)
                                    .foregroundStyle(showEmoji ? accent : ink.opacity(0.65))
                            }.accessibilityLabel("Emojis")
                        }.background(bubble,in:RoundedRectangle(cornerRadius:22,style:.continuous))
                         .overlay(RoundedRectangle(cornerRadius:22,style:.continuous).strokeBorder(externalThinOutline,lineWidth:0.9))
                        if replyTarget == nil && draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                            Button { showEmoji = false; showStickers = false; Task { await voice.begin() } } label: { Image(systemName:"mic.fill").font(.system(size:20,weight:.semibold)).foregroundStyle(.white).frame(width:46,height:46).background(ruby,in:Circle()).shadow(color:accent.opacity(0.22),radius:6,y:3) }.disabled(voice.permissionPending || model.sending).accessibilityLabel("Gravar áudio")
                        } else {
                            Button { sendReply() } label: { Image(systemName:"paperplane.fill").font(.system(size:20,weight:.semibold)).foregroundStyle(.white).frame(width:46,height:46).background(ruby,in:Circle()).shadow(color:accent.opacity(0.22),radius:6,y:3) }.disabled(model.sending || draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty).accessibilityLabel("Enviar mensagem")
                        }
                    }.padding(.horizontal,12).padding(.vertical,10).background(canvas)
                }
            }
            }
        }
        .background {
            ZStack {
                Color.black.ignoresSafeArea()
                // Preserve the existing light-theme option and readable dark text.
                if useLight {
                    Color.white.opacity(0.76).ignoresSafeArea()
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .preferredColorScheme(useLight ? .light:.dark)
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
            .sheet(isPresented:$showGroupInfo) {
                NavigationStack {
                    ScrollView {
                        VStack(spacing:16) {
                            VStack(spacing:10) {
                                Image("ChatGroupBrand").resizable().scaledToFill()
                                    .frame(width:88,height:88).clipShape(Circle())
                                    .overlay(Circle().stroke(externalThinOutline,lineWidth:2))
                                    .shadow(color:accent.opacity(0.25),radius:14)
                                Text("Comunidade TEUS7X")
                                    .font(.system(size:22,weight:.bold,design:.rounded))
                                    .foregroundStyle(ink)
                                Text("Grupo oficial de conversa")
                                    .font(.subheadline).foregroundStyle(ink.opacity(0.62))
                                HStack(spacing:7) {
                                    Circle().fill(model.connected ? Color.green : Color.orange).frame(width:8,height:8)
                                    Text(model.connected ? "\(model.online) pessoas online" : "Conectando ao grupo…")
                                        .font(.caption.weight(.medium)).foregroundStyle(ink.opacity(0.72))
                                }.padding(.horizontal,12).padding(.vertical,7)
                                    .background(bubble,in:Capsule())
                            }
                            .frame(maxWidth:.infinity).padding(.vertical,18)
                            .background(bubble,in:RoundedRectangle(cornerRadius:20))

                            if model.isAdmin {
                                adminPanelEntry
                            }

                            VStack(alignment:.leading,spacing:10) {
                                Label("Pesquisar mensagens",systemImage:"magnifyingglass")
                                    .font(.headline).foregroundStyle(ink)
                                TextField("Digite para pesquisar no histórico de mensagens",text:$groupMessageSearch)
                                    .textFieldStyle(.roundedBorder)
                                if !groupMessageSearch.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                                    let query = groupMessageSearch.trimmingCharacters(in:.whitespacesAndNewlines)
                                    let matches = model.messages.filter {
                                        $0.body.localizedCaseInsensitiveContains(query) ||
                                        $0.name.localizedCaseInsensitiveContains(query)
                                    }
                                    if matches.isEmpty {
                                        Text("Nenhuma mensagem encontrada.")
                                            .font(.caption).foregroundStyle(ink.opacity(0.6))
                                    } else {
                                        ForEach(matches.suffix(12)) { message in
                                            VStack(alignment:.leading,spacing:3) {
                                                Text(message.name).font(.caption.bold()).foregroundStyle(accent)
                                                Text(quotedText(message)).font(.subheadline).foregroundStyle(ink).lineLimit(3)
                                                Text(Date(timeIntervalSince1970:message.created/1000),style:.time)
                                                    .font(.caption2).foregroundStyle(ink.opacity(0.55))
                                            }
                                            .frame(maxWidth:.infinity,alignment:.leading)
                                            .padding(10).background(bubble,in:RoundedRectangle(cornerRadius:12))
                                        }
                                    }
                                }
                            }
                            .padding(14).background(bubble.opacity(0.72),in:RoundedRectangle(cornerRadius:18))

                            HStack(spacing:12) {
                                Image(systemName:"photo.on.rectangle.angled")
                                    .font(.title2).foregroundStyle(accent)
                                    .frame(width:42,height:42).background(accent.opacity(0.12),in:Circle())
                                VStack(alignment:.leading,spacing:3) {
                                    Text("Mídias compartilhadas").font(.subheadline.bold()).foregroundStyle(ink)
                                    let mediaCount = model.messages.filter {
                                        $0.kind == "photo" || $0.kind == "sticker" || $0.kind == "audio"
                                    }.count
                                    Text("\(mediaCount) itens no histórico carregado")
                                        .font(.caption).foregroundStyle(ink.opacity(0.62))
                                }
                                Spacer()
                            }.padding(14).background(bubble,in:RoundedRectangle(cornerRadius:16))

                            HStack(spacing:12) {
                                Image(systemName:"person.2.fill")
                                    .font(.title2).foregroundStyle(accent)
                                    .frame(width:42,height:42).background(accent.opacity(0.12),in:Circle())
                                VStack(alignment:.leading,spacing:3) {
                                    Text("Participantes").font(.subheadline.bold()).foregroundStyle(ink)
                                    Text("\(model.online) online agora")
                                        .font(.caption).foregroundStyle(ink.opacity(0.62))
                                }
                                Spacer()
                            }.padding(14).background(bubble,in:RoundedRectangle(cornerRadius:16))



                            Text("As informações de presença e mídias refletem os dados disponibilizados pelo chat nesta sessão.")
                                .font(.caption2).foregroundStyle(ink.opacity(0.5))
                                .frame(maxWidth:.infinity,alignment:.leading)
                        }.padding(16)
                    }
                    .background(canvas.ignoresSafeArea())
                    .toolbarBackground(canvas, for: .navigationBar)
                    .toolbarBackground(.visible, for: .navigationBar)
                    .navigationTitle("Informações do grupo")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement:.confirmationAction) {
                            Button("Concluir") { showGroupInfo = false }.foregroundStyle(accent)
                        }
                    }
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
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
    // MARK: - Group administration (presentation only)

    private var adminPanelEntry: some View {
        NavigationLink {
            adminPanel
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 44, height: 44)
                    .background(accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Administração do grupo")
                        .font(.headline)
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(model.chatClosed ? "Chat fechado para clientes" : "Chat aberto para clientes")
                        .font(.caption)
                        .foregroundStyle(ink.opacity(0.65))
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ink.opacity(0.45))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(bubble, in: RoundedRectangle(cornerRadius: 16))
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("chat.admin.openPanel")
    }

    private var adminPanel: some View {
        ScrollView {
            if model.isAdmin {
                VStack(alignment: .leading, spacing: 10) {
                    if model.sending {
                        HStack(spacing: 9) {
                            ProgressView().tint(accent)
                            Text("Salvando alterações…").font(.subheadline)
                        }
                        .foregroundStyle(ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel("Salvando alterações")
                    }
                    if !model.error.isEmpty {
                        Text(model.error)
                            .font(.subheadline)
                            .foregroundStyle(accent)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    adminSection("Permissões do chat", icon: "lock.shield") {
                        HStack(spacing: 7) {
                            Circle()
                                .fill(model.chatClosed ? Color.red : Color.green)
                                .frame(width: 8, height: 8)
                                .accessibilityHidden(true)
                            Text(model.chatClosed ? "Fechado para clientes" : "Aberto para clientes")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ink)
                            Spacer(minLength: 0)
                        }
                        adminActionButton(model.chatClosed ? "Reabrir chat" : "Fechar chat para clientes",
                                          icon: model.chatClosed ? "lock.open.fill" : "lock.fill",
                                          tint: model.chatClosed ? .green : accent) {
                            Task { await model.updateNotice(model.pin, closed: !model.chatClosed) }
                        }
                        .accessibilityIdentifier("chat.admin.toggleChat")
                    }

                    adminSection("Aviso fixado", icon: "pin.fill") {
                        adminTextField("Escrever aviso", text: $adminPin)
                        adminActionPair {
                            adminActionButton("Fixar aviso", icon: "pin.fill", primary: true) {
                                Task { await model.updateNotice(adminPin, closed: model.chatClosed) }
                            }
                            .accessibilityIdentifier("chat.admin.pin")
                            adminActionButton("Remover aviso", icon: "pin.slash", tint: ink) {
                                Task { if await model.updateNotice("", closed: model.chatClosed) { adminPin = "" } }
                            }
                            .accessibilityIdentifier("chat.admin.unpin")
                        }
                    }

                    adminSection("Mensagem oficial", icon: "megaphone.fill") {
                        adminTextField("Mensagem do ADMIN", text: $adminNotice)
                        adminActionButton("Enviar como ADMIN", icon: "paperplane.fill", primary: true,
                                          enabled: !adminNotice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                            Task { if await model.adminAction("send", ["text": adminNotice]) { adminNotice = "" } }
                        }
                        .accessibilityIdentifier("chat.admin.sendOfficial")
                    }

                    adminSection("Moderação de usuários", icon: "person.2.fill") {
                        adminActionButton("Atualizar usuários", icon: "arrow.clockwise", tint: ink) {
                            Task { await model.loadAdminUsers() }
                        }
                        .accessibilityIdentifier("chat.admin.refreshUsers")
                        if model.adminUsers.isEmpty {
                            Text("Nenhum usuário listado.")
                                .font(.caption)
                                .foregroundStyle(ink.opacity(0.65))
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, 6)
                        } else {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(model.adminUsers) { user in
                                    Rectangle().fill(externalThinOutline).frame(height: 0.9)
                                    adminUserRow(user)
                                        .padding(.vertical, 8)
                                }
                            }
                        }
                    }

                    adminSection("Histórico do chat", icon: "trash") {
                        adminActionButton("Limpar chat", icon: "trash.fill", tint: accent, role: .destructive) {
                            confirmClear = true
                        }
                        .accessibilityIdentifier("chat.admin.clearHistory")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            } else {
                Text("Acesso exclusivo para administradores.")
                    .font(.subheadline)
                    .foregroundStyle(ink.opacity(0.65))
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(24)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .background(canvas.ignoresSafeArea())
        .toolbarBackground(canvas, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .navigationTitle("Administração")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard model.isAdmin else { return }
            adminPin = model.pin
            await model.loadAdminUsers()
        }
        .alert("Limpar todas as mensagens?", isPresented: $confirmClear) {
            Button("Cancelar", role: .cancel) {}
            Button("Limpar", role: .destructive) {
                Task { await model.adminAction("clear", ["confirm": "LIMPAR"]) }
            }
        } message: {
            Text("Esta ação apagará o histórico e as mídias de todos os participantes. Os perfis e o aviso fixado serão preservados.")
        }
    }

    private func adminSection<SectionContent: View>(_ title: String, icon: String,
                                                    @ViewBuilder content: () -> SectionContent) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(ink.opacity(0.76))
                .accessibilityAddTraits(.isHeader)
            content()
            Rectangle().fill(externalThinOutline).frame(height: 0.9)
                .padding(.top, 4)
        }
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(canvas)
    }

    private func adminActionPair<PairContent: View>(@ViewBuilder content: () -> PairContent) -> some View {
        let layout = adminDynamicType.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout { content() }
    }

    private func adminTextField(_ title: String, text: Binding<String>) -> some View {
        TextField(title, text: text, prompt: Text(title).foregroundColor(ink.opacity(0.55)), axis: .vertical)
            .font(.subheadline)
            .foregroundStyle(ink)
            .lineLimit(1...4)
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(canvas, in: RoundedRectangle(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(externalThinOutline, lineWidth: 0.9).allowsHitTesting(false) }
            .disabled(model.sending)
    }

    private func adminActionButton(_ title: String, icon: String, tint: Color? = nil,
                                   primary: Bool = false, enabled: Bool = true,
                                   role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        let color = tint ?? accent
        let active = enabled && !model.sending
        return Button(role: role, action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(primary ? ink : color)
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(canvas, in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(externalThinOutline, lineWidth: 0.9)
                    .allowsHitTesting(false)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .disabled(!active)
        .opacity(active ? 1 : 0.60)
    }

    private func adminUserRow(_ user: TCAdminUser) -> some View {
        let banned = user.banned == 1
        let muted = user.muted_until > Date().timeIntervalSince1970 * 1000
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                avatarView(nil, name: user.name, color: accent, size: 30)
                VStack(alignment: .leading, spacing: 4) {
                    Text(user.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(banned ? "Banido" : muted ? "Silenciado" : "Liberado")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(banned ? accent : muted ? Color.orange : Color.green)
                }
                Spacer(minLength: 0)
            }
            adminActionPair {
                adminActionButton(banned ? "Desbanir" : "Banir",
                                  icon: banned ? "person.crop.circle.badge.checkmark" : "person.crop.circle.badge.minus",
                                  tint: banned ? .green : accent,
                                  role: banned ? nil : .destructive) {
                    Task { await model.adminAction("moderate", ["id": user.id, "action": user.banned == 1 ? "unban" : "ban"]) }
                }
                adminActionButton(muted ? "Reativar" : "Silenciar 1h",
                                  icon: muted ? "speaker.wave.2.fill" : "speaker.slash.fill",
                                  tint: muted ? .green : .orange) {
                    Task { await model.adminAction("moderate", ["id": user.id, "action": user.muted_until > Date().timeIntervalSince1970 * 1000 ? "unmute" : "mute"]) }
                }
            }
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
            .padding(.horizontal,12).padding(.vertical,9)
            .background {
                let shape = RoundedRectangle(cornerRadius:17,style:.continuous)
                if m.mine {
                    shape.fill(Color(red:0.035,green:0.29,blue:0.19))
                } else if highlightAdmin {
                    shape.fill(ruby)
                } else {
                    shape.fill(Color(white:0.135)).overlay(shape.strokeBorder(externalThinOutline,lineWidth:0.9))
                }

            }
            .shadow(color:Color.black.opacity(0.08),radius:4,y:2)
            .frame(maxWidth:310,alignment:m.mine ? .trailing:.leading)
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


