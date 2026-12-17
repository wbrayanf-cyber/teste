import SwiftUI
import Foundation

struct CatalogItem: Codable, Identifiable {
    let id: String
    let name: String
    let category: String
    let url: URL
}
struct Catalog: Codable { let files: [CatalogItem] }

@MainActor final class FileLibrary: ObservableObject {
    @Published var items: [CatalogItem] = []
    @Published var busy = false
    @Published var message = ""
    private var root: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Biblioteca", isDirectory: true) }
    private var index: URL { root.appendingPathComponent("catalog.json") }
    init() { if let data = try? Data(contentsOf: index), let catalog = try? JSONDecoder().decode(Catalog.self, from: data) { items = catalog.files } }
    func localURL(_ item: CatalogItem) -> URL { root.appendingPathComponent(Data(item.id.utf8).map { String(format: "%02x", Int($0)) }.joined() + ".data") }
    func refresh(_ address: String) async {
        guard !busy else { return }
        guard let url = URL(string: address), url.scheme == "https", let host = url.host else { message = "Informe o endereço HTTPS do catálogo."; return }
        busy = true; defer { busy = false }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), http.url?.scheme == "https", http.url?.host == host else { throw URLError(.badServerResponse) }
            let catalog = try JSONDecoder().decode(Catalog.self, from: data)
            guard Set(catalog.files.map(\.id)).count == catalog.files.count, catalog.files.allSatisfy({ !$0.id.isEmpty && $0.id.utf8.count <= 100 && $0.url.scheme == "https" && $0.url.host == host }) else { throw URLError(.badServerResponse) }
            let fm = FileManager.default
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            let stage = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: stage, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: stage) }
            for item in catalog.files {
                let (temp, reply) = try await URLSession.shared.download(from: item.url)
                guard let h = reply as? HTTPURLResponse, (200..<300).contains(h.statusCode), h.url?.scheme == "https", h.url?.host == host else { throw URLError(.badServerResponse) }
                try fm.moveItem(at: temp, to: stage.appendingPathComponent(localURL(item).lastPathComponent))
            }
            for item in catalog.files {
                let dest = localURL(item), src = stage.appendingPathComponent(dest.lastPathComponent)
                if fm.fileExists(atPath: dest.path) { _ = try fm.replaceItemAt(dest, withItemAt: src) } else { try fm.moveItem(at: src, to: dest) }
            }
            try JSONEncoder().encode(catalog).write(to: index, options: .atomic)
            let ids = Set(catalog.files.map(\.id))
            for old in items where !ids.contains(old.id) { try? fm.removeItem(at: localURL(old)) }
            items = catalog.files; message = "Atualizado: \(items.count) arquivos."
        } catch { message = "Falha na atualização: \(error.localizedDescription)" }
    }
}
struct FilesView: View {
    @StateObject private var library = FileLibrary()
    @AppStorage("libraryCatalogURL") private var address = ""
    @State private var category = "Todos"
    @State private var settings = false
    @State private var started = false
    var categories: [String] { ["Todos"] + Set(library.items.map(\.category)).sorted().filter { $0 != "Todos" } }
    var body: some View {
        VStack(spacing: 12) {
            HStack { Text("Arquivos").font(.title2.bold()); Spacer(); Button { settings = true } label: { Image(systemName: "gearshape") } }
            ScrollView(.horizontal, showsIndicators: false) { HStack { ForEach(categories, id: \.self) { value in Button(value) { category = value }.padding(8).background(category == value ? Color.red : Color.gray.opacity(0.15)).cornerRadius(8) } } }
            List(library.items.filter { category == "Todos" || $0.category == category }) { item in
                HStack { Image(systemName: "doc"); VStack(alignment: .leading) { Text(item.name); Text(item.category).font(.caption).foregroundColor(.secondary) }; Spacer(); ShareLink(item: library.localURL(item)) }
            }.listStyle(.plain)
            if library.busy { ProgressView() }
            Text(library.message).font(.caption).foregroundColor(.secondary)
            Button("Atualizar") { Task { await library.refresh(address) } }.frame(maxWidth: .infinity).padding(12).overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.gray)).disabled(library.busy)
        }.padding().task { if !started { started = true; if !address.isEmpty { await library.refresh(address) } } }
        .sheet(isPresented: $settings) { NavigationStack { Form { TextField("URL HTTPS do catálogo", text: $address).autocapitalization(.none).keyboardType(.URL); Button("Salvar") { settings = false } }.navigationTitle("Servidor") } }
    }
}
