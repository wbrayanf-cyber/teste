// Chat UI — independent of the app's other tools.
import SwiftUI
import Foundation
import UIKit
import AVFoundation
import PhotosUI
import ImageIO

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
            error = "Esse início de aviso é reservado para a moderação."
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
        guard !key.isEmpty, !device.isEmpty else { error = "Entre com uma Key válida antes de abrir o chat."; return }
        var nextRefresh = Date.distantPast
        while !Task.isCancelled && !stopped && generation == id {
            do {
                if token.isEmpty || expiry - Date().timeIntervalSince1970 * 1000 < 60000 {
                    disconnect(); try await authenticate()
                    nextRefresh = .distantPast
                }
                try checkCurrent(id)
                busy = false
                if profile != nil {
                    if socket == nil {
                        connect()
                        nextRefresh = .distantPast
                    }
                    if Date() >= nextRefresh {
                        try await refresh()
                        nextRefresh = Date().addingTimeInterval(25)
                    }
                }
                // Check the socket more often, without increasing HTTP polling.
                try await Task.sleep(nanoseconds: 3_000_000_000)
            } catch is CancellationError { return }
            catch {
                guard !Task.isCancelled, generation == id, !stopped else { return }
                self.error = error.localizedDescription; busy = false; disconnect(); token = ""; ready = false
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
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
            if socket == nil { connect() }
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
        guard data.count <= 135000 else { error = "Áudio muito grande. Grave uma mensagem mais curta."; return false }
        return await sendPayload(["kind":"audio", "audio":data.base64EncodedString(), "duration":String(duration)])
    }
    func sendPhoto(_ data: Data) async -> Bool {
        guard data.count <= 240000 else { error = "Foto muito grande."; return false }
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
            error = "Reconectando ao chat. Tente enviar novamente em instantes."; return false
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
        var req = URLRequest(url: url); req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let ws = URLSession.shared.webSocketTask(with: req); socket = ws; ws.resume()
        listener = Task { [weak self] in
            while !Task.isCancelled {
                do { _ = try await ws.receive(); guard let self, self.socket === ws, !self.stopped else { return }; self.connected = true; try await self.refresh() }
                catch {
                    guard let self, self.socket === ws else { return }
                    ws.cancel(with: .goingAway, reason: nil)
                    self.socket = nil; self.listener = nil; self.connected = false
                    return
                }
            }
        }
    }
    private func disconnect() { listener?.cancel(); listener = nil; socket?.cancel(with: .goingAway, reason: nil); socket = nil; connected = false }
    func stop() {
        generation = UUID(); stopped = true; disconnect()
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
        guard granted else { error = "Permita o microfone nos Ajustes do iPhone."; return }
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
        if let file { if let bytes = try? Data(contentsOf:file), !bytes.isEmpty, bytes.count <= 135000 { draft = bytes; duration = elapsed } else { error = "Não foi possível salvar o áudio. Grave novamente." }; try? FileManager.default.removeItem(at:file) }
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
                guard p.play() else { throw TCError(message:"Não foi possível reproduzir.") }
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
    @AppStorage("license.savedKey") private var savedKey = ""
    @StateObject private var model = TCModel()
    @StateObject private var voice = TCVoice()
    @Environment(\.scenePhase) private var scenePhase
    @State private var draft = ""
    @State private var name = ""
    @State private var showProfile = false
    @State private var showAdmin = false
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
        .overlay(RoundedRectangle(cornerRadius:9).stroke(Color(white:0.24),lineWidth:0.7)).overlay(alignment:.leading) { Capsule().fill(Color.gray).frame(width:3) }
    }

    private func timeLabel(_ m:TCMessage) -> some View {
                HStack(spacing:4) {
                    Text(Date(timeIntervalSince1970:m.created/1000),style:.time)
                    if m.mine { Image(systemName:"checkmark").accessibilityLabel("Enviada") }
                }.font(.caption).monospacedDigit().foregroundStyle(Color.white.opacity(0.82))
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
            Image("LoginBrand").resizable().scaledToFill().frame(width:38,height:38)
                .clipShape(Circle()).padding(2).overlay(Circle().stroke(accent,lineWidth:1.5))
            VStack(alignment:.leading,spacing:3) {
                Text("Teus7x Chat").font(.system(.headline,design:.rounded).weight(.bold)).lineLimit(1).minimumScaleFactor(0.75)
                HStack(spacing:5) {
                    Circle().fill(model.connected ? Color.green : Color.orange).frame(width:7,height:7)
                    Text(model.connected ? "\(model.online) online" : "Conectando…")
                        .font(.caption).foregroundStyle(ink.opacity(0.7)).lineLimit(1)
                }
            }
            Spacer(minLength:0)
            Menu {
                Button { useLight.toggle() } label: {
                    Label(useLight ? "Tema escuro":"Tema claro",systemImage:useLight ? "moon.fill":"sun.max.fill")
                }
                if model.isAdmin {
                    Button { adminPin = model.pin; showAdmin = true } label: {
                        Label("Painel ADMIN",systemImage:"checkmark.shield.fill")
                    }
                }
            } label: {
                Image(systemName:"ellipsis").font(.headline).frame(width:38,height:44)
            }.accessibilityLabel("Opções do chat")
            Button { name = model.profile?.name ?? ""; avatarDraft = nil; avatarSelection = nil; showProfile = true } label: {
                avatarView(model.profile?.avatar, name:model.profile?.name ?? "", color:accent, size:34).frame(width:44,height:44)
            }.accessibilityLabel("Meu perfil")
        }
        .foregroundStyle(ink).padding(.horizontal,10).padding(.vertical,8)
        .background(useLight ? Color.white : Color.black)
        .overlay(alignment:.bottom) { Divider() }
    }

    private var conversation: some View {
        let messages = model.messages
        return ScrollView {
            LazyVStack(spacing:7) {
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
        .background { TCConversationWallpaper(light:useLight) }
    }

    var body: some View {
        VStack(spacing:0) {
            header
            if !model.pin.isEmpty {
                HStack(spacing:12) {
                    Image(systemName:"pin.fill").foregroundStyle(accent).frame(width:34,height:34).background(accent.opacity(0.12),in:Circle())
                    VStack(alignment:.leading,spacing:3) {
                        Text("AVISO FIXADO").font(.system(size:10,weight:.bold)).tracking(1.1).foregroundStyle(accent)
                        Text(model.pin).font(.subheadline).foregroundStyle(Color.white).frame(maxWidth:.infinity,alignment:.leading)
                    }
                }.padding(12).background(Color(white:0.205),in:RoundedRectangle(cornerRadius:16)).overlay(RoundedRectangle(cornerRadius:16).stroke(Color(white:0.24),lineWidth:0.8)).padding(.horizontal,12).padding(.top,8)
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
                            TextField(replyTarget == nil ? "Mensagem" : "Sua resposta",text:$draft,axis:.vertical).focused($composing).lineLimit(1...4)
                                .font(.body).foregroundStyle(ink).padding(.leading,15).padding(.vertical,10)
                            Button { composing = false; showEmoji.toggle(); showStickers = false } label: {
                                Image(systemName:showEmoji ? "xmark.circle":"face.smiling").font(.system(size:22)).frame(width:44,height:44)
                                    .foregroundStyle(showEmoji ? accent : ink.opacity(0.65))
                            }.accessibilityLabel("Emojis")
                        }.background(bubble,in:RoundedRectangle(cornerRadius:22,style:.continuous))
                         .overlay(RoundedRectangle(cornerRadius:22,style:.continuous).stroke(ink.opacity(0.07)))
                        if replyTarget == nil && draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                            Button { showEmoji = false; showStickers = false; Task { await voice.begin() } } label: { Image(systemName:"mic.fill").font(.system(size:20,weight:.semibold)).foregroundStyle(.white).frame(width:46,height:46).background(ruby,in:Circle()).shadow(color:accent.opacity(0.22),radius:6,y:3) }.disabled(voice.permissionPending || model.sending).accessibilityLabel("Gravar áudio")
                        } else {
                            Button { sendReply() } label: { Image(systemName:"paperplane.fill").font(.system(size:20,weight:.semibold)).foregroundStyle(.white).frame(width:46,height:46).background(ruby,in:Circle()).shadow(color:accent.opacity(0.22),radius:6,y:3) }.disabled(model.sending || draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty).accessibilityLabel("Enviar mensagem")
                        }
                    }.padding(.horizontal,12).padding(.vertical,10).background(canvas).overlay(alignment:.top) { Divider() }
                }
            }
            }
        }.background(canvas.ignoresSafeArea()).preferredColorScheme(useLight ? .light:.dark)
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
            .sheet(isPresented:$showAdmin) {
                TCAdminPanel(model:model, pin:$adminPin, notice:$adminNotice, confirmClear:$confirmClear)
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
            .padding(.horizontal,10).padding(.vertical,6)
            .background {
                let shape = RoundedRectangle(cornerRadius:14,style:.continuous)
                if m.mine {
                    shape.fill(Color(red:0.025,green:0.42,blue:0.265))
                } else if highlightAdmin {
                    shape.fill(ruby)
                } else {
                    shape.fill(Color(white:0.205)).overlay(shape.stroke(Color(white:0.28),lineWidth:0.65))
                }
                
            }
            .shadow(color:Color.black.opacity(0.08),radius:4,y:2)
            .frame(maxWidth:285,alignment:m.mine ? .trailing:.leading)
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

private struct TCAdminPanel: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: TCModel
    @Binding var pin: String
    @Binding var notice: String
    @Binding var confirmClear: Bool
    var body: some View {
        NavigationStack {
            List {
                if model.isAdmin {
                    Section("Permissões do chat") {
                        Button {
                            Task { await model.updateNotice(model.pin, closed: !model.chatClosed) }
                        } label: {
                            Label(model.chatClosed ? "Reabrir chat" : "Fechar chat para clientes",
                                  systemImage:model.chatClosed ? "lock.open.fill" : "lock.fill")
                        }
                        Text(model.chatClosed ? "Somente administradores podem enviar mensagens." : "Clientes podem enviar mensagens.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section("Aviso fixado") {
                        TextField("Aviso",text:$pin,axis:.vertical)
                        Button("Fixar aviso") { Task { await model.updateNotice(pin, closed:model.chatClosed) } }
                        Button("Remover aviso") { Task { if await model.updateNotice("", closed:model.chatClosed) { pin = "" } } }
                    }
                    Section("Mensagem oficial") {
                        TextField("Mensagem do ADMIN",text:$notice,axis:.vertical)
                        Button("Enviar como ADMIN") { Task { if await model.adminAction("send",["text":notice]) { notice = "" } } }.disabled(notice.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    }
                    Section("Usuários") {
                        Button("Atualizar usuários") { Task { await model.loadAdminUsers() } }
                        ForEach(model.adminUsers) { user in
                            VStack(alignment:.leading,spacing:8) {
                                Text(user.name).font(.headline)
                                Text(user.banned == 1 ? "Banido" : user.muted_until > Date().timeIntervalSince1970*1000 ? "Silenciado" : "Liberado").font(.caption).foregroundStyle(.secondary)
                                HStack {
                                    Button(user.banned == 1 ? "Desbanir":"Banir",role:user.banned == 1 ? nil:.destructive) { Task { await model.adminAction("moderate",["id":user.id,"action":user.banned == 1 ? "unban":"ban"]) } }.buttonStyle(.borderless)
                                    Spacer()
                                    Button(user.muted_until > Date().timeIntervalSince1970*1000 ? "Reativar":"Silenciar 1h") { Task { await model.adminAction("moderate",["id":user.id,"action":user.muted_until > Date().timeIntervalSince1970*1000 ? "unmute":"mute"]) } }.buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                    Section { Button("Limpar chat",role:.destructive) { confirmClear = true } }
                } else { Text("Acesso restrito ao ADMIN.") }
                if !model.error.isEmpty { Text(model.error).foregroundStyle(.red).font(.caption) }
            }.disabled(model.sending).navigationTitle("Painel ADMIN").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Fechar") { dismiss() } } }
                .task { await model.loadAdminUsers() }
                .alert("Limpar todas as mensagens?",isPresented:$confirmClear) {
                    Button("Cancelar",role:.cancel) {}
                    Button("Limpar",role:.destructive) { Task { await model.adminAction("clear",["confirm":"LIMPAR"]) } }
                } message: { Text("Esta ação apaga o histórico e as mídias das mensagens para todos. Os perfis e o aviso fixado são preservados.") }
        }.tint(.red)
    }
}


// MARK: - ChatGPT-style entry screen shown before the license gate
struct ChatGPTHomeView: View {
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


    private func send() {
        let message = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, !loading else { return }
        do {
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


private struct TCConversationWallpaper: View {
    let light: Bool
    private static let icons = [
        "gamecontroller", "star", "paperplane", "bubble.left", "crown",
        "bolt", "message", "sparkles", "headphones", "heart",
        "music.note", "moon.stars", "target", "bubble.left.and.bubble.right", "die.face.5"
    ]

    var body: some View {
        Canvas { context, size in
            let area = CGRect(origin: .zero, size: size)
            context.fill(Path(area), with: .color(light ? Color(white: 0.96) : Color.black))
            let tint: Color = light ? Color(white: 0.81) : Color(white: 0.16)
            let symbols = Self.icons.map { name -> GraphicsContext.ResolvedImage in
                var image = context.resolve(Image(systemName: name))
                image.shading = .color(tint)
                return image
            }
            let rows = Int(size.height / 45) + 2
            let columns = Int(size.width / 53) + 2
            for row in 0..<rows {
                for column in 0..<columns {
                    let seed = row * 37 + column * 17 + row * column * 3
                    let symbol = symbols[(row * 7 + column * 4 + row / 3) % symbols.count]
                    let x = CGFloat(column * 53 + (row % 2) * 26 + seed % 9 - 4)
                    let y = CGFloat(row * 45 + 18 + (seed * 5) % 11 - 5)
                    let side = CGFloat(17 + (seed * 7) % 10)
                    let scale = side / max(1, max(symbol.size.width, symbol.size.height))
                    let w = symbol.size.width * scale
                    let h = symbol.size.height * scale
                    var tile = context
                    tile.translateBy(x: x, y: y)
                    tile.rotate(by: .degrees(Double((seed * 13) % 55 - 27)))
                    tile.opacity = 0.72 + Double(seed % 5) * 0.07
                    tile.draw(symbol, in: CGRect(x: -w/2, y: -h/2, width: w, height: h))
                }
            }
        }
        .clipped().allowsHitTesting(false).accessibilityHidden(true)
    }
}


