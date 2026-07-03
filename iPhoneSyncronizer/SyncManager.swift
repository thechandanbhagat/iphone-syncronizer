import Foundation
import ImageCaptureCore

private let kMaxConcurrent = 4

enum OutputOrganization: String, CaseIterable, Identifiable {
    case typeAndFolder = "Type + Folder"
    case typeOnly = "Type Only"
    case originalFolders = "Original Folders"
    case singleFolder = "Single Folder"

    var id: String { rawValue }

    var detail: String {
        switch self {
        case .typeAndFolder:
            return "Separate iPhone photos, videos, and other files, then keep each iPhone folder."
        case .typeOnly:
            return "Separate iPhone photos, videos, and other files."
        case .originalFolders:
            return "Keep only the original iPhone folder tree."
        case .singleFolder:
            return "Copy everything directly into the chosen folder."
        }
    }
}

class SyncManager: NSObject, ObservableObject {
    @Published var isDownloading = false
    @Published var completedCount = 0
    @Published var totalCount = 0
    @Published var skippedCount = 0
    @Published var currentFileNames: [String] = []
    @Published var transferSpeed = ""
    @Published var errorMessage: String?

    var progress: Double {
        totalCount > 0 ? Double(completedCount) / Double(totalCount) : 0
    }

    private struct QueueItem {
        let file: MediaFile
        let device: ICCameraDevice
        let outputURL: URL
        let organization: OutputOrganization
    }

    private var pendingQueue: [QueueItem] = []
    private var activeCount = 0

    // ICCameraFile → MediaFile so we can mark the row done when the callback fires
    private var activeFileMap: [ObjectIdentifier: MediaFile] = [:]

    // Speed tracking
    private var syncStartTime: Date?
    private var totalBytesTransferred: Int64 = 0
    private var fileProgressBytes: [ObjectIdentifier: Int64] = [:]
    private var speedTimer: Timer?

    // MARK: - Public API

    func start(
        files: [MediaFile],
        device: ICCameraDevice,
        outputURL: URL,
        organization: OutputOrganization = .typeAndFolder
    ) {
        // Deduplicate by ICCameraFile identity so we never queue the same file twice,
        // even if the caller somehow passed duplicates.
        var seenFiles = Set<ObjectIdentifier>()
        let unique = files.filter { seenFiles.insert(ObjectIdentifier($0.cameraFile)).inserted }
        pendingQueue = unique.map {
            QueueItem(file: $0, device: device, outputURL: outputURL, organization: organization)
        }
        totalCount = unique.count
        completedCount = 0
        skippedCount = 0
        activeCount = 0
        totalBytesTransferred = 0
        activeFileMap = [:]
        fileProgressBytes = [:]
        currentFileNames = []
        errorMessage = nil
        isDownloading = true
        syncStartTime = Date()

        speedTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.updateSpeedLabel()
        }

        pumpQueue()
    }

    func cancel() {
        pendingQueue.removeAll()
        // Mark any still-active rows as pending again so they don't show a stale spinner
        for mediaFile in activeFileMap.values { mediaFile.downloadState = .pending }
        finishSync()
    }

    // MARK: - Internal

    private func pumpQueue() {
        while activeCount < kMaxConcurrent, !pendingQueue.isEmpty {
            let entry = pendingQueue.removeFirst()
            let destinationDirectory = destinationDirectory(
                for: entry.file,
                baseURL: entry.outputURL,
                organization: entry.organization
            )

            do {
                try FileManager.default.createDirectory(
                    at: destinationDirectory,
                    withIntermediateDirectories: true
                )
            } catch {
                entry.file.downloadState = .failed(error.localizedDescription)
                completedCount += 1
                errorMessage = error.localizedDescription
                continue
            }

            let dest = destinationDirectory.appendingPathComponent(entry.file.name)

            if FileManager.default.fileExists(atPath: dest.path) {
                entry.file.downloadState = .completed
                completedCount += 1
                skippedCount += 1
                continue  // no concurrency slot consumed
            }

            activeCount += 1
            entry.file.downloadState = .downloading(0)
            activeFileMap[ObjectIdentifier(entry.file.cameraFile)] = entry.file
            currentFileNames = Array((currentFileNames + [entry.file.name]).suffix(kMaxConcurrent))

            let options: [ICDownloadOption: Any] = [
                .downloadsDirectoryURL: destinationDirectory,
                .saveAsFilename: entry.file.name,
                .overwrite: false
            ]

            entry.device.requestDownloadFile(
                entry.file.cameraFile,
                options: options,
                downloadDelegate: self,
                didDownloadSelector: #selector(SyncManager.didDownloadFile(_:error:options:contextInfo:)),
                contextInfo: nil
            )
        }

        if activeCount == 0 && pendingQueue.isEmpty {
            finishSync()
        }
    }

    private func destinationDirectory(
        for file: MediaFile,
        baseURL: URL,
        organization: OutputOrganization
    ) -> URL {
        switch organization {
        case .typeAndFolder:
            return appendFolderPath(
                file.folderPath,
                to: baseURL.appendingPathComponent(file.mediaCategory.outputFolderName)
            )
        case .typeOnly:
            return baseURL.appendingPathComponent(file.mediaCategory.outputFolderName)
        case .originalFolders:
            return appendFolderPath(file.folderPath, to: baseURL)
        case .singleFolder:
            return baseURL
        }
    }

    private func appendFolderPath(_ folderPath: String, to baseURL: URL) -> URL {
        let components = sanitizedFolderComponents(from: folderPath)
        guard !components.isEmpty else {
            return baseURL.appendingPathComponent("Unfiled")
        }
        return components.reduce(baseURL) { partial, component in
            partial.appendingPathComponent(component)
        }
    }

    private func sanitizedFolderComponents(from folderPath: String) -> [String] {
        folderPath
            .split(separator: "/")
            .map { sanitizedPathComponent(String($0)) }
            .filter { !$0.isEmpty }
    }

    private func sanitizedPathComponent(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.components(separatedBy: CharacterSet(charactersIn: "/:"))
        let sanitized = parts.filter { !$0.isEmpty }.joined(separator: "-")
        if sanitized == "." || sanitized == ".." { return "Folder" }
        return sanitized
    }

    private func finishSync() {
        speedTimer?.invalidate()
        speedTimer = nil
        isDownloading = false
        currentFileNames = []
        activeFileMap = [:]
    }

    private func updateSpeedLabel() {
        guard let start = syncStartTime, totalBytesTransferred > 0 else { return }
        let elapsed = Date().timeIntervalSince(start)
        guard elapsed > 0.5 else { return }
        let bps = Double(totalBytesTransferred) / elapsed
        transferSpeed = bps >= 1_048_576
            ? String(format: "%.1f MB/s", bps / 1_048_576)
            : String(format: "%.0f KB/s", bps / 1_024)
    }
}

// MARK: - ICCameraDeviceDownloadDelegate
extension SyncManager: ICCameraDeviceDownloadDelegate {
    func didDownloadFile(
        _ file: ICCameraFile,
        error: Error?,
        options: [String: Any],
        contextInfo: UnsafeMutableRawPointer?
    ) {
        DispatchQueue.main.async {
            self.activeCount -= 1
            self.completedCount += 1

            // Update the row icon for this specific file
            let key = ObjectIdentifier(file)
            if let mediaFile = self.activeFileMap.removeValue(forKey: key) {
                mediaFile.downloadState = error == nil
                    ? .completed
                    : .failed(error!.localizedDescription)
            }
            self.fileProgressBytes.removeValue(forKey: key)

            if let error = error {
                self.errorMessage = error.localizedDescription
            }

            self.pumpQueue()
        }
    }

    func didReceiveDownloadProgress(
        for file: ICCameraFile,
        downloadedBytes: off_t,
        maxBytes: off_t
    ) {
        let key = ObjectIdentifier(file)
        let prev = fileProgressBytes[key] ?? 0
        let current = Int64(downloadedBytes)
        let delta = current - prev
        guard delta > 0 else { return }
        fileProgressBytes[key] = current

        DispatchQueue.main.async {
            self.totalBytesTransferred += delta
            // Update per-file progress fraction for the row indicator
            if maxBytes > 0, let mediaFile = self.activeFileMap[key] {
                mediaFile.downloadState = .downloading(Double(downloadedBytes) / Double(maxBytes))
            }
        }
    }
}
