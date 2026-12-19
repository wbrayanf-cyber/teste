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
    }

    private struct ValidationResponse: Decodable {
        let valido: Bool?
        let expires: Double?
        let lifetime: Bool?
        let erro: String?
        let motivo: String?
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
            await refreshStats()
            if !savedKey.isEmpty {
                await validate(savedKey)
            }
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 30_000_000_000)
                } catch {
                    return
                }
                await refreshStats()
                if scenePhase == .active && authorized && !busy {
                    await validate(savedKey)
                }
            }
        }
        // Uma única conexão para arquivos e avisos de nova versão.
        // Continua ativa mesmo se o dashboard for substituído pelo aviso.
        .task(id: authorized && scenePhase == .active) {
            guard authorized, scenePhase == .active else { return }
            await monitorSyncEvents()
        }
        .task(id: expiryDate) {
            guard let deadline = expiryDate else { return }
            while !Task.isCancelled {
                if Date() >= deadline {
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
                    await refreshStats()
                    if authorized && !busy {
                        await validate(savedKey)
                    }
                }
            }
        }
    }


    @MainActor
    private func monitorSyncEvents() async {
        let endpoint = URL(string: "wss://sync-3105.teus7x.workers.dev/ws")!
        var delay: UInt64 = 2
        var connectedOnce = false

        while authorized && scenePhase == .active && !Task.isCancelled {
            let socket = URLSession.shared.webSocketTask(with: endpoint)
            socket.resume()
            do {
                try await withTaskCancellationHandler(operation: {
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                        socket.sendPing { error in
                            if let error = error { continuation.resume(throwing: error) }
                            else { continuation.resume() }
                        }
                    }
                    guard !Task.isCancelled else { return }
                    delay = 2
                    if connectedOnce {
                        // Após uma perda de conexão, confira alterações perdidas uma vez.
                        NotificationCenter.default.post(name: .sync3105CatalogChanged, object: nil)
                        await refreshStats()
                    }
                    connectedOnce = true

                    while !Task.isCancelled {
                        let message = try await socket.receive()
                        guard !Task.isCancelled else { return }
                        let data: Data
                        switch message {
                        case .string(let value): data = Data(value.utf8)
                        case .data(let value): data = value
                        @unknown default: continue
                        }
                        guard let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                              let type = event["type"] as? String else { continue }
                        switch type {
                        case "catalog_changed":
                            NotificationCenter.default.post(name: .sync3105CatalogChanged, object: nil)
                        case "app_update_changed":
                            // Nenhum link ou credencial passa pelo WebSocket.
                            // Busque a publicação autenticada apenas quando houver evento.
                            await refreshStats()
                        default: break
                        }
                    }
                }, onCancel: {
                    socket.cancel(with: .goingAway, reason: nil)
                })
            } catch {
                if !Task.isCancelled { log("WebSocket 3105: reconectando") }
            }
            socket.cancel(with: .goingAway, reason: nil)
            guard !Task.isCancelled, authorized, scenePhase == .active else { return }
            do { try await Task.sleep(nanoseconds: delay * 1_000_000_000) }
            catch { return }
            delay = min(delay * 2, 60)
        }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceOrbitalMotion
    @Environment(\.scenePhase) private var orbitalPhase

    private var orbitalPaused: Bool {
        reduceOrbitalMotion || orbitalPhase != .active
    }

    private func orbitalLights(_ d: CGFloat, time: Double) -> some View {
        ZStack {
            Ellipse().stroke(Color.red, lineWidth: 0.9)
            ForEach(0..<3, id: \.self) { i in
                let angle = time * (2.0 * Double.pi / 8.0) + Double(i) * (2.0 * Double.pi / 3.0)
                Circle().fill(Color.white).frame(width: 5, height: 5)
                    .shadow(color: .red, radius: 3)
                    .shadow(color: .red, radius: 6)
                    .offset(x: d * 0.8 * CGFloat(cos(angle)), y: d * 0.25 * CGFloat(sin(angle)))
            }
        }
        .frame(width: d * 1.6, height: d * 0.5)
        .shadow(color: .red, radius: 5)
        .rotationEffect(.degrees(-28))
    }

    private func orbitalLogo(_ d: CGFloat) -> some View {
        ZStack {
            Image("LoginBrand").resizable().scaledToFill()
                .frame(width: d, height: d).clipShape(Circle())
                .overlay(Circle().stroke(Color.red.opacity(0.65), lineWidth: 0.7))
                .shadow(color: .red.opacity(0.25), radius: 20)
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: orbitalPaused)) { tick in
                orbitalLights(d, time: reduceOrbitalMotion ? 0.0 : tick.date.timeIntervalSinceReferenceDate)
            }
        }
        .accessibilityHidden(true)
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
            ZStack {
                TeusOrbitalSky()
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 30) {
                        orbitalLogo(min(geometry.size.width * 0.54, 220))
                        VStack(spacing: 14) {
                            VStack(spacing: 6) {
                                Text("EXTERNAL").font(.system(size: 32, weight: .heavy, design: .rounded))
                                    .foregroundColor(.red)
                                Text("Entrar na sua conta").foregroundColor(.white.opacity(0.9))
                            }
                        HStack(spacing: 14) {
                            Image(systemName: "key.fill")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundColor(Color(red: 1, green: 0.22, blue: 0.26))

                            TextField("Sua chave", text: $key)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled(true)
                                .foregroundColor(.white)
                                .disabled(busy)
                                .onSubmit { submit() }
                        }
                        .padding(.horizontal, 18)
                        .frame(height: 56)
                        .background(Color(red: 0.07, green: 0.07, blue: 0.08).opacity(0.92))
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

                            .frame(maxWidth: 232, minHeight: 44)
                            .foregroundColor(.white)
                            .background(Capsule().fill(Color.red))
                            .overlay(Capsule().stroke(Color.clear, lineWidth: 0))
                        }
                        .disabled(busy || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        if !message.isEmpty { avisoLogin }
                        }
                        .frame(maxWidth: 310)
                        .padding(.vertical, 6)
                        .background(Color.clear)
                        HStack(spacing: 6) {
                            Image(systemName: "key.fill")
                                .font(.system(size: 12, weight: .bold))
                                .rotationEffect(.degrees(-45))
                                .foregroundStyle(Color(red: 0.24, green: 0.82, blue: 0.37))
                                .accessibilityHidden(true)
                            Text(activeUsersText)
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
                        .accessibilityIdentifier("loginActiveUsersCounter")
                    }
                    .padding(20)
                    .frame(maxWidth: 440, minHeight: geometry.size.height)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .preferredColorScheme(.dark)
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
        defer { busy = false }

        guard let deviceID = UIDevice.current.identifierForVendor?.uuidString else {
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

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw URLError(.badServerResponse)
            }

            if http.statusCode >= 500 || http.statusCode == 429 {
                authorized = false
                expiryDate = nil
                motivoLogin = "network"
                message = "Servidor indisponível. Tente novamente em instantes."
                return
            }
            let result = try JSONDecoder().decode(ValidationResponse.self, from: data)

            guard http.statusCode == 200, result.valido == true else {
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
                    authorized = false
                    expiryDate = nil
                    savedKey = ""
                    message = "O servidor não retornou uma validade válida."
                    return
                }

                let expiration = Date(timeIntervalSince1970: expiresMilliseconds / 1000)
                guard expiration > Date() else {
                    authorized = false
                    expiryDate = nil
                    savedKey = ""
                    motivoLogin = "expired"
                    message = "Chave expirada"
                    return
                }
                deadline = expiration
            }

            let acessoAnterior = authorized && availableUpdate?.required != true
            checkUpdate(data)
            let primeiraValidacao = !acessoAnterior && availableUpdate?.required != true
            expiryDate = deadline
            savedKey = value
            key = value
            message = ""
            authorized = true
            if primeiraValidacao {
                await RecursosOnlineSync.shared.atualizar(projeto: "3105", key: value, device: deviceID, manual: false)
            }
        } catch {
            authorized = false
            expiryDate = nil
            motivoLogin = "network"
            message = error is URLError ? "Falha de conexão. Tente novamente." : "Resposta inválida do servidor. Tente novamente."
        }
    }
}

struct TeusOrbitalSky: View {
    var showTopGlow: Bool = true
    @Environment(\.accessibilityReduceMotion) private var reduceOrbitalMotion
    @Environment(\.scenePhase) private var orbitalPhase

    private var orbitalPaused: Bool {
        reduceOrbitalMotion || orbitalPhase != .active
    }

    var body: some View {
        // O GeometryReader ignora a safe area para calcular a área real da tela.
        // Assim o Canvas recebe largura e altura completas, inclusive atrás das barras.
        GeometryReader { geometry in
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: orbitalPaused)) { tick in
                let t = reduceOrbitalMotion ? 0.0 : tick.date.timeIntervalSinceReferenceDate
                Canvas { context, size in
                    guard size.width > 0, size.height > 0 else { return }
                    for i in 1...220 {
                        let seed = Double(i)
                        let speed = Double(8 + i % 21)
                        let start = Double((i * 137) % 293) / 293.0 * Double(size.width)
                        let x = (start + speed * t).truncatingRemainder(dividingBy: Double(size.width))
                        let base = Double((i * i * 29 + i * 83) % 997) / 997.0
                        let y = base * Double(size.height) + 9.0 * sin(t * 0.6 + seed)
                        let pulse = 0.5 + 0.5 * sin(t * 2.0 + seed)
                        let radius: CGFloat = i % 7 == 0 ? 1.55 : 0.85
                        let rect = CGRect(x: CGFloat(x)-radius, y: CGFloat(y)-radius,
                                          width: radius*2, height: radius*2)
                        if i % 7 == 0 {
                            context.fill(Path(ellipseIn: rect.insetBy(dx: -2, dy: -2)),
                                         with: .color(Color.red.opacity(0.16 * pulse)))
                        }
                        context.fill(Path(ellipseIn: rect), with: .color(Color.red.opacity(0.35 + 0.65 * pulse)))
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
                .background {
                    RadialGradient(
                        colors: [showTopGlow ? Color(red: 0.29, green: 0, blue: 0.03) : Color.black, .black],
                        center: .top,
                        startRadius: 0,
                        endRadius: 460
                    )
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .ignoresSafeArea(.all)
        .background(Color.black.ignoresSafeArea())
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
