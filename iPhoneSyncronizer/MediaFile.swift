import Foundation
import ImageCaptureCore
import AppKit

enum MediaType: String, CaseIterable, Identifiable {
    case photo = "Photos"
    case video = "Videos"
    case other = "Other"

    var id: String { rawValue }

    static func detect(filename: String) -> MediaType {
        let ext = (filename as NSString).pathExtension.lowercased()
        let photoExts = ["jpg", "jpeg", "heic", "heif", "png", "gif", "tiff", "tif", "bmp",
                         "dng", "raw", "cr2", "cr3", "nef", "arw", "orf", "rw2"]
        let videoExts = ["mov", "mp4", "m4v", "avi", "mkv", "3gp", "3g2", "mts", "m2ts"]
        if photoExts.contains(ext) { return .photo }
        if videoExts.contains(ext) { return .video }
        return .other
    }

    var sfSymbol: String {
        switch self {
        case .photo: return "photo"
        case .video: return "film"
        case .other: return "doc"
        }
    }
}

enum DownloadState {
    case pending
    case downloading(Double)
    case completed
    case failed(String)
}

class MediaFile: ObservableObject, Identifiable {
    let id = UUID()
    let cameraFile: ICCameraFile
    let name: String
    let fileSize: Int64
    let modificationDate: Date?
    let mediaType: MediaType
    let folderName: String

    @Published var isSelected = false
    @Published var downloadState: DownloadState = .pending
    @Published var thumbnail: NSImage?

    // True when this video is the motion component of a Live Photo pair
    var isLivePhotoComponent = false

    init(file: ICCameraFile, folder: String) {
        self.cameraFile = file
        self.name = file.name ?? "Unknown"
        self.fileSize = Int64(file.fileSize)
        self.modificationDate = file.modificationDate
        self.mediaType = MediaType.detect(filename: file.name ?? "")
        self.folderName = folder
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }

    var formattedDate: String {
        guard let date = modificationDate else { return "—" }
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: date)
    }

    func requestThumbnail() {
        guard thumbnail == nil else { return }
        cameraFile.requestThumbnail()
    }
}
