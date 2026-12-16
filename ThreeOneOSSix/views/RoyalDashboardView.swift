import SwiftUI
import UIKit
import AVFoundation
import UniformTypeIdentifiers

struct RoyalDashboardView: View {
    @EnvironmentObject private var store: PatchProjectStore
    @State private var workingIDs = Set<UUID>()
    @State private var actionError: String?
    @State private var actionSuccess: String?
    @State private var showImporter = false

    private let red = Color(red: 1, green: 0, blue: 0)
    private let panel = Color.clear
    private let outline = Color(red: 0.26, green: 0.035, blue: 0.055)
    private let background = Color.black

    private static let importAllowedContentTypes: [UTType] = [
        UTType(filenameExtension: "3106") ?? .data,
        UTType(filenameExtension: "3105") ?? .data,
        .data
    ]

    private func font(_ size: CGFloat) -> Font { .system(size: size, weight: .bold, design: .rounded) }

    private func textureName(_ item: PatchLibraryItem) -> String? {
        let names = [item.packageURL.deletingPathExtension().lastPathComponent, item.project?.name ?? ""]
        for name in names {
            let normalized = name.lowercased().replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)
            switch normalized {
            case "persdimitri": return "PERS - DIMITRI"
            case "persalok22": return "PERS - ALOK 22"
            case "persalok2": return "PERS - ALOK 2"
            case "perssantino2", "perssantino": return "PERS - SANTINO"
            default: continue
            }
        }
        return nil
    }

    private func displayName(_ item: PatchLibraryItem) -> String {
        if let name = textureName(item) { return name }
        let original = item.project?.name ?? item.packageURL.deletingPathExtension().lastPathComponent
        return original
            .replacingOccurrences(of: "├ç", with: "Ç")
            .replacingOccurrences(of: "PESCOC╠ºO", with: "PESCOÇO")
            .replacingOccurrences(of: "PESCOÇO", with: "PESCOÇO")
            .precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: #"(?i)(?:\s*[-–—_/]\s*|\s+)(?:FFTH|FFMAX|MAX)\s*[-–—_]*\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func cardImage(_ item: PatchLibraryItem) -> String {
        let name = displayName(item)
        return ["PERS - DIMITRI": "DimitriSkin", "PERS - ALOK 22": "Alok22Skin",
                "PERS - ALOK 2": "AlokSkin", "PERS - SANTINO": "SantinoSkin"][name] ?? "HSCardIcon"
    }

    private func fileTypeLabel(_ item: PatchLibraryItem) -> String {
        let filename = item.packageURL.deletingPathExtension().lastPathComponent.lowercased()
        if textureName(item) != nil || filename.hasPrefix("optionalab_avatar") { return "TEXTURA / AVATAR" }
        if filename.hasSuffix(" apostado") { return "CACHE" }
        if filename.contains("max") { return "FF MAX" }
        if let project = item.project, item.canInspectContents {
            let paths = project.rules.map(\.relativePath) + project.directories.map(\.relativePath)
            if paths.contains(where: { $0.lowercased().contains("optionalab_avatar") }) { return "TEXTURA / AVATAR" }
            if paths.contains(where: { $0.lowercased().contains("contentcache/compulsory") }) { return "CACHE" }
            if paths.contains(where: { $0.lowercased().contains("assetindexer.") && $0.lowercased().contains("max") }) { return "FF MAX" }
        }
        return "ARQUIVO"
    }

    private var listedFiles: [PatchLibraryItem] {
        var seen = Set<String>()
        return store.items.filter { item in
            let key = item.packageURL.lastPathComponent.lowercased()
            return seen.insert(key).inserted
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
                    .padding(.bottom, 112)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .patchStorePresentation(store)
            .sheet(isPresented: $showImporter) {
                FileDocumentPicker(
                    allowedContentTypes: Self.importAllowedContentTypes,
                    copiesSelectedDocument: true,
                    allowsMultipleSelection: false,
                    onSelection: { result in
                        showImporter = false
                        if case .success(let urls) = result, let url = urls.first {
                            store.importPackage(at: url)
                        }
                    },
                    onCancel: { showImporter = false }
                )
                .ignoresSafeArea()
            }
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
            HStack(spacing: 12) {
                Text("TODOS OS ARQUIVOS")
                    .font(font(16)).tracking(1.2).foregroundStyle(.white)
                Spacer(minLength: 4)
                Button {
                    showImporter = true
                } label: {
                    Label("IMPORTAR ARQUIVO", systemImage: "square.and.arrow.down")
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .tracking(0.4)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 12)
                        .background(red, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .disabled(store.isBusy)
            }

            if listedFiles.isEmpty {
                Text("Nenhum arquivo disponível.")
                    .font(font(12)).foregroundStyle(.gray)
                    .frame(maxWidth: .infinity).padding(.vertical, 20)
            } else {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(listedFiles) { item in
                        Button { toggleFile(item) } label: {
                            HStack(spacing: 14) {
                                Image(cardImage(item))
                                    .resizable().scaledToFit().padding(2)
                                    .frame(width: 50, height: 56)
                                    .background(Color.black, in: RoundedRectangle(cornerRadius: 11))
                                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(outline))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(displayName(item) == "PERS - ALOK 22" ? "PERS - ALOK 2" : displayName(item))
                                        .font(.system(size: 14, weight: .black, design: .rounded))
                                        .tracking(0.3).foregroundStyle(.white)
                                        .lineLimit(3).multilineTextAlignment(.leading)
                                    Text(fileTypeLabel(item))
                                        .font(.system(size: 9, weight: .heavy, design: .rounded))
                                        .tracking(2).foregroundStyle(red)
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
                            .frame(minHeight: 82)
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
                                        .shadow(color: red.opacity(0.15), radius: 1.5)
                                }
                                .allowsHitTesting(false)
                            }
                        }
                        .buttonStyle(.plain)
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

    @MainActor
    private func speak(_ message: String) {
        DashboardVoicePrompts.shared.enqueue(message)
    }

    @MainActor
    private func toggleFile(_ item: PatchLibraryItem) {
        guard !workingIDs.contains(item.id) else { return }
        if item.isLocked {
            store.requestUnlock(for: item)
            return
        }
        workingIDs.insert(item.id)
        let activeReceipt = DevicePatchService.latestReceipt(projectID: item.id)
        if activeReceipt == nil {
            speak("Aguarde")
        }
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
                    speak(activeReceipt == nil ? "HS ativado" : "HS desativado")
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

// Prefer the best installed Brazilian Portuguese voice, with bundled audio as a fallback.
@MainActor
private final class DashboardVoicePrompts: NSObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    static let shared = DashboardVoicePrompts()
    private let synthesizer = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private var utterance: AVSpeechUtterance?
    private var currentName: String?
    private var pending: [String] = []
    private var sessionActive = false
    private var startWatchdog: Task<Void, Never>?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func enqueue(_ message: String) {
        switch message {
        case "Aguarde": pending.append("aguarde")
        case "HS ativado": pending.append("hs_ativado")
        case "HS desativado": pending.append("hs_desativado")
        default: return
        }
        if currentName == nil { playNext() }
    }

    private func preferredVoice() -> AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.lowercased().replacingOccurrences(of: "_", with: "-") == "pt-br" }
        return voices.max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(language: "pt-BR")
    }

    private func activateSession() throws {
        if !sessionActive {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.duckOthers])
            try session.setActive(true)
            sessionActive = true
        }
    }

    private func playNext() {
        startWatchdog?.cancel()
        startWatchdog = nil
        player = nil
        utterance = nil
        currentName = nil
        guard !pending.isEmpty else {
            if sessionActive {
                try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
                sessionActive = false
            }
            return
        }
        let name = pending.removeFirst()
        currentName = name
        do {
            try activateSession()
            if let voice = preferredVoice() {
                let phrase: String
                switch name {
                case "aguarde": phrase = "Aguarde."
                case "hs_ativado": phrase = "Agá ésse ativado."
                default: phrase = "Agá ésse desativado."
                }
                let next = AVSpeechUtterance(string: phrase)
                next.voice = voice
                next.rate = AVSpeechUtteranceDefaultSpeechRate * 0.94
                next.pitchMultiplier = 1.0
                next.volume = 1.0
                utterance = next
                let id = ObjectIdentifier(next)
                synthesizer.speak(next)
                startWatchdog = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    guard !Task.isCancelled, let self, let current = self.utterance,
                          ObjectIdentifier(current) == id else { return }
                    self.fallbackToClip()
                }
                return
            }
        } catch {
            NSLog("Voice session error: %@", error.localizedDescription)
        }
        fallbackToClip()
    }

    private func fallbackToClip() {
        startWatchdog?.cancel()
        startWatchdog = nil
        utterance = nil
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        guard let name = currentName,
              let url = Bundle.main.url(forResource: name, withExtension: "wav", subdirectory: "VoicePrompts") else {
            playNext()
            return
        }
        do {
            try activateSession()
            let next = try AVAudioPlayer(contentsOf: url)
            next.delegate = self
            next.volume = 1.0
            next.prepareToPlay()
            player = next
            if next.play() { return }
        } catch {
            NSLog("Voice fallback error: %@", error.localizedDescription)
        }
        playNext()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let self, let current = self.utterance, ObjectIdentifier(current) == id else { return }
            self.startWatchdog?.cancel()
            self.startWatchdog = nil
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let self, let current = self.utterance, ObjectIdentifier(current) == id else { return }
            self.playNext()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let self, let current = self.utterance, ObjectIdentifier(current) == id else { return }
            self.fallbackToClip()
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, let current = self.player, ObjectIdentifier(current) == id else { return }
            self.playNext()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let id = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, let current = self.player, ObjectIdentifier(current) == id else { return }
            self.playNext()
        }
    }
}
