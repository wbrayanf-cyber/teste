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
    @State private var showAccessKey = false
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
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color(red: 1, green: 0.46, blue: 0.50))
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
            reportUpdate("A API não retornou os metadados da atualização.")
            return
        }
        guard let envelope = try? JSONDecoder().decode(UpdateEnvelope.self, from: data) else {
            availableUpdate = nil
            reportUpdate("Os metadados da publicação são inválidos.")
            return
        }
        guard let update = envelope.appUpdate else {
            availableUpdate = nil
            reportUpdate("Nenhuma versão foi publicada.")
            return
        }
        guard update.url != nil,
              let current = versionComponents(installedVersion),
              let published = versionComponents(update.version) else {
            availableUpdate = nil
            reportUpdate("A versão ou o link é inválido.")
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
        message = "A conexão em tempo real está indisponível. Tente entrar novamente."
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
                        Rectangle().fill(externalThinOutline).frame(height: 0.9)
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
                .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(externalThinOutline, lineWidth: 0.9))
                .padding(24)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
              }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var canSubmitAccessKey: Bool {
        !busy && !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var loginScreen: some View {
        ZStack(alignment: .bottom) {
            GeometryReader { geometry in
                ScrollView(showsIndicators: false) {
                    VStack(spacing: max(12, min(20, min(geometry.size.width, 440) * 0.035))) {
                        VStack(spacing: 9) {
                            Color.clear
                                .frame(height: 118)
                                .accessibilityHidden(true)
                                .padding(.bottom, min(38, min(geometry.size.width, 440) * 0.09))

                            Text("EXTERNAL")
                                .font(.system(size: 31, weight: .black, design: .rounded))
                                .tracking(1.5)
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                                .accessibilityAddTraits(.isHeader)

                            Text("Insira sua chave para liberar o app")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color(white: 0.75))
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)

                        holidayAccessCard(layoutWidth: min(geometry.size.width, 440))
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, min(68, max(20, geometry.size.height * 0.085)))
                    .padding(.bottom, 24)
                    .frame(maxWidth: 440)
                    .frame(maxWidth: .infinity,
                           minHeight: max(0, geometry.size.height - 56),
                           alignment: .top)
                }
                .scrollDismissesKeyboard(.interactively)
                .padding(.bottom, 56)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // The fixed footer uses the device's bottom safe area, not the keyboard safe area.
            // When the keyboard is shown it covers the badge instead of pushing it upward.
            GeometryReader { _ in
                holidayActivityBadge
                    .padding(.bottom, 18)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .allowsHitTesting(false)
        }
        .background { ForestVisualTheme(screen: .login) }
        .preferredColorScheme(.dark)
        .onAppear {
            showAccessKey = false
            accessFieldFocused = false
            refreshLoginClipboardOffer()
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active { showAccessKey = false }
        }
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

    private func holidayAccessCard(layoutWidth: CGFloat) -> some View {
        // Match the reference field's proportions at each iPhone screen width.
        // Reference: approximately 638 × 103 pixels on a 710 px-wide screen.
        let fieldWidth = layoutWidth * (638.0 / 710.0)
        let fieldHeight = max(44, layoutWidth * (103.0 / 710.0))
        let fieldCornerRadius = layoutWidth * (28.0 / 710.0)
        let submitHeight = max(44, layoutWidth * (98.0 / 710.0))
        let submitTopSpacing = max(0, layoutWidth * (28.0 / 710.0) - 8)
        let horizontalPadding = max(0, (layoutWidth - 12 - fieldWidth) / 2)
        let cardTopInset = layoutWidth * (32.0 / 710.0)
        let cardBottomInset = max(12, layoutWidth * (22.0 / 710.0))
        return VStack(alignment: .leading, spacing: 8) {
            Text("CHAVE DE ACESSO")
                .font(.caption.weight(.heavy))
                .tracking(2.3)
                .foregroundStyle(Color(red: 1, green: 0.42, blue: 0.45))

            HStack(spacing: 11) {
                Image(systemName: "key.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .rotationEffect(.degrees(-90))
                    .foregroundStyle(Color(white: 0.64))
                    .accessibilityHidden(true)

                NativeLoginKeyField(text: $key, focused: $accessFieldFocused,
                                    busy: busy, secure: !showAccessKey,
                                    clipboardVersion: loginPasteChangeCount,
                                    submit: submit)
                    .frame(maxWidth: .infinity)

                Button {
                    showAccessKey.toggle()
                } label: {
                    Image(systemName: showAccessKey ? "eye.slash.fill" : "eye.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color(white: 0.69))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(busy)
                .accessibilityLabel(showAccessKey ? "Ocultar chave" : "Mostrar chave")
            }
            .padding(.leading, 15)
            .padding(.trailing, 3)
            .frame(height: fieldHeight)
            .background(Color.black.opacity(0.65),
                        in: RoundedRectangle(cornerRadius: fieldCornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: fieldCornerRadius)
                    .strokeBorder(accessFieldFocused ? Color(white: 0.44) :
                                  externalThinOutline, lineWidth: 0.9)
            }

            Button(action: submit) {
                HStack(spacing: 10) {
                    if busy {
                        ProgressView().tint(.white)
                        Text("VALIDANDO")
                            .font(.system(.subheadline, design: .rounded).weight(.heavy))
                            .tracking(1.0)
                    } else {
                        Image(systemName: "lock.open.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .accessibilityHidden(true)
                        Text("LIBERAR ACESSO")
                            .font(.system(.subheadline, design: .rounded).weight(.heavy))
                            .tracking(1.0)
                    }
                }
                .foregroundStyle(Color.white.opacity(canSubmitAccessKey || busy ? 1 : 0.64))
                .frame(maxWidth: .infinity, minHeight: submitHeight)
                .background {
                    Capsule()
                        .fill(LinearGradient(
                            colors: canSubmitAccessKey || busy
                                ? [Color(red: 0.94, green: 0.10, blue: 0.18),
                                   Color(red: 0.57, green: 0.025, blue: 0.10)]
                                : [Color(red: 0.60, green: 0.13, blue: 0.16),
                                   Color(red: 0.48, green: 0.07, blue: 0.105)],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                        .opacity(canSubmitAccessKey || busy ? 1 : 0.78)
                }
                .overlay {
                    Capsule()
                        .strokeBorder(externalThinOutline, lineWidth: 0.9)
                }
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!canSubmitAccessKey)
            .accessibilityIdentifier("loginSubmitButton")
            .padding(.top, submitTopSpacing)

            if !message.isEmpty {
                avisoLogin
                    .padding(.top, 2)
                    .accessibilityIdentifier("loginFeedback")
            }

            if let contact = URL(string: "https://wa.me/5521979011092") {
                Link(destination: contact) {
                    HStack(spacing: 7) {
                        Image(systemName: "bubble.left")
                            .font(.system(size: 13, weight: .semibold))
                            .accessibilityHidden(true)
                        Text("Adquirir acesso")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(Color(red: 1, green: 0.76, blue: 0.77))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Adquirir acesso pelo WhatsApp")
                .padding(.top, message.isEmpty ? -6 : 0)
            }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.top, cardTopInset)
        .padding(.bottom, cardBottomInset)
        .frame(maxWidth: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 22)
                .fill(Color(white: 0.075).opacity(0.64))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 22)
                .strokeBorder(externalThinOutline, lineWidth: 0.9)
                .allowsHitTesting(false)
        }

    }

    private var holidayActivityBadge: some View {
        ExternalActiveUsersBadge(count: activeUsersText, identifier: "loginActiveUsersCounter")
            .scaleEffect(1.08)
            .padding(4)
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
            message = "Não foi possível identificar o dispositivo."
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
                    message = "O servidor não retornou um prazo de validade válido."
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
                message = "Atualize o servidor para ativar a proteção dos arquivos."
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
                message = "A sincronização de chaves está indisponível. Atualize o servidor."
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
                message = error is URLError ? "Falha na conexão. Tente novamente." : "Não foi possível concluir a validação. Tente novamente."
            }
        }
    }
}

// Decorative, self-contained theme. It has no network, filesystem or device-access logic.
public struct ForestVisualTheme: View {
    public enum Screen: Equatable {
        case login
        case files
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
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

                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion || scenePhase != .active)) { timeline in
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

// Real UIKit text field and system edit menu (iOS 16+).
@MainActor
private struct NativeLoginKeyField: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    let busy: Bool
    let secure: Bool
    let clipboardVersion: Int?
    let submit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.font = .monospacedSystemFont(ofSize: 15, weight: .semibold)
        field.textColor = .white
        field.tintColor = UIColor(red: 1, green: 0.2, blue: 0.28, alpha: 1)
        field.attributedPlaceholder = NSAttributedString(
            string: "Insira sua chave",
            attributes: [
                .foregroundColor: UIColor(white: 0.62, alpha: 1),
                .font: UIFont.systemFont(ofSize: 15, weight: .medium)
            ]
        )
        field.isSecureTextEntry = secure
        field.clearsOnBeginEditing = false
        field.adjustsFontSizeToFitWidth = true
        field.minimumFontSize = 11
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
        if field.isSecureTextEntry != secure {
            // Keep the binding and insertion point when changing visibility.
            let selection = field.selectedTextRange.map { range in
                (field.offset(from: field.beginningOfDocument, to: range.start),
                 field.offset(from: field.beginningOfDocument, to: range.end))
            }
            field.isSecureTextEntry = secure
            field.text = nil
            field.text = text
            if let selection,
               let start = field.position(from: field.beginningOfDocument, offset: selection.0),
               let end = field.position(from: field.beginningOfDocument, offset: selection.1) {
                field.selectedTextRange = field.textRange(from: start, to: end)
            }
        } else if field.text != text {
            field.text = text
        }
        field.isEnabled = !busy
        // Never focus the field because the clipboard contains text.
        // The paste offer is available only during user-initiated editing.
        if field.isFirstResponder, let version = clipboardVersion, text.isEmpty, !busy {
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

        func textFieldDidBeginEditing(_ textField: UITextField) {
            parent.focused = true
            if let version = parent.clipboardVersion, (textField.text ?? "").isEmpty, !parent.busy {
                offerPaste(on: textField, version: version)
            }
        }
        func textFieldDidEndEditing(_ textField: UITextField) { parent.focused = false }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            textField.resignFirstResponder()
            parent.submit()
            return false
        }

        func offerPaste(on field: UITextField, version: Int) {
            guard field.isFirstResponder, offeredVersion != version else { return }
            offeredVersion = version
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self, weak field] in
                guard let self, let field else { return }
                guard self.parent.clipboardVersion == version, !self.parent.busy,
                      field.window != nil, (field.text ?? "").isEmpty,
                      UIPasteboard.general.hasStrings else { return }
                guard field.isFirstResponder else { return }
                // Wait for the user-opened keyboard and the field's final position.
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
