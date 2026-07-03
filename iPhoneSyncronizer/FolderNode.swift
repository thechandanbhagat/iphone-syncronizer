import Foundation
import ImageCaptureCore

class FolderNode: ObservableObject, Identifiable {
    let id = UUID()
    let name: String
    let path: String
    let cameraFolder: ICCameraFolder?
    var children: [FolderNode]
    var files: [MediaFile]

    init(name: String, folder: ICCameraFolder? = nil, path: String? = nil) {
        self.name = name
        self.path = path ?? name
        self.cameraFolder = folder
        self.children = []
        self.files = []
    }

    // nil = leaf; non-nil = expandable in List(children:)
    var childrenOrNil: [FolderNode]? {
        children.isEmpty ? nil : children
    }

    var totalCount: Int {
        files.count + children.reduce(0) { $0 + $1.totalCount }
    }

    var mediaSummary: MediaSummary {
        MediaSummary(files: allFilesRecursively)
    }

    // All files in this folder and every subfolder, depth-first
    var allFilesRecursively: [MediaFile] {
        files + children.flatMap { $0.allFilesRecursively }
    }

    var browsableFolders: [FolderNode] {
        let current = totalCount > 0 && (children.isEmpty || !files.isEmpty) ? [self] : []
        return current + children.flatMap { $0.browsableFolders }
    }
}
