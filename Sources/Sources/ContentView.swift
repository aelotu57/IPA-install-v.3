// language: Swift, file: Sources/ContentView.swift, target: iOS 16.0+
import SwiftUI
import UniformTypeIdentifiers

// Модель источника (встроенного или пользовательского)
struct Source: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var url: String

    init(id: UUID = UUID(), name: String, url: String) {
        self.id = id
        self.name = name
        self.url = url
    }
}

// Модель скачанного файла
struct DownloadedFile: Identifiable {
    let id = UUID()
    let url: URL

    var name: String { url.lastPathComponent }
    var size: Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
    }
}

// Менеджер загрузок
final class DownloadManager: NSObject, ObservableObject, URLSessionDownloadDelegate {
    @Published var progress: Double = 0
    @Published var isDownloading: Bool = false
    @Published var statusText: String = ""
    @Published var files: [DownloadedFile] = []

    private var session: URLSession!
    private var currentDestination: URL?

    override init() {
        super.init()
        let config = URLSessionConfiguration.default
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        loadFiles()
    }

    // Папка Documents приложения
    private var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    func loadFiles() {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: documentsURL,
            includingPropertiesForKeys: nil
        )) ?? []
        files = urls
            .filter { $0.pathExtension.lowercased() == "ipa" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { DownloadedFile(url: $0) }
    }

    func startDownload(from urlString: String) {
        guard let url = URL(string: urlString) else {
            statusText = "Некорректная ссылка"
            return
        }
        guard !isDownloading else { return }
        progress = 0
        isDownloading = true
        statusText = "Подключение…"
        let task = session.downloadTask(with: url)
        task.resume()
    }

    // MARK: - URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > 0 {
            DispatchQueue.main.async {
                self.progress = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
                self.statusText = "Загрузка… \(Int(self.progress * 100))%"
            }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        // Определяем имя файла из ответа или из URL
        var fileName = downloadTask.originalRequest?.url?.lastPathComponent ?? "file.ipa"
        if !fileName.lowercased().hasSuffix(".ipa") {
            fileName += ".ipa"
        }
        let destination = documentsURL.appendingPathComponent(fileName)

        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: location, to: destination)
            DispatchQueue.main.async {
                self.isDownloading = false
                self.progress = 1
                self.statusText = "Готово: \(fileName)"
                self.loadFiles()
            }
        } catch {
            DispatchQueue.main.async {
                self.isDownloading = false
                self.statusText = "Ошибка сохранения: \(error.localizedDescription)"
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            DispatchQueue.main.async {
                self.isDownloading = false
                self.statusText = "Ошибка: \(error.localizedDescription)"
            }
        }
    }

    func delete(_ file: DownloadedFile) {
        try? FileManager.default.removeItem(at: file.url)
        loadFiles()
    }
}

struct ContentView: View {
    @StateObject private var manager = DownloadManager()
    @State private var urlText: String = ""
    @State private var sources: [Source] = []
    @State private var newSourceName: String = ""
    @State private var newSourceURL: String = ""
    @State private var showAddSource: Bool = false
    @State private var shareItem: URL?

    private let sourcesKey = "saved_sources"

    var body: some View {
        NavigationView {
            List {
                // РАЗДЕЛ 1: поле ввода прямой ссылки
                Section(header: Text("Прямая ссылка на .ipa")) {
                    TextField("https://example.com/app.ipa", text: $urlText)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(action: {
                        manager.startDownload(from: urlText)
                    }) {
                        HStack {
                            Image(systemName: "arrow.down.circle")
                            Text("Скачать")
                        }
                    }
                    .disabled(urlText.isEmpty || manager.isDownloading)

                    if manager.isDownloading || manager.progress > 0 {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: manager.progress)
                            Text(manager.statusText)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    } else if !manager.statusText.isEmpty {
                        Text(manager.statusText)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                // РАЗДЕЛ 2: источники
                Section(header: HStack {
                    Text("Источники")
                    Spacer()
                    Button(action: { showAddSource = true }) {
                        Image(systemName: "plus.circle")
                    }
                }) {
                    if sources.isEmpty {
                        Text("Нет сохранённых источников")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    ForEach(sources) { source in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(source.name).font(.body)
                                Text(source.url).font(.caption).foregroundColor(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Button(action: {
                                manager.startDownload(from: source.url)
                            }) {
                                Image(systemName: "arrow.down.circle")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .onDelete { indexSet in
                        sources.remove(atOffsets: indexSet)
                        saveSources()
                    }
                }

                // РАЗДЕЛ 3: скачанные файлы
                Section(header: Text("Скачанные .ipa")) {
                    if manager.files.isEmpty {
                        Text("Пока ничего не скачано")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    ForEach(manager.files) { file in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(file.name).font(.body)
                                Text("\(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Button(action: { shareItem = file.url }) {
                                Image(systemName: "square.and.arrow.up")
                            }
                            .buttonStyle(.borderless)
                        }
                        .contextMenu {
                            Button(action: { shareItem = file.url }) {
                                Label("Поделиться / Установить", systemImage: "square.and.arrow.up")
                            }
                            Button(role: .destructive, action: {
                                manager.delete(file)
                            }) {
                                Label("Удалить", systemImage: "trash")
                            }
                        }
                    }
                    .onDelete { indexSet in
                        for i in indexSet {
                            manager.delete(manager.files[i])
                        }
                    }
                }
            }
            .navigationTitle("IPA Manager")
            .onAppear(perform: loadSources)
            .sheet(isPresented: $showAddSource) {
                NavigationView {
                    Form {
                        Section(header: Text("Новый источник")) {
                            TextField("Название", text: $newSourceName)
                            TextField("URL на .ipa", text: $newSourceURL)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                        Section {
                            Button("Добавить") {
                                guard !newSourceName.isEmpty, !newSourceURL.isEmpty else { return }
                                sources.append(Source(name: newSourceName, url: newSourceURL))
                                saveSources()
                                newSourceName = ""
                                newSourceURL = ""
                                showAddSource = false
                            }
                        }
                    }
                    .navigationTitle("Добавить источник")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Отмена") { showAddSource = false }
                        }
                    }
                }
            }
            .sheet(item: $shareItem) { url in
                ShareSheet(items: [url])
            }
        }
    }

    // Сохранение/загрузка источников
    private func saveSources() {
        if let data = try? JSONEncoder().encode(sources) {
            UserDefaults.standard.set(data, forKey: sourcesKey)
        }
    }

    private func loadSources() {
        if let data = UserDefaults.standard.data(forKey: sourcesKey),
           let decoded = try? JSONDecoder().decode([Source].self, from: data) {
            sources = decoded
        } else {
            // Встроенные примеры (замените на свои реальные ссылки)
            sources = [
                Source(name: "Пример источника", url: "https://example.com/app.ipa")
            ]
        }
    }
}

// UIActivityViewController — системное меню «Поделиться»
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// Позволяет использовать URL в .sheet(item:)
extension URL: Identifiable {
    public var id: String { absoluteString }
}
