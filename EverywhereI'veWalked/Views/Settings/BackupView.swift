import SwiftUI
import UniformTypeIdentifiers

struct BackupView: View {
    @Environment(WalkRecordingService.self) private var recording
    @State private var document: WalkExportDocument?
    @State private var exportFormat = Format.backup
    @State private var importFormat = Format.gpx
    @State private var exporting = false
    @State private var importing = false
    @State private var fileToRead: URL?
    @State private var pendingWalks: [Walk]?
    @State private var confirmImport = false
    @State private var status: String?

    var body: some View {
        Form {
            Section {
                Button("Import GPX File", systemImage: "arrow.down.document") { openImporter(.gpx) }
                Button("Restore JSON Backup", systemImage: "arrow.down.document") { openImporter(.backup) }
            } header: {
                Text("Import")
            } footer: {
                Text("Import GPX routes or restore an app backup. Already saved walks are skipped. Finish any active walk first.")
            }
            .disabled(!filesAvailable)

            Section {
                Button("Export All Walks as GPX", systemImage: "arrow.up.document") { export(.gpx) }
                Button("Export JSON Backup", systemImage: "arrow.up.document") { export(.backup) }
            } header: {
                Text("Export")
            } footer: {
                Text("Use GPX for other apps or a JSON backup to keep your full walk history and favourites. Both formats contain your route locations.")
            }
            .disabled(!filesAvailable || recording.completedWalks.isEmpty)

            if fileToRead != nil || status != nil {
                Section {
                    if fileToRead != nil { ProgressView("Reading file…") }
                    if let status { Text(status) }
                }
            }
        }
        .navigationTitle("Import & Export")
        .fileExporter(isPresented: $exporting, document: document,
                      contentType: exportFormat.contentType, defaultFilename: exportFormat.filename) { result in
            switch result {
            case .success: status = exportFormat == .gpx ? "GPX file saved." : "JSON backup saved."
            case .failure(let error): status = error.localizedDescription
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [importFormat.contentType]) { result in
            switch result {
            case .success(let url): fileToRead = url
            case .failure(let error): status = error.localizedDescription
            }
        }
        .task(id: fileToRead) {
            guard let url = fileToRead else { return }
            do {
                let walks = try await importFormat.read(url)
                try Task.checkCancellation()
                pendingWalks = walks
                confirmImport = true
            } catch is CancellationError {
                return
            } catch {
                status = error.localizedDescription
            }
            fileToRead = nil
        }
        .alert("Add walks from this file?", isPresented: $confirmImport, presenting: pendingWalks) { walks in
            Button("Add Walks") { add(walks) }
            Button("Cancel", role: .cancel) { pendingWalks = nil }
        } message: { walks in
            Text("This file contains \(walks.count) walks. Already saved walks will be skipped.")
        }
    }

    private var filesAvailable: Bool {
        recording.storageReady && recording.state == .idle && fileToRead == nil
    }

    private func openImporter(_ format: Format) {
        status = nil
        importFormat = format
        importing = true
    }

    private func export(_ format: Format) {
        do {
            let walks = recording.completedWalks
            let data = format == .gpx ? WalkExport.gpx(walks) : try WalkBackup(walks: walks).data()
            document = WalkExportDocument(data: data)
            exportFormat = format
            status = nil
            exporting = true
        } catch {
            status = error.localizedDescription
        }
    }

    private func add(_ walks: [Walk]) {
        defer { pendingWalks = nil }
        do {
            let count = try recording.importWalks(walks)
            let skipped = walks.count - count
            if count == 0 && skipped > 0 {
                status = "These walks are already saved."
            } else {
                status = count == 1 ? "Added 1 walk." : "Added \(count) walks."
                if skipped > 0 {
                    status = (status ?? "") + " Skipped \(skipped) already saved."
                }
            }
        } catch {
            status = error.localizedDescription
        }
    }

    private nonisolated enum Format {
        case gpx
        case backup

        @MainActor var contentType: UTType {
            self == .gpx ? WalkExportDocument.gpxType : .json
        }

        var filename: String {
            self == .gpx ? "EverywhereIveWalked-Routes.gpx" : "EverywhereIveWalked-Backup.json"
        }

        @concurrent func read(_ url: URL) async throws -> [Walk] {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let limit = 50_000_000
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            let data = try file.read(upToCount: limit + 1) ?? Data()
            guard data.count <= limit else {
                throw WalkBackup.BackupError.invalid("Choose a GPX or JSON file smaller than 50 MB.")
            }
            try Task.checkCancellation()
            return self == .gpx ? try WalkGPXImport.decode(data) : try WalkBackup.decode(data).walks
        }
    }
}
