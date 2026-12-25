import SwiftUI
import UIKit

extension Notification.Name {
    static let sync3105CatalogChanged = Notification.Name("3105.catalog.changed")
}

struct LicenseExpiryKey: EnvironmentKey {
    static let defaultValue: Date? = nil
}

extension EnvironmentValues {
    var licenseExpiry: Date? {
        get { self[LicenseExpiryKey.self] }
        set { self[LicenseExpiryKey.self] = newValue }
    }
}

private struct LicenseLifetimeKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var licenseIsLifetime: Bool {
        get { self[LicenseLifetimeKey.self] }
        set { self[LicenseLifetimeKey.self] = newValue }
    }
}

private struct LicenseActiveUsersKey: EnvironmentKey {
    static let defaultValue = "--"
}

extension EnvironmentValues {
    var licenseActiveUsers: String {
        get { self[LicenseActiveUsersKey.self] }
        set { self[LicenseActiveUsersKey.self] = newValue }
    }
}

/// Gate de licenciamento independente para apps SwiftUI convencionais.
/// Use: LicenseGateCloudflare { SuaTelaPrincipal() }
struct LicenseGateCloudflare<Content: View>: View {
    @AppStorage("license.savedKey") private var savedKey = ""
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    @State private var accessFieldFocused = false
    @State private var key = ""
    @State private var loginPasteChangeCount: Int?
    @State private var authorized = false
    @State private var syncSessionTag: String?
    @State private var licenseGeneration = UUID()
    @State private var syncValidationPending = false
    @State private var syncValidationTask: Task<Void, Never>?
    @State private var syncValidationTaskID = UUID()
    @State private var expiryDate: Date?
    @State private var availableUpdate: AppUpdate?
    @State private var dismissedUpdateVersion: String?
    @State private var lastUpdateDiagnostic = ""
    @State private var busy = false
    @State private var message = ""
    @State private var motivoLogin = ""
    private var avisoLogin: some View {
        Text(message)
            .font(.footnote)
            .foregroundColor(.red)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }
    @State private var activeUsersText = "--"

    private let content: () -> Content
    private let endpoint = URL(string: "https://teus7x-api.teus7x.workers.dev/validate")!
    private let statsEndpoint = URL(string: "https://teus7x-api.teus7x.workers.dev/stats")!

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    private struct ValidationRequest: Encodable {
        let key: String
        let device: String
        let cacheProtection: Int = 1
        let syncEvents: Int = 1
    }

    private struct ValidationResponse: Decodable {
        let valido: Bool?
        let expires: Double?
        let lifetime: Bool?
        let erro: String?
        let motivo: String?
        let cacheProtectionKey: String?
        let syncSessionTag: String?
        let activeUsers: Int?
    }

    private struct AppUpdate: Decodable {
        let version: String
        let downloadURL: String
        let notes: String
        let required: Bool

        var url: URL? {
            guard let link = URL(string: downloadURL),
                  link.scheme?.lowercased() == "https",
                  let host = link.host, !host.isEmpty,
                  link.user == nil, link.password == nil else { return nil }
            return link
        }
    }

    private struct UpdateEnvelope: Decodable {
        let appUpdate: AppUpdate?
    }

    private var installedVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    private func versionComponents(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var values: [Int] = []
        for part in parts {
            guard !part.isEmpty,
                  part.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
                  let value = Int(part), value >= 0 else { return nil }
            values.append(value)
        }
        while values.count < 3 { values.append(0) }
        return values
    }

    private func versionKey(_ version: String) -> String {
        versionComponents(version)?.map { String($0) }.joined(separator: ".") ?? version
    }

    private func reportUpdate(_ text: String) {
        guard lastUpdateDiagnostic != text else { return }
        lastUpdateDiagnostic = text
        log("Atualização IPA: \(text)")
    }

    private func checkUpdate(_ data: Data) {
        // Uma resposta antiga que não inclui appUpdate não pode descartar
        // uma publicação válida recebida pela outra consulta.
        guard let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              raw.keys.contains("appUpdate") else {
            reportUpdate("API sem metadados de atualização")
            return
        }
        guard let envelope = try? JSONDecoder().decode(UpdateEnvelope.self, from: data) else {
            availableUpdate = nil
            reportUpdate("Metadados de publicação inválidos")
            return
        }
        guard let update = envelope.appUpdate else {
            availableUpdate = nil
            reportUpdate("Nenhuma versão publicada")
            return
        }
        guard update.url != nil,
              let current = versionComponents(installedVersion),
              let published = versionComponents(update.version) else {
            availableUpdate = nil
            reportUpdate("Versão ou link inválido")
            return
        }
        if current.lexicographicallyPrecedes(published) {
            availableUpdate = update
            reportUpdate("Disponível: instalada \(installedVersion); publicada \(update.version)")
        } else {
            availableUpdate = nil
            reportUpdate("Atualizada: instalada \(installedVersion); publicada \(update.version)")
        }
    }

    private struct StatsResponse: Decodable {
        let activeUsers: Int?
        let active_users: Int?
        let totalActive: Int?
    }

    var body: some View {
        Group {
            if authorized, let update = availableUpdate,
               update.required || dismissedUpdateVersion != versionKey(update.version) {
                // Apresente o aviso como a tela raiz, e não como uma camada
                // sobre o dashboard. Nenhuma navegação do dashboard pode
                // encobri-lo. O modo opcional tem a ação "Mais tarde".
                updateNotice(update)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("ipaUpdateNotice")
            } else if authorized {
                content()
                    .environment(\.licenseExpiry, expiryDate)
                    .environment(\.licenseIsLifetime, expiryDate == nil)
                    .environment(\.licenseActiveUsers, activeUsersText)
            } else {
                loginScreen
            }
        }
        .task {
            key = savedKey
            if !savedKey.isEmpty {
                await validate(savedKey)
            } else {
                await refreshStats()
            }
            // No periodic HTTP calls: validate on launch and when returning
            // to the foreground. Published update events still use WebSocket.
        }
        // Uma única conexão para arquivos e avisos de nova versão.
        // Continua ativa mesmo se o dashboard for substituído pelo aviso.
        .task(id: authorized && scenePhase == .active ? syncSessionTag : nil) {
            guard authorized, scenePhase == .active, syncSessionTag != nil else { return }
            await monitorSyncEvents()
        }
        .task(id: expiryDate) {
            guard let deadline = expiryDate else { return }
            while !Task.isCancelled {
                if Date() >= deadline {
                    licenseGeneration = UUID()
                    ProtectedOnlineStorage.lock()
                    authorized = false
                    savedKey = ""
                    motivoLogin = "expired"
                    message = "Chave expirada"
                    return
                }
                do {
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                } catch {
                    return
                }
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                Task {
                    if authorized && !busy {
                        await validate(savedKey)
                    } else if !authorized && !busy {
                        await refreshStats()
                    }
                }
            }
        }
    }


    // Local connection state never needs periodic HTTP validation.
    @MainActor
    private final class SyncLinkState {
        var ready = false
        var pong = Date.distantPast
    }

    @MainActor
    private func monitorSyncEvents() async {
        let endpoint = URL(string: "wss://sync-3105.teus7x.workers.dev/ws")!
        var delay: UInt64 = 2
        var connectedOnce = false
        var outageStarted: Date? = Date()
        var outageRevalidated = false
        let expectedTag = syncSessionTag

        while authorized && scenePhase == .active && !Task.isCancelled && syncSessionTag == expectedTag {
            var request = URLRequest(url: endpoint, timeoutInterval: 20)
            if let expectedTag { request.setValue(expectedTag, forHTTPHeaderField: "x-sync-session") }
            let socket = URLSession.shared.webSocketTask(with: request)
            let link = SyncLinkState()
            socket.resume()

            // A local timeout and a small WebSocket heartbeat, never a request
            // to validate the license or reload files every 30 seconds.
            let watchdog = Task { @MainActor in
                do {
                    try await Task.sleep(nanoseconds: 15_000_000_000)
                    guard !Task.isCancelled else { return }
                    guard link.ready else { socket.cancel(with: .goingAway, reason: nil); return }
                    while !Task.isCancelled {
                        let sent = Date()
                        try await socket.send(.string("ping"))
                        try await Task.sleep(nanoseconds: 15_000_000_000)
                        guard link.pong >= sent else {
                            socket.cancel(with: .goingAway, reason: nil)
                            return
                        }
                        try await Task.sleep(nanoseconds: 30_000_000_000)
                    }
                } catch {
                    if !Task.isCancelled { socket.cancel(with: .goingAway, reason: nil) }
                }
            }
            do {
                try await withTaskCancellationHandler(operation: {
                    while !Task.isCancelled {
                        let message = try await socket.receive()
                        guard !Task.isCancelled, authorized,
                              syncSessionTag == expectedTag else { return }
                        let data: Data
                        switch message {
                        case .string(let value):
                            if value == "pong" { link.pong = Date(); continue }
                            data = Data(value.utf8)
                        case .data(let value): data = value
                        @unknown default: continue
                        }
                        guard let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                              let type = event["type"] as? String else { continue }
                        switch type {
                        case "sync_ready":
                            guard event["licenseSubscribed"] as? Bool == true else {
                                socket.cancel(with: .goingAway, reason: nil)
                                return
                            }
                            guard !link.ready else { continue }
                            link.ready = true
                            outageStarted = nil
                            outageRevalidated = false
                            delay = 2
                            if connectedOnce {
                                NotificationCenter.default.post(name: .sync3105CatalogChanged, object: nil)
                            }
                            // Validate once after each confirmed subscription to
                            // catch changes that happened before or during reconnection.
                            queueSyncValidation()
                            connectedOnce = true
                            // The current UI stays mounted during connection setup.
                        case "catalog_changed":
                            NotificationCenter.default.post(name: .sync3105CatalogChanged, object: nil)
                        case "app_update_changed":
                            await refreshStats()
                        case "license_changed":
                            guard let reason = event["reason"] as? String else { continue }
                            handleLicenseEvent(reason)
                        case "stats_updated":
                            if let count = event["activeUsers"] as? Int, count >= 0 {
                                activeUsersText = String(count)
                            }
                        default: break
                        }
                    }
                }, onCancel: {
                    socket.cancel(with: .goingAway, reason: nil)
                })
            } catch {
                if !Task.isCancelled { log("WebSocket 3105: reconectando (\(error.localizedDescription))") }
            }
            watchdog.cancel()
            socket.cancel(with: .goingAway, reason: nil)
            guard !Task.isCancelled, authorized, scenePhase == .active,
                  syncSessionTag == expectedTag else { return }
            // Check once when a new outage is detected, not on each retry.
            // Keep the normal dashboard visible while trying to reconnect.
            if outageStarted == nil { outageStarted = Date() }
            if !outageRevalidated {
                outageRevalidated = true
                queueSyncValidation()
            }
            // Fail closed after a prolonged outage without showing a loading page.
            // This is a local timeout, not repeated HTTP validation.
            if let began = outageStarted, Date().timeIntervalSince(began) >= 60 {
                suspendUnavailableSync()
                return
            }
            do { try await Task.sleep(nanoseconds: delay * 1_000_000_000) }
            catch { return }
            delay = min(delay * 2, 15)
        }
    }

    @MainActor
    private func suspendUnavailableSync() {
        guard authorized else { return }
        licenseGeneration = UUID()
        syncValidationPending = false
        syncValidationTaskID = UUID()
        syncValidationTask?.cancel()
        syncValidationTask = nil
        ProtectedOnlineStorage.lock()
        authorized = false
        expiryDate = nil
        syncSessionTag = nil
        motivoLogin = "network"
        message = "Conexão em tempo real indisponível. Tente entrar novamente."
    }

    private func updateNotice(_ update: AppUpdate) -> some View {
        ZStack {
            Color.black.ignoresSafeArea()
            GeometryReader { geometry in
              ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 48, weight: .semibold))
                        .foregroundStyle(.red)
                        .accessibilityHidden(true)
                    Text("Atualização disponível")
                        .font(.system(size: 23, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    Text(update.required
                         ? "Atualize o External iOS para continuar."
                         : "Uma nova versão do External iOS está disponível.")
                        .font(.subheadline)
                        .foregroundStyle(Color(white: 0.80))
                        .multilineTextAlignment(.center)
                    VStack(spacing: 5) {
                        Text("Versão atual: \(installedVersion)")
                            .foregroundStyle(Color(white: 0.65))
                        Text("Nova versão: \(update.version)")
                            .foregroundStyle(.white)
                    }
                    .font(.footnote.weight(.semibold))
                    if !update.notes.isEmpty {
                        Divider().overlay(Color(white: 0.22))
                        Text(update.notes)
                            .font(.subheadline)
                            .foregroundStyle(Color(white: 0.85))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button {
                        if let url = update.url { openURL(url) }
                    } label: {
                        Text("Atualizar agora")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(Color.red, in: RoundedRectangle(cornerRadius: 11))
                    }
                    .buttonStyle(.plain)
                    if !update.required {
                        Button("Mais tarde") { dismissedUpdateVersion = versionKey(update.version) }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color(white: 0.72))
                            .padding(.top, 2)
                    }
                }
                .padding(24)
                .frame(maxWidth: 370)
                .background(Color(white: 0.045), in: RoundedRectangle(cornerRadius: 22))
                .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color(white: 0.18), lineWidth: 1))
                .padding(24)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
              }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var loginScreen: some View {
        GeometryReader { geometry in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    VStack(alignment: .center, spacing: 12) {
                        ExternalAnimatedLoginWordmark()
                            .frame(maxWidth: 328)
                            .frame(height: 144)
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel("External iOS")
                            .padding(.bottom, 6)

                        HStack(spacing: 10) {
                            Image(systemName: "key.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Color(red: 1, green: 0.20, blue: 0.28))
                                .accessibilityHidden(true)
                            NativeLoginKeyField(text: $key, focused: $accessFieldFocused,
                                                busy: busy, clipboardVersion: loginPasteChangeCount,
                                                submit: submit)
                                .frame(maxWidth: .infinity)
                        }
                        .padding(.horizontal, 13)
                        .frame(maxWidth: 280)
                        .frame(height: 44)
                        .background(Color(white: 0.035), in: RoundedRectangle(cornerRadius: 10))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(accessFieldFocused ? Color.red.opacity(0.85) : Color(white: 0.23),
                                              lineWidth: 1)
                        }
                        .frame(maxWidth: .infinity)

                        Button(action: submit) {
                            HStack(spacing: 9) {
                                Spacer()
                                if busy {
                                    ProgressView().tint(.white)
                                } else {
                                    Text("Entrar")
                                        .font(.system(size: 15, weight: .semibold))
                                }
                                Spacer()
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: 280)
                            .frame(height: 32)
                            .background(Color(red: 0.91, green: 0.035, blue: 0.10),
                                        in: RoundedRectangle(cornerRadius: 9))
                            .frame(height: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity)
                        .disabled(busy || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if let contact = URL(string: "https://wa.me/5521979011092") {
                            Link(destination: contact) {
                                HStack(spacing: 7) {
                                    Image(systemName: "bubble.left")
                                        .font(.system(size: 13, weight: .semibold))
                                        .accessibilityHidden(true)
                                    Text("Adquirir acesso")
                                        .font(.system(size: 13, weight: .semibold))
                                }
                                .foregroundStyle(Color(red: 0.16, green: 0.83, blue: 0.39))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Adquirir acesso pelo WhatsApp")
                        }
                        if !message.isEmpty { avisoLogin }
                    }
                    .frame(maxWidth: 340)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity,
                           minHeight: max(0, geometry.size.height - 62),
                           alignment: .center)

                    ExternalActiveUsersBadge(count: activeUsersText, identifier: "loginActiveUsersCounter")
                        .frame(maxWidth: .infinity)
                        .frame(height: 62, alignment: .center)
                }
                .frame(maxWidth: 460, minHeight: geometry.size.height)
                .frame(maxWidth: .infinity)
            }
        }
        .background { ExternalMinimalLoginBackground().ignoresSafeArea() }
        .preferredColorScheme(.dark)
        .onAppear { refreshLoginClipboardOffer() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            refreshLoginClipboardOffer()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in
            refreshLoginClipboardOffer()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.removedNotification)) { _ in
            refreshLoginClipboardOffer()
        }
    }


    private func refreshLoginClipboardOffer() {
        let clipboard = UIPasteboard.general
        // Inspect only metadata; UIKit performs the paste after the user's action.
        loginPasteChangeCount = clipboard.hasStrings ? clipboard.changeCount : nil
    }

    @MainActor
    private func queueSyncValidation() {
        guard authorized, !savedKey.isEmpty else { return }
        syncValidationPending = true
        guard syncValidationTask == nil else { return }
        let id = UUID()
        syncValidationTaskID = id
        syncValidationTask = Task { @MainActor in
            defer { if syncValidationTaskID == id { syncValidationTask = nil } }
            while syncValidationTaskID == id && syncValidationPending && authorized && !Task.isCancelled {
                if busy {
                    do { try await Task.sleep(nanoseconds: 200_000_000) }
                    catch { return }
                    continue
                }
                syncValidationPending = false
                await validate(savedKey)
            }
        }
    }

    @MainActor
    private func handleLicenseEvent(_ reason: String) {
        if reason == "revalidate" {
            queueSyncValidation()
            return
        }
        guard ["blocked","frozen","invalid","expired","device"].contains(reason), authorized else { return }
        // This targeted notification came from the API after a successful
        // persisted license change. Close access immediately, including if a
        // previous validation or download is still in progress.
        licenseGeneration = UUID()
        syncValidationPending = false
        syncValidationTaskID = UUID()
        syncValidationTask?.cancel()
        syncValidationTask = nil
        ProtectedOnlineStorage.lock()
        authorized = false
        expiryDate = nil
        syncSessionTag = nil
        savedKey = ""
        motivoLogin = reason
        switch reason {
        case "blocked": message = "Chave bloqueada"
        case "frozen": message = "Chave pausada"
        case "expired": message = "Chave expirada"
        case "device": message = "Dispositivo desvinculado. Informe sua chave."
        default: message = "Chave inválida"
        }
    }

    private func submit() {
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !value.isEmpty else { return }
        Task { await validate(value) }
    }

    @MainActor
    private func refreshStats() async {
        do {
            var request = URLRequest(url: statsEndpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            request.httpMethod = "GET"
            request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
            if !savedKey.isEmpty, let device = UIDevice.current.identifierForVendor?.uuidString {
                request.setValue(Data(savedKey.utf8).base64EncodedString(), forHTTPHeaderField: "x-license-key-b64")
                request.setValue(device, forHTTPHeaderField: "x-device-id")
            }
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                activeUsersText = "--"
                return
            }
            if !savedKey.isEmpty {
                checkUpdate(data)
            }
            if let stats = try? JSONDecoder().decode(StatsResponse.self, from: data) {
                if let value = stats.activeUsers ?? stats.active_users ?? stats.totalActive {
                    activeUsersText = String(value)
                } else {
                    activeUsersText = "--"
                }
            } else if
                let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let value = (json["activeUsers"] as? Int) ?? (json["active_users"] as? Int) ?? (json["totalActive"] as? Int) {
                activeUsersText = String(value)
            } else {
                activeUsersText = "--"
            }
        } catch {
            activeUsersText = "--"
        }
    }

    @MainActor
    private func validate(_ value: String) async {
        guard !busy else { return }
        message = ""
        motivoLogin = ""
        busy = true
        let generation = licenseGeneration
        defer { busy = false }

        guard let deviceID = UIDevice.current.identifierForVendor?.uuidString else {
            ProtectedOnlineStorage.lock()
            authorized = false
            message = "Não foi possível identificar este dispositivo."
            return
        }

        do {
            var request = URLRequest(
                url: endpoint,
                cachePolicy: .reloadIgnoringLocalCacheData,
                timeoutInterval: 15
            )
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(
                ValidationRequest(key: value, device: deviceID)
            )

            let (data, response) = try await ProtectedOnlineStorage.session.data(for: request)
            guard generation == licenseGeneration, !Task.isCancelled else { return }
            guard let http = response as? HTTPURLResponse else {
                throw URLError(.badServerResponse)
            }

            if http.statusCode >= 500 || http.statusCode == 429 {
                ProtectedOnlineStorage.lock()
                authorized = false
                expiryDate = nil
                motivoLogin = "network"
                message = "Servidor indisponível. Tente novamente em instantes."
                return
            }
            let result = try JSONDecoder().decode(ValidationResponse.self, from: data)

            guard http.statusCode == 200, result.valido == true else {
                ProtectedOnlineStorage.lock()
                authorized = false
                expiryDate = nil
                savedKey = ""
                motivoLogin = result.motivo ?? ""
                switch motivoLogin {
                case "blocked": message = "Chave bloqueada"
                case "expired": message = "Chave expirada"
                case "frozen": message = "Chave pausada"
                case "invalid": message = "Chave inválida"
                default: message = result.erro ?? "Não foi possível validar a chave."
                }
                return
            }

            let deadline: Date?
            if result.lifetime == true {
                // O servidor usa expires: null para chaves vitalícias.
                // O acesso continua sujeito à revalidação periódica.
                deadline = nil
            } else {
                guard let expiresMilliseconds = result.expires,
                      expiresMilliseconds.isFinite,
                      expiresMilliseconds > 0 else {
                    ProtectedOnlineStorage.lock()
                    authorized = false
                    expiryDate = nil
                    savedKey = ""
                    message = "O servidor não retornou uma validade válida."
                    return
                }

                let expiration = Date(timeIntervalSince1970: expiresMilliseconds / 1000)
                guard expiration > Date() else {
                    ProtectedOnlineStorage.lock()
                    authorized = false
                    expiryDate = nil
                    savedKey = ""
                    motivoLogin = "expired"
                    message = "Chave expirada"
                    return
                }
                deadline = expiration
            }

            guard let protectionKey = result.cacheProtectionKey,
                  Data(base64Encoded: protectionKey)?.count == 32 else {
                ProtectedOnlineStorage.lock()
                authorized = false
                message = "Atualize o servidor para habilitar a proteção dos arquivos."
                return
            }
            let needsMigration = !authorized
            let keyChanged = try ProtectedOnlineStorage.unlock(protectionKey)
            if needsMigration || keyChanged {
                // No extra network calls. Rewrap the existing app-owned cache before
                // the UI or library is allowed to load any package.
                // Two independent roots, at most two concurrent migration workers.
                // Each worker keeps only one package in memory at a time.
                async let downloads = Task.detached(priority: .userInitiated) {
                    try ProtectedOnlineStorage.migrateDownloads()
                }.value
                async let library = Task.detached(priority: .userInitiated) {
                    try PatchProjectLibrary.migrateLegacyOnlinePackages()
                }.value
                let migration = try await (downloads, library)
                guard generation == licenseGeneration, !Task.isCancelled,
                      ProtectedOnlineStorage.isUnlocked, deadline.map({ $0 > Date() }) ?? true else {
                    ProtectedOnlineStorage.lock()
                    authorized = false
                    return
                }
                if migration.0 { RecursosOnlineSync.shared.deveConferirServidor = true }
                if migration.1 > 0 {
                    RecursosOnlineSync.shared.avisoMigracao = "Cópias locais modificadas foram preservadas."
                }
            }
            let acessoAnterior = authorized && availableUpdate?.required != true
            checkUpdate(data)
            let primeiraValidacao = !acessoAnterior && availableUpdate?.required != true
            guard let tag = result.syncSessionTag, tag.count == 43,
                  tag.utf8.allSatisfy({ ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) ||
                    ($0 >= 48 && $0 <= 57) || $0 == 45 || $0 == 95 }) else {
                ProtectedOnlineStorage.lock()
                syncSessionTag = nil
                authorized = false
                expiryDate = nil
                message = "Sincronização de chaves indisponível. Atualize o servidor."
                return
            }
            syncSessionTag = tag
            if let count = result.activeUsers, count >= 0 { activeUsersText = String(count) }
            expiryDate = deadline
            savedKey = value
            key = value
            message = ""
            authorized = true
            if result.activeUsers == nil { await refreshStats() }
            guard generation == licenseGeneration, authorized, !Task.isCancelled else { return }
            if primeiraValidacao {
                await RecursosOnlineSync.shared.atualizar(projeto: "3105", key: value, device: deviceID, manual: false)
                RecursosOnlineSync.shared.deveConferirServidor = false
            }
        } catch {
            guard generation == licenseGeneration, !Task.isCancelled else { return }
            ProtectedOnlineStorage.lock()
            authorized = false
            expiryDate = nil
            motivoLogin = "network"
            if error is ProtectedOnlineStorage.StorageError {
                message = "Não foi possível preparar os arquivos protegidos. Tente novamente."
            } else {
                message = error is URLError ? "Falha de conexão. Tente novamente." : "Não foi possível concluir a validação. Tente novamente."
            }
        }
    }
}

// Lightweight animated space backdrop, isolated to the login.
private struct ExternalMinimalLoginBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack {
            Color.black
            TimelineView(.animation(minimumInterval: 1.0 / 30.0,
                                    paused: reduceMotion || phase != .active)) { timeline in
                Canvas { context, size in
                    let t = reduceMotion ? 0.0 : timeline.date.timeIntervalSinceReferenceDate
                    let red = Color(red: 1, green: 0.10, blue: 0.19)
                    let w = size.width
                    let h = size.height
                    guard w > 0, h > 0 else { return }

                    // Soft red nebulae at the edges, leaving the form unobstructed.
                    for i in 0..<3 {
                        let angle = t * 0.19 + Double(i) * 2.1
                        let x = w * (i % 2 == 0 ? 0.04 : 0.97) + CGFloat(sin(angle)) * w * 0.10
                        let y = h * (0.11 + CGFloat(i) * 0.38) + CGFloat(cos(angle)) * h * 0.07
                        let radius = w * (i == 1 ? 0.86 : 0.72)
                        let center = CGPoint(x: x, y: y)
                        let strength = 0.19 + 0.035 * (sin(angle + 1.1) + 1)
                        context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius,
                                                             width: radius * 2, height: radius * 2)),
                                     with: .radialGradient(
                                         Gradient(colors: [red.opacity(strength), red.opacity(0.045), .clear]),
                                         center: center, startRadius: 0, endRadius: radius))
                    }

                    // A distant eclipsed planet, drawn without blur filters or bitmap textures.
                    let planet = CGPoint(x: w * 0.82, y: h * 0.18)
                    let radius = min(w * 0.23, 102)
                    let disk = Path(ellipseIn: CGRect(x: planet.x - radius, y: planet.y - radius,
                                                      width: radius * 2, height: radius * 2))
                    let haloRadius = radius * 1.15
                    context.fill(Path(ellipseIn: CGRect(x: planet.x - haloRadius, y: planet.y - haloRadius,
                                                         width: haloRadius * 2, height: haloRadius * 2)),
                                 with: .radialGradient(
                                     Gradient(colors: [.clear, red.opacity(0.19), .clear]),
                                     center: planet, startRadius: radius * 0.72, endRadius: haloRadius))
                    context.fill(disk, with: .color(Color(white: 0.012)))
                    context.stroke(disk, with: .linearGradient(
                        Gradient(colors: [red.opacity(0.95), red.opacity(0.25), .clear, .clear]),
                        startPoint: CGPoint(x: planet.x - radius, y: planet.y - radius),
                        endPoint: CGPoint(x: planet.x + radius, y: planet.y + radius)),
                        lineWidth: 1.4)

                    // Deterministic parallax stars; no random allocation on each frame.
                    for i in 0..<58 {
                        let xSeed = CGFloat((i * i * 19 + i * 37 + 11) % 107) / 107
                        let ySeed = CGFloat((i * i * 43 + i * 137 + 17) % 103) / 103
                        let speed = Double(1 + i % 3) * 0.006
                        let travel = reduceMotion ? Double(ySeed) :
                            (Double(ySeed) + t * speed).truncatingRemainder(dividingBy: 1)
                        let x = w * xSeed
                        let y = h * CGFloat(travel)
                        // Keep stars outside the opaque planet's silhouette.
                        let dx = x - planet.x
                        let dy = y - planet.y
                        if dx * dx + dy * dy > radius * radius {
                            let twinkle = reduceMotion ? 0.48 :
                                (sin(t * (0.7 + Double(i % 5) * 0.2) + Double(i) * 2.7) + 1) * 0.5
                            let r: CGFloat = i % 11 == 0 ? 1.35 : (i % 3 == 0 ? 0.85 : 0.48)
                            let tint = i % 5 == 0 ? red : Color.white
                            let brightness = 0.12 + twinkle * (i % 11 == 0 ? 0.75 : 0.46)
                            context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                                         with: .color(tint.opacity(brightness)))
                            if i % 11 == 0 && twinkle > 0.72 {
                                var spark = Path()
                                spark.move(to: CGPoint(x: x - 3.2, y: y))
                                spark.addLine(to: CGPoint(x: x + 3.2, y: y))
                                spark.move(to: CGPoint(x: x, y: y - 3.2))
                                spark.addLine(to: CGPoint(x: x, y: y + 3.2))
                                context.stroke(spark, with: .color(tint.opacity(twinkle * 0.6)), lineWidth: 0.55)
                            }
                        }
                    }

                    // Occasional shooting star, fading in and out without abrupt flashes.
                    if !reduceMotion {
                        let cycle = t.truncatingRemainder(dividingBy: 8)
                        if cycle < 1.35 {
                            let u = cycle / 1.35
                            let head = CGPoint(x: w * (0.05 + CGFloat(u) * 0.93),
                                               y: h * (0.13 + CGFloat(u) * 0.22))
                            let tail = CGPoint(x: head.x - 62, y: head.y - 29)
                            var trail = Path()
                            trail.move(to: tail)
                            trail.addLine(to: head)
                            let opacity = sin(u * Double.pi) * 0.84
                            context.stroke(trail, with: .linearGradient(
                                Gradient(colors: [.clear, red.opacity(opacity * 0.45), .white.opacity(opacity)]),
                                startPoint: tail, endPoint: head),
                                style: StrokeStyle(lineWidth: 1.05, lineCap: .round))
                        }
                    }
                }
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// Live typographic mark. One small timeline drives the crown and the metallic sweep.
private struct ExternalAnimatedLoginWordmark: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    private var metal: LinearGradient {
        LinearGradient(colors: [Color.white, Color(white: 0.78), Color(white: 0.99),
                                Color(white: 0.50)],
                       startPoint: .top, endPoint: .bottom)
    }

    private var crimson: LinearGradient {
        LinearGradient(colors: [Color(red: 1, green: 0.44, blue: 0.48),
                                Color(red: 1, green: 0.12, blue: 0.20),
                                Color(red: 0.66, green: 0.015, blue: 0.075)],
                       startPoint: .top, endPoint: .bottom)
    }

    private func lettering(_ fontSize: CGFloat, solid: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("EXTERNAL")
                .font(.custom("SpaceGrotesk-Regular", size: fontSize))
                .tracking(1.65)
                .foregroundStyle(solid ? AnyShapeStyle(Color.white) : AnyShapeStyle(metal))
            Text("iOS")
                .font(.custom("SpaceGrotesk-Regular", size: fontSize))
                .tracking(0.5)
                .foregroundStyle(solid ? AnyShapeStyle(Color.white) : AnyShapeStyle(crimson))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }

    // A compact vector crown: four ornamental tips, ruby facet and metallic highlights.
    private func royalCrown(sweep: Double) -> some View {
        Canvas { context, _ in
            let pale = Color(red: 1, green: 0.71, blue: 0.73)
            let scarlet = Color(red: 1, green: 0.14, blue: 0.24)
            let darkRuby = Color(red: 0.36, green: 0.015, blue: 0.06)
            var body = Path()
            body.move(to: CGPoint(x: 5, y: 11))
            body.addQuadCurve(to: CGPoint(x: 20, y: 26), control: CGPoint(x: 13, y: 29))
            body.addQuadCurve(to: CGPoint(x: 23, y: 6), control: CGPoint(x: 26, y: 23))
            body.addQuadCurve(to: CGPoint(x: 34, y: 22), control: CGPoint(x: 29, y: 17))
            body.addQuadCurve(to: CGPoint(x: 45, y: 6), control: CGPoint(x: 39, y: 17))
            body.addQuadCurve(to: CGPoint(x: 48, y: 26), control: CGPoint(x: 42, y: 23))
            body.addQuadCurve(to: CGPoint(x: 63, y: 11), control: CGPoint(x: 55, y: 29))
            body.addLine(to: CGPoint(x: 55, y: 34))
            body.addQuadCurve(to: CGPoint(x: 13, y: 34), control: CGPoint(x: 34, y: 29))
            body.closeSubpath()
            context.fill(body, with: .linearGradient(
                Gradient(colors: [pale, scarlet, darkRuby, scarlet]),
                startPoint: CGPoint(x: 12, y: 3), endPoint: CGPoint(x: 54, y: 36)))
            context.stroke(body, with: .color(pale.opacity(0.9)),
                           style: StrokeStyle(lineWidth: 0.9, lineJoin: .round))

            var trim = Path()
            trim.move(to: CGPoint(x: 13, y: 35))
            trim.addQuadCurve(to: CGPoint(x: 55, y: 35), control: CGPoint(x: 34, y: 30))
            trim.addLine(to: CGPoint(x: 54, y: 40))
            trim.addQuadCurve(to: CGPoint(x: 14, y: 40), control: CGPoint(x: 34, y: 35))
            trim.closeSubpath()
            context.fill(trim, with: .linearGradient(
                Gradient(colors: [pale, scarlet, darkRuby]),
                startPoint: CGPoint(x: 34, y: 32), endPoint: CGPoint(x: 34, y: 41)))
            context.stroke(trim, with: .color(pale.opacity(0.75)), lineWidth: 0.7)

            // Central faceted ruby.
            var gem = Path()
            gem.move(to: CGPoint(x: 34, y: 14))
            gem.addLine(to: CGPoint(x: 40, y: 23))
            gem.addLine(to: CGPoint(x: 34, y: 31))
            gem.addLine(to: CGPoint(x: 28, y: 23))
            gem.closeSubpath()
            context.fill(gem, with: .linearGradient(
                Gradient(colors: [Color.white, pale, scarlet, darkRuby]),
                startPoint: CGPoint(x: 29, y: 15), endPoint: CGPoint(x: 39, y: 30)))
            context.stroke(gem, with: .color(pale), lineWidth: 0.7)
            var facet = Path()
            facet.move(to: CGPoint(x: 34, y: 14))
            facet.addLine(to: CGPoint(x: 34, y: 31))
            facet.move(to: CGPoint(x: 28, y: 23))
            facet.addLine(to: CGPoint(x: 40, y: 23))
            context.stroke(facet, with: .color(Color.white.opacity(0.55)), lineWidth: 0.55)

            let tips: [CGPoint] = [CGPoint(x: 5, y: 11), CGPoint(x: 23, y: 6),
                                    CGPoint(x: 45, y: 6), CGPoint(x: 63, y: 11)]
            for point in tips {
                let bead = Path(ellipseIn: CGRect(x: point.x - 2.25, y: point.y - 2.25,
                                                  width: 4.5, height: 4.5))
                context.fill(bead, with: .linearGradient(
                    Gradient(colors: [Color.white, pale, scarlet, darkRuby]),
                    startPoint: CGPoint(x: point.x - 2, y: point.y - 2),
                    endPoint: CGPoint(x: point.x + 2, y: point.y + 2)))
                context.stroke(bead, with: .color(pale), lineWidth: 0.45)
            }
            if !reduceMotion {
                let intensity = max(0, 1 - abs(sweep - 0.45) / 0.12)
                if intensity > 0 {
                    let x = CGFloat(15 + sweep * 42)
                    let y: CGFloat = 33
                    let arm = CGFloat(2 + 3 * intensity)
                    var glint = Path()
                    glint.move(to: CGPoint(x: x - arm, y: y))
                    glint.addLine(to: CGPoint(x: x + arm, y: y))
                    glint.move(to: CGPoint(x: x, y: y - arm))
                    glint.addLine(to: CGPoint(x: x, y: y + arm))
                    context.stroke(glint, with: .color(Color.white.opacity(intensity)),
                                   style: StrokeStyle(lineWidth: 0.8, lineCap: .round))
                }
            }
        }
        .frame(width: 68, height: 42)
    }

    var body: some View {
        GeometryReader { geometry in
            TimelineView(.animation(minimumInterval: 1.0 / 30.0,
                                    paused: reduceMotion || phase != .active)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let hover = reduceMotion ? 0 : sin(t * 1.8)
                let sweep = reduceMotion ? 0 : t.truncatingRemainder(dividingBy: 4.0) / 4.0
                let width = geometry.size.width
                let fontSize = min(35, width * 0.108)

                VStack(spacing: 7) {
                    ZStack {
                        Canvas { context, _ in
                            let center = CGPoint(x: 44, y: 21)
                            func orbitPoint(_ angle: Double) -> CGPoint {
                                let x = cos(angle) * 42
                                let y = sin(angle) * 11
                                let tilt = -0.24
                                return CGPoint(x: center.x + CGFloat(x * cos(tilt) - y * sin(tilt)),
                                               y: center.y + CGFloat(x * sin(tilt) + y * cos(tilt)))
                            }
                            var ring = Path()
                            ring.move(to: orbitPoint(0))
                            for i in 1...48 {
                                ring.addLine(to: orbitPoint(Double(i) * 2 * Double.pi / 48))
                            }
                            context.stroke(ring, with: .color(Color.red.opacity(0.35)), lineWidth: 0.8)
                            let point = orbitPoint(sweep * 2 * Double.pi)
                            context.fill(Path(ellipseIn: CGRect(x: point.x - 1.6, y: point.y - 1.6,
                                                                 width: 3.2, height: 3.2)),
                                         with: .color(Color.white.opacity(0.88)))
                        }
                        .frame(width: 88, height: 42)
                        royalCrown(sweep: sweep)
                            .rotationEffect(.degrees(hover * 4))
                            .offset(y: CGFloat(hover) * 2.5)
                    }
                    .frame(height: 44)
                    .accessibilityHidden(true)

                    lettering(fontSize)
                        .overlay {
                            if !reduceMotion {
                                GeometryReader { area in
                                    let x = (-0.55 + sweep * 2.1) * Double(area.size.width)
                                    LinearGradient(colors: [.clear, Color.white.opacity(0.06),
                                                            Color.white.opacity(0.88),
                                                            Color.white.opacity(0.06), .clear],
                                                   startPoint: .leading, endPoint: .trailing)
                                        .frame(width: area.size.width * 0.25)
                                        .rotationEffect(.degrees(-17))
                                        .position(x: CGFloat(x), y: area.size.height * 0.5)
                                }
                                .mask { lettering(fontSize, solid: true) }
                                .allowsHitTesting(false)
                            }
                        }
                    // A short light trace anchors the brand without adding a card or border.
                    Capsule()
                        .fill(LinearGradient(colors: [.clear, Color.red.opacity(0.85), .clear],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: min(144, width * 0.45), height: 1.5)
                        .opacity(reduceMotion ? 0.70 : 0.55 + (hover + 1) * 0.19)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
    }
}

// Real UIKit text field and system edit menu (iOS 16+).
@MainActor
private struct NativeLoginKeyField: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    let busy: Bool
    let clipboardVersion: Int?
    let submit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.font = .systemFont(ofSize: 14, weight: .medium)
        field.textColor = .white
        field.tintColor = UIColor(red: 1, green: 0.2, blue: 0.28, alpha: 1)
        field.attributedPlaceholder = NSAttributedString(string: "Chave de acesso",
            attributes: [.foregroundColor: UIColor(white: 0.55, alpha: 1)])
        field.accessibilityLabel = "Chave de acesso"
        field.autocapitalizationType = .allCharacters
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.returnKeyType = .go
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if field.text != text { field.text = text }
        field.isEnabled = !busy
        if let version = clipboardVersion, text.isEmpty, !busy {
            coordinator.offerPaste(on: field, version: version)
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: NativeLoginKeyField
        private var offeredVersion: Int?
        private var fallbackInteraction: UIEditMenuInteraction?

        init(_ parent: NativeLoginKeyField) { self.parent = parent }

        @objc func changed(_ field: UITextField) {
            parent.text = field.text ?? ""
        }

        func textFieldDidBeginEditing(_ textField: UITextField) { parent.focused = true }
        func textFieldDidEndEditing(_ textField: UITextField) { parent.focused = false }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            textField.resignFirstResponder()
            parent.submit()
            return false
        }

        func offerPaste(on field: UITextField, version: Int) {
            guard offeredVersion != version else { return }
            offeredVersion = version
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self, weak field] in
                guard let self, let field else { return }
                guard self.parent.clipboardVersion == version, !self.parent.busy,
                      field.window != nil, (field.text ?? "").isEmpty,
                      UIPasteboard.general.hasStrings else { return }
                guard field.isFirstResponder || field.becomeFirstResponder() else { return }
                // Wait for the keyboard and the field's final position.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self, weak field] in
                    guard let self, let field, field.isFirstResponder, field.window != nil,
                          (field.text ?? "").isEmpty, UIPasteboard.general.hasStrings,
                          self.parent.clipboardVersion == version, !self.parent.busy else { return }
                    let interaction: UIEditMenuInteraction
                    if let native = field.interactions.compactMap({ $0 as? UIEditMenuInteraction }).first {
                        interaction = native
                    } else if let fallback = self.fallbackInteraction {
                        interaction = fallback
                    } else {
                        let native = UIEditMenuInteraction(delegate: nil)
                        field.addInteraction(native)
                        self.fallbackInteraction = native
                        interaction = native
                    }
                    interaction.presentEditMenu(with: UIEditMenuConfiguration(
                        identifier: nil, sourcePoint: CGPoint(x: field.bounds.midX, y: field.bounds.midY)))
                }
            }
        }
    }
}
