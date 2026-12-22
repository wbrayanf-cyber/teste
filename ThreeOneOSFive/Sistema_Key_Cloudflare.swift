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

    @State private var key = ""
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
                        .font(.system(size: 48, weight: .semibold, design: .rounded))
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
                            .font(.system(size: 15, weight: .bold, design: .rounded))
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
            ZStack {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 22) {
                        ChristmasWordmark()
                            .frame(width: min(geometry.size.width * 0.84, 370), height: min(geometry.size.height * 0.24, 200))
                        HStack(spacing: 10) {
                            Text("Feliz Natal")
                                .font(.system(size: 38, weight: .light, design: .rounded))
                                .italic()
                            Image(systemName: "tree")
                                .font(.system(size: 29, weight: .light, design: .rounded))
                        }
                        .foregroundStyle(Color.white)
                        .shadow(color: .red, radius: 4)
                        .shadow(color: .red.opacity(0.85), radius: 12)
                        .accessibilityElement(children: .combine)
                        VStack(spacing: 14) {
                        HStack(spacing: 14) {
                            Image(systemName: "key.fill")
                                .font(.system(size: 18, weight: .bold, design: .rounded))
                                .foregroundColor(.white.opacity(0.90))

                            TextField("Sua chave", text: $key)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled(true)
                                .foregroundColor(.white)
                                .disabled(busy)
                                .onSubmit { submit() }
                        }
                        .padding(.horizontal, 18)
                        .frame(height: 56)
                        .background(Color.black.opacity(0.65))
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18)
                                .stroke(Color.white.opacity(0.13), lineWidth: 1.2)
                        )

                        Button(action: submit) {
                            HStack {
                                if busy {
                                    ProgressView()
                                        .tint(.white)
                                } else {
                                    Text("Entrar")
                                        .font(.system(size: 16, weight: .heavy, design: .rounded))
                                        .tracking(0.5)
                                }

                            }

                            .frame(maxWidth: .infinity, minHeight: 50)
                            .foregroundColor(.white)
                            .background(
                                LinearGradient(colors: [Color(red: 0.88, green: 0.0, blue: 0.04),
                                                        Color(red: 0.64, green: 0.0, blue: 0.02)],
                                               startPoint: .top, endPoint: .bottom),
                                in: RoundedRectangle(cornerRadius: 15)
                            )
                            .shadow(color: .red.opacity(0.25), radius: 8, y: 4)
                        }
                        .disabled(busy || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        if !message.isEmpty { avisoLogin }
                        }
                        .frame(maxWidth: 310)
                        .padding(.vertical, 6)
                        .background(Color.clear)
                        HStack(spacing: 6) {
                            Image(systemName: "key.fill")
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .rotationEffect(.degrees(-45))
                                .foregroundStyle(Color(red: 0.24, green: 0.82, blue: 0.37))
                                .accessibilityHidden(true)
                            Text(activeUsersText)
                                .font(.system(size: 13, weight: .heavy, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(Color.white)
                            Text("ATIVOS")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .tracking(0.7)
                                .foregroundStyle(Color(white: 0.72))
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Capsule().fill(Color(white: 0.105)))
                        .overlay { Capsule().strokeBorder(Color(white: 0.22), lineWidth: 1) }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("loginActiveUsersCounter")
                    }
                    .padding(20)
                    .frame(maxWidth: 440, minHeight: geometry.size.height)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .background { TeusAppBackground() }
        .preferredColorScheme(.dark)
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

// Tema natalino independente do fluxo de licença e sincronização.
struct ChristmasWordmark: View {
    var body: some View {
        Image("ChristmasWordmark")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .accessibilityLabel("External iOS")
    }
}

// Fundo de Natal com neve animada localmente.
struct TeusAppBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black
                Image("ChristmasWallpaper")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
                TimelineView(.animation(minimumInterval: 1.0 / 24.0,
                                        paused: reduceMotion || scenePhase != .active)) { tick in
                    // Uma única camada Canvas: neve suave e luzes, sem requisições.
                    let time = reduceMotion ? 0.0 : tick.date.timeIntervalSinceReferenceDate
                    Canvas { context, size in
                        guard size.width > 0, size.height > 0 else { return }
                        let w = Double(size.width)
                        let h = Double(size.height)
                        for i in 0..<48 {
                            let seed = Double(i)
                            let speed = Double(11 + (i * 7) % 26)
                            let phase = Double((i * 97 + 31) % 701) / 701.0
                            let x = Double((i * 137 + 19) % 293) / 293.0 * w
                                + 12.0 * sin(time * 0.55 + seed)
                            let y = (phase * (h + 20.0) + (speed * time).truncatingRemainder(dividingBy: h + 20.0))
                                .truncatingRemainder(dividingBy: h + 20.0) - 10.0
                            let radius: CGFloat = i % 9 == 0 ? 2.0 : (i % 3 == 0 ? 1.15 : 0.65)
                            let alpha = 0.36 + 0.52 * (0.5 + 0.5 * sin(seed + time * 0.7))
                            let rect = CGRect(x: CGFloat(x) - radius, y: CGFloat(y) - radius,
                                              width: radius * 2, height: radius * 2)
                            if i % 9 == 0 {
                                context.fill(Path(ellipseIn: rect.insetBy(dx: -1.5, dy: -1.5)),
                                             with: .color(.white.opacity(alpha * 0.15)))
                            }
                            context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(alpha)))
                        }
                        // Trenó decorativo no céu, animado na mesma camada da neve.
                        let sleigh = context.resolve(Image("ChristmasFlyingSleigh"))
                        let sleighWidth = min(w * 0.60, 250.0)
                        let sleighHeight = sleighWidth * Double(sleigh.size.height) / max(1.0, Double(sleigh.size.width))
                        // Uma travessia a cada 22 s, com pausa fora da tela.
                        let period = 22.0
                        let travel = 13.0
                        let elapsed = time.truncatingRemainder(dividingBy: period)
                        if reduceMotion || elapsed < travel {
                            let progress = reduceMotion ? 0.22 : elapsed / travel
                            let x = reduceMotion ? w * 0.55 : w + sleighWidth - progress * (w + 2 * sleighWidth)
                            let y = h * 0.092 + (reduceMotion ? 0.0 : 5.0 * sin(progress * .pi * 2.0))
                            let sleighRect = CGRect(x: CGFloat(x - sleighWidth / 2),
                                                    y: CGFloat(y - sleighHeight / 2),
                                                    width: CGFloat(sleighWidth),
                                                    height: CGFloat(sleighHeight))
                            context.draw(sleigh, in: sleighRect)
                        }
                        // Brilho suave de Natal no topo, sem coordenadas fixas.
                        let pulse = 0.035 + 0.045 * (0.5 + 0.5 * sin(time * 1.3))
                        let glow = CGRect(x: 0, y: 0, width: size.width, height: size.height * 0.13)
                        context.fill(Path(glow), with: .linearGradient(
                            Gradient(colors: [.red.opacity(pulse), .clear]),
                            startPoint: .zero,
                            endPoint: CGPoint(x: 0, y: glow.maxY)
                        ))
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .ignoresSafeArea(.all)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
