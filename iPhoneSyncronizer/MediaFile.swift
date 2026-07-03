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

enum MediaCategory: String, CaseIterable, Identifiable {
    case photos = "iPhone Photos"
    case videos = "iPhone Videos"
    case other = "Other Files"

    var id: String { rawValue }

    var outputFolderName: String { rawValue }

    var shortTitle: String {
        switch self {
        case .photos: return "Photos"
        case .videos: return "Videos"
        case .other: return "Other"
        }
    }

    var sfSymbol: String {
        switch self {
        case .photos: return "photo.on.rectangle"
        case .videos: return "film"
        case .other: return "doc.on.doc"
        }
    }
}

struct MediaSummary {
    let total: Int
    let photos: Int
    let videos: Int
    let other: Int
    let bytes: Int64

    init(files: [MediaFile]) {
        total = files.count
        photos = files.filter { $0.mediaCategory == .photos }.count
        videos = files.filter { $0.mediaCategory == .videos }.count
        other = files.filter { $0.mediaCategory == .other }.count
        bytes = files.reduce(0) { $0 + $1.fileSize }
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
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
    let folderPath: String

    @Published var isSelected = false
    @Published var downloadState: DownloadState = .pending
    @Published var thumbnail: NSImage?

    // True when this video is the motion component of a Live Photo pair
    var isLivePhotoComponent = false

    init(file: ICCameraFile, folderPath: String) {
        self.cameraFile = file
        self.name = file.name ?? "Unknown"
        self.fileSize = Int64(file.fileSize)
        self.modificationDate = file.modificationDate
        self.mediaType = MediaType.detect(filename: file.name ?? "")
        self.folderPath = folderPath
        self.folderName = (folderPath as NSString).lastPathComponent
    }

    var mediaCategory: MediaCategory {
        if mediaType == .photo || isLivePhotoComponent { return .photos }
        if mediaType == .video { return .videos }
        return .other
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
