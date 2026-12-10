import SwiftUI
import UIKit

struct LicenseExpiryKey: EnvironmentKey {
    static let defaultValue: Date? = nil
}

extension EnvironmentValues {
    var licenseExpiry: Date? {
        get { self[LicenseExpiryKey.self] }
        set { self[LicenseExpiryKey.self] = newValue }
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
    @State private var activeUsers: Int?

    private let content: () -> Content
    private let endpoint = URL(string: "https://teus7x-api.ms6719987.workers.dev/validate")!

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
        let erro: String?
    }

    var body: some View {
        Group {
            if authorized {
                content().environment(\.licenseExpiry, expiryDate)
            } else {
                loginScreen
            }
        }
        .task {
            key = savedKey
            if !savedKey.isEmpty {
                await validate(savedKey)
            }
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 30_000_000_000)
                } catch {
                    return
                }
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
                    message = "Key expirada"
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
            if phase == .active && authorized && !busy {
                Task { await validate(savedKey) }
            }
        }
    }

    private let accent = Color(red: 1, green: 0.025, blue: 0.035)
    private let buttonRed = Color(red: 0.64, green: 0.012, blue: 0.025)

    // The public statistics route must be provided by the licensing server.
    private var statsEndpoint: URL {
        if let configured = Bundle.main.object(forInfoDictionaryKey: "TeusActiveUsersURL") as? String,
           let url = URL(string: configured), url.scheme == "https", url.host != nil {
            return url
        }
        return endpoint.deletingLastPathComponent().appendingPathComponent("stats")
    }

    private struct StatsResponse: Decodable {
        let activeUsers: Int?
        let active_users: Int?
        let usuariosAtivos: Int?

        var count: Int? {
            guard let value = activeUsers ?? active_users ?? usuariosAtivos, value >= 0 else { return nil }
            return value
        }
    }

    private var loginScreen: some View {
        GeometryReader { geometry in
            let controlWidth = min(geometry.size.width * 0.89, 440)
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 24)
                    loginBrand
                        .padding(.bottom, 28)
                    loginPanel
                        .frame(width: controlWidth)
                    if !message.isEmpty {
                        Text(message)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .padding(10)
                            .frame(width: controlWidth)
                            .padding(.top, 8)
                    }
                    loginFooter
                        .frame(width: controlWidth)
                        .padding(.top, 28)
                    Spacer(minLength: 24)
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: geometry.size.height)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(Color.black.ignoresSafeArea())
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .task {
            while !Task.isCancelled {
                if scenePhase == .active { await refreshActiveUsers() }
                do {
                    try await Task.sleep(nanoseconds: 30_000_000_000)
                } catch { return }
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { Task { await refreshActiveUsers() } }
        }
    }

    private var loginBrand: some View {
        VStack(spacing: 24) {
            Image(systemName: "crown.fill")
                .font(.system(size: 53, weight: .bold))
                .foregroundStyle(.white)
                .shadow(color: accent.opacity(0.45), radius: 16)
                .accessibilityHidden(true)
            Text("EXTERNAL")
                .font(.system(size: 33, weight: .black, design: .rounded))
                .tracking(5)
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Text("ENTRAR NA SUA CONTA")
                .font(.system(size: 12, weight: .medium))
                .tracking(2.7)
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .padding(.horizontal, 20)
        .accessibilityElement(children: .combine)
    }

    private var loginPanel: some View {
        VStack(spacing: 12) {
            HStack(spacing: 16) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
                TextField("", text: $key, prompt: Text("Key").foregroundColor(.gray))
                    .font(.system(size: 16, weight: .regular))
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled(true)
                    .foregroundColor(.white)
                    .tint(accent)
                    .submitLabel(.go)
                    .disabled(busy)
                    .accessibilityLabel("Insira sua key")
                    .onSubmit { submit() }
            }
            .padding(.horizontal, 18)
            .frame(height: 49)
            .background(Color(white: 0.075), in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))

            Button(action: submit) {
                HStack(spacing: 10) {
                    Text(busy ? "VALIDANDO" : "ENTRAR")
                        .font(.system(size: 16, weight: .bold))
                        .tracking(2.5)
                    Spacer(minLength: 8)
                    if busy {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "arrow.right")
                            .font(.system(size: 21, weight: .semibold))
                    }
                }
                .padding(.horizontal, 20)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 53)
                .background {
                    RoundedRectangle(cornerRadius: 15)
                        .fill(LinearGradient(colors: [Color(red: 1, green: 0.23, blue: 0.32), buttonRed], startPoint: .leading, endPoint: .trailing))
                }
            }
            .buttonStyle(.plain)
            .disabled(busy || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .opacity(busy ? 0.75 : 1)
        }
        .padding(18)
        .background(Color.black, in: RoundedRectangle(cornerRadius: 25))
        .overlay(RoundedRectangle(cornerRadius: 25).strokeBorder(accent, lineWidth: 1))
    }

    private var loginFooter: some View {
        HStack(spacing: 17) {
            Image(systemName: "person.3.fill")
                .font(.system(size: 37, weight: .bold))
                .foregroundStyle(accent)
                .accessibilityHidden(true)
            Rectangle()
                .fill(Color.white.opacity(0.7))
                .frame(width: 1, height: 38)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("USUÁRIOS ATIVOS")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Text(activeUsers.map { $0.formatted() } ?? "—")
                    .font(.system(size: 30, weight: .black, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(activeUsers.map { "Usuários ativos: \($0)" } ?? "Usuários ativos: indisponível")
    }

    @MainActor
    private func refreshActiveUsers() async {
        do {
            var request = URLRequest(url: statsEndpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
            request.httpMethod = "GET"
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard !Task.isCancelled else { return }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                activeUsers = nil
                return
            }
            activeUsers = try JSONDecoder().decode(StatsResponse.self, from: data).count
        } catch {
            if !Task.isCancelled { activeUsers = nil }
        }
    }

    private func submit() {
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !value.isEmpty else { return }
        Task { await validate(value) }
    }

    @MainActor
    private func validate(_ value: String) async {
        guard !busy else { return }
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

            let result = try JSONDecoder().decode(ValidationResponse.self, from: data)

            guard http.statusCode == 200, result.valido == true else {
                authorized = false
                expiryDate = nil
                savedKey = ""
                message = result.erro ?? "Key inválida, bloqueada ou vinculada a outro dispositivo."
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
                message = "Key expirada."
                return
            }

            expiryDate = deadline
            savedKey = value
            key = value
            message = ""
            authorized = true
        } catch {
            authorized = false
            expiryDate = nil
            message = "Não foi possível verificar a Key. Verifique sua conexão e tente novamente."
        }
    }
}
