import SwiftUI
import UIKit

struct RoyalDashboardView: View {
    @Environment(\.licenseExpiry) private var licenseExpiry
    @EnvironmentObject private var store: PatchProjectStore
    @State private var selectedCategory = "FF NORMAL"
    @State private var workingIDs = Set<UUID>()
    @State private var actionError: String?
    @State private var actionSuccess: String?

    private let red = Color(red: 1, green: 0, blue: 0)
    private let panel = Color.clear
    private let outline = Color(red: 0.26, green: 0.035, blue: 0.055)
    private let background = Color.black
    private let categories: [(String, String)] = [("FF NORMAL", "crown.fill"), ("FF MAX", "crown.fill"), ("HOLOGRAMA", "eye.fill"), ("TEXTURA", "gearshape.fill")]

    private func font(_ size: CGFloat) -> Font { .system(size: size, weight: .bold, design: .rounded) }

    private func displayName(_ item: PatchLibraryItem) -> String {
        let original = item.project?.name ?? item.packageURL.deletingPathExtension().lastPathComponent
        return original
            .replacingOccurrences(of: "PESCOC╠ºO", with: "PESCOÇO")
            .replacingOccurrences(of: "PESCOÇO", with: "PESCOÇO")
            .replacingOccurrences(of: #"(?i)[ _/-]*(FFTH|FFMAX)$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var listedFiles: [PatchLibraryItem] {
        var seen = Set<String>()
        return store.items.filter { item in
            // A categoria original está no nome do arquivo .3105; o nome interno
            // do projeto pode não conter FFMAX após a importação.
            let filename = item.packageURL.deletingPathExtension().lastPathComponent.uppercased()
            let projectName = (item.project?.name ?? "").uppercased()
            let isMax = filename.contains("FFMAX") || filename.contains("FF MAX")
                || projectName.contains("FFMAX") || projectName.contains("FF MAX")
            let isAP = filename.hasPrefix("AP ") || projectName.hasPrefix("AP ")
            let category = isMax ? "FF MAX" : isAP ? "AP" : "FF NORMAL"
            let key = displayName(item).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
                .replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)
            return category == selectedCategory && seen.insert(key).inserted
        }.sorted { displayName($0).localizedStandardCompare(displayName($1)) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                background.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 22) {
                        statusPanel
                        categoryPanel
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 20)
                    .padding(.bottom, 28)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .patchStorePresentation(store)
            .alert(actionSuccess != nil ? "FEITO" : "Arquivo", isPresented: Binding(
                get: { actionError != nil || actionSuccess != nil },
                set: { if !$0 { actionError = nil; actionSuccess = nil } }
            )) {
                Button("OK", role: .cancel) { actionError = nil; actionSuccess = nil }
            } message: {
                Text(actionSuccess ?? actionError ?? "")
            }
        }
        .preferredColorScheme(.dark)
    }

    private func heading(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(red)
                .frame(width: 55, height: 55)
                .background(red.opacity(0.12), in: RoundedRectangle(cornerRadius: 17))
                .overlay(RoundedRectangle(cornerRadius: 17).stroke(outline))
            Text(title).font(font(18)).tracking(2).foregroundStyle(.white)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            Circle().fill(red).frame(width: 8, height: 8)
        }
    }

    private var deviceModelName: String {
        var info = utsname()
        uname(&info)
        let identifier = withUnsafeBytes(of: &info.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        let models: [String: String] = [
            "iPhone10,1": "iPhone 8", "iPhone10,4": "iPhone 8",
            "iPhone10,2": "iPhone 8 Plus", "iPhone10,5": "iPhone 8 Plus",
            "iPhone10,3": "iPhone X", "iPhone10,6": "iPhone X",
            "iPhone11,2": "iPhone XS", "iPhone11,4": "iPhone XS Max", "iPhone11,6": "iPhone XS Max", "iPhone11,8": "iPhone XR",
            "iPhone12,1": "iPhone 11", "iPhone12,3": "iPhone 11 Pro", "iPhone12,5": "iPhone 11 Pro Max", "iPhone12,8": "iPhone SE (2ª geração)",
            "iPhone13,1": "iPhone 12 mini", "iPhone13,2": "iPhone 12", "iPhone13,3": "iPhone 12 Pro", "iPhone13,4": "iPhone 12 Pro Max",
            "iPhone14,2": "iPhone 13 Pro", "iPhone14,3": "iPhone 13 Pro Max", "iPhone14,4": "iPhone 13 mini", "iPhone14,5": "iPhone 13", "iPhone14,6": "iPhone SE (3ª geração)",
            "iPhone14,7": "iPhone 14", "iPhone14,8": "iPhone 14 Plus",
            "iPhone15,2": "iPhone 14 Pro", "iPhone15,3": "iPhone 14 Pro Max", "iPhone15,4": "iPhone 15", "iPhone15,5": "iPhone 15 Plus",
            "iPhone16,1": "iPhone 15 Pro", "iPhone16,2": "iPhone 15 Pro Max",
            "iPhone17,1": "iPhone 16 Pro", "iPhone17,2": "iPhone 16 Pro Max", "iPhone17,3": "iPhone 16", "iPhone17,4": "iPhone 16 Plus", "iPhone17,5": "iPhone 16e",
            "iPhone18,1": "iPhone 17 Pro", "iPhone18,2": "iPhone 17 Pro Max", "iPhone18,3": "iPhone 17", "iPhone18,4": "iPhone Air"
        ]
        if identifier == "x86_64" || identifier == "arm64" { return "Simulador iOS" }
        return models[identifier] ?? identifier
    }

    private var statusPanel: some View {
        VStack(spacing: 18) {
            HStack {
                Text("STATUS DO DISPOSITIVO").font(font(17)).tracking(2)
                Spacer()
                Circle().fill(red).frame(width: 9, height: 9)
            }
            statusRow("iphone.gen3", "Modelo", deviceModelName, red)
            statusRow("checkmark.seal.fill", "Suporte", "SUPORTADO", .green)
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
                    Button { selectedCategory = item.0 } label: {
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
            if selectedCategory == "HOLOGRAMA" || selectedCategory == "TEXTURA" {
                Text("Nenhum patch nesta categoria.").font(font(12))
                    .foregroundStyle(.gray).frame(maxWidth: .infinity).padding(.vertical, 20)
            } else if listedFiles.isEmpty {
                Text("Nenhum arquivo .3106 disponível para \(selectedCategory).")
                    .font(font(12)).foregroundStyle(.gray)
                    .frame(maxWidth: .infinity).padding(.vertical, 20)
            } else {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(listedFiles) { item in
                        Button { toggleFile(item) } label: {
                            HStack(spacing: 14) {
                                Image("HSCardIcon")
                                    .resizable().scaledToFit().padding(2)
                                    .frame(width: 47, height: 47)
                                    .background(Color.black,
                                                in: RoundedRectangle(cornerRadius: 11))
                                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(outline))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(displayName(item)).font(.system(size: 14, weight: .black, design: .rounded)).tracking(0.3).foregroundStyle(.white)
                                        .lineLimit(3).multilineTextAlignment(.leading)
                                    Text(selectedCategory).font(.system(size: 9, weight: .heavy, design: .rounded)).tracking(2).foregroundStyle(red)
                                }
                                Spacer(minLength: 4)
                                if workingIDs.contains(item.id) {
                                    ProgressView().tint(red)
                                } else {
                                    Image(systemName: isFileActive(item) ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 27, weight: .medium))
                                        .foregroundStyle(isFileActive(item) ? red : .gray.opacity(0.6))
                                }
                            }
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: 82)
                            .background(.black, in: RoundedRectangle(cornerRadius: 20))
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
                        }.buttonStyle(.plain)
                        .disabled(workingIDs.contains(item.id))
                    }
                }
            }
        }
        .padding(20)
        .background(panel, in: RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).stroke(outline, lineWidth: 1.2))
    }

    private func isFileActive(_ item: PatchLibraryItem) -> Bool {
        DevicePatchService.latestReceipt(projectID: item.id) != nil
    }

    private func toggleFile(_ item: PatchLibraryItem) {
        guard !workingIDs.contains(item.id) else { return }
        if item.isLocked {
            store.requestUnlock(for: item)
            return
        }
        workingIDs.insert(item.id)
        let activeReceipt = DevicePatchService.latestReceipt(projectID: item.id)
        Task.detached(priority: .userInitiated) {
            do {
                if let receipt = activeReceipt {
                    try DevicePatchService.restore(receipt: receipt, allowChangedTargets: false)
                } else {
                    guard let baseProject = item.project else {
                        throw NSError(domain: "Injetor", code: 1, userInfo: [NSLocalizedDescriptionKey: "Arquivo indisponível."])
                    }
                    let project = item.summary.schemaVersion >= 2 && item.canInspectContents
                        ? try PatchProjectLibrary.synchronizeWorkspace(item: item)
                        : baseProject
                    _ = try DevicePatchService.apply(project: project)
                }
                await MainActor.run {
                    workingIDs.remove(item.id)
                    store.reload()
                    actionSuccess = activeReceipt == nil ? "ARQUIVO ATIVADO COM SUCESSO" : "ARQUIVO DESATIVADO COM SUCESSO"
                }
            } catch {
                await MainActor.run {
                    workingIDs.remove(item.id)
                    actionError = error.localizedDescription
                }
            }
        }
    }

    private var launchPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            heading("arrow.up.right.square.fill", "LAUNCH GAME")
            HStack(spacing: 12) {
                launchButton("FF NORMAL", scheme: "freefire://")
                launchButton("FF MAX", scheme: "freefiremax://")
            }
        }
        .padding(20)
        .background(panel, in: RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).stroke(outline, lineWidth: 1.2))
    }

    private func launchButton(_ title: String, scheme: String) -> some View {
        Button {
            guard let url = URL(string: scheme) else { return }
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        } label: {
            Label(title, systemImage: "play.fill")
                .font(font(14)).foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 58)
                .background(red.opacity(0.07), in: RoundedRectangle(cornerRadius: 17))
                .overlay(RoundedRectangle(cornerRadius: 17).stroke(outline, lineWidth: 1.3))
        }.buttonStyle(.plain)
    }
}

private enum SharedLEDClock {
    static func phase(at date: Date) -> Double {
        date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3.0) / 3.0
    }
}
