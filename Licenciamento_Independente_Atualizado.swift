import SwiftUI
import UIKit
import Security
import CryptoKit

struct LicenseExpiryKey: EnvironmentKey {
    static let defaultValue: Date? = nil
}

extension EnvironmentValues {
    var licenseExpiry: Date? {
        get { self[LicenseExpiryKey.self] }
        set { self[LicenseExpiryKey.self] = newValue }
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

    @State private var key = ""
    @State private var authorized = false
    @State private var expiryDate: Date?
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

    @State private var initialSyncBusy = false
    @State private var attemptedSyncKeys: Set<String> = []
    private let initialSync: (() async throws -> Void)?
    private let content: () -> Content
    private let endpoint = URL(string: "https://teus7x-api.teus7x.workers.dev/validate")!
    private let statsEndpoint = URL(string: "https://teus7x-api.teus7x.workers.dev/stats")!

    init(initialSync: (() async throws -> Void)? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.initialSync = initialSync
        self.content = content
    }

    // Para aplicativos independentes: o callback deve retornar somente após
    // a sincronização bem-sucedida de documentos legítimos.
    @MainActor private func syncOnce(_ value: String) async {
        guard let initialSync = initialSync, !initialSyncBusy else { return }
        let digest = SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
        let marker = "license.initialSync.v1." + digest
        guard !UserDefaults.standard.bool(forKey: marker), !attemptedSyncKeys.contains(marker) else { return }
        attemptedSyncKeys.insert(marker)
        initialSyncBusy = true
        defer { initialSyncBusy = false }
        do {
            try await initialSync()
            UserDefaults.standard.set(true, forKey: marker)
        } catch {
            // Não registrar sucesso quando a operação falhar.
        }
    }

    private struct ValidationRequest: Encodable {
        let key: String
        let device: String
    }

    private struct ValidationResponse: Decodable {
        let valido: Bool?
        let expires: Double?
        let erro: String?
        let motivo: String?
    }

    private struct StatsResponse: Decodable {
        let activeUsers: Int?
        let active_users: Int?
        let totalActive: Int?
    }

    var body: some View {
        Group {
            if authorized {
                content()
                    .environment(\.licenseExpiry, expiryDate)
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

    private var loginScreen: some View {
        GeometryReader { geometry in
            ZStack {
                TeusOrbitalSky()
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 30) {
                        orbitalLogo(min(geometry.size.width * 0.54, 220))
                        VStack(spacing: 14) {
                            VStack(spacing: 6) {
                                Text("LICENÇA").font(.system(size: 32, weight: .heavy, design: .rounded))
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
            let (data, response) = try await URLSession.shared.data(from: statsEndpoint)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                activeUsersText = "--"
                return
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
        guard !busy, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        message = ""
        motivoLogin = ""
        busy = true
        defer { busy = false }

        guard let deviceID = PersistentLicenseDevice.identifier() else {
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
                motivoLogin = result.motivo ?? ""
                if ["blocked", "expired", "frozen", "invalid"].contains(motivoLogin) { savedKey = "" }
                switch motivoLogin {
                case "blocked": message = "Chave bloqueada"
                case "expired": message = "Chave expirada"
                case "frozen", "paused": message = "Chave pausada"
                case "invalid": message = "Chave inválida"
                default: message = result.erro ?? "Não foi possível validar a chave."
                }
                return
            }

            guard let expiresMilliseconds = result.expires,
                  expiresMilliseconds.isFinite,
                  expiresMilliseconds > 0 else {
                authorized = false
                expiryDate = nil
                savedKey = ""
                message = "O servidor não retornou uma validade válida."
                return
            }

            let deadline = Date(timeIntervalSince1970: expiresMilliseconds / 1000)
            guard deadline > Date() else {
                authorized = false
                expiryDate = nil
                savedKey = ""
                motivoLogin = "expired"
                message = "Chave expirada"
                return
            }

            expiryDate = deadline
            savedKey = value
            key = value
            message = ""
            authorized = true
            await syncOnce(value)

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

private enum PersistentLicenseDevice {
    @MainActor static func identifier() -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "app.license.device", kSecAttrAccount as String: "identifier"]
        var read = query
        read[kSecReturnData as String] = true
        read[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(read as CFDictionary, &result)
        if status == errSecSuccess {
            guard let data = result as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }
        guard status == errSecItemNotFound else { return nil }
        guard let value = UIDevice.current.identifierForVendor?.uuidString else { return nil }
        var item = query
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let added = SecItemAdd(item as CFDictionary, nil)
        if added == errSecDuplicateItem { return identifier() }
        return added == errSecSuccess ? value : nil
    }
}
