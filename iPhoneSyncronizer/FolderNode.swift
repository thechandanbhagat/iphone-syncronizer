import Foundation
import ImageCaptureCore

class FolderNode: ObservableObject, Identifiable {
    let id = UUID()
    let name: String
    let cameraFolder: ICCameraFolder?
    var children: [FolderNode]
    var files: [MediaFile]

    init(name: String, folder: ICCameraFolder? = nil) {
        self.name = name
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

    // All files in this folder and every subfolder, depth-first
    var allFilesRecursively: [MediaFile] {
        files + children.flatMap { $0.allFilesRecursively }
    }
}
