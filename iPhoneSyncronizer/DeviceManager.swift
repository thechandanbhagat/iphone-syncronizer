import Foundation
import ImageCaptureCore
import AppKit

class DeviceManager: NSObject, ObservableObject {
    @Published var connectedDevices: [ICCameraDevice] = []
    @Published var selectedDevice: ICCameraDevice?
    @Published var rootFolders: [FolderNode] = []
    @Published var isLoading = false
    @Published var statusMessage = "Connect an iPhone via USB"

    private let browser = ICDeviceBrowser()
    private var fileMap: [ObjectIdentifier: MediaFile] = [:]
    // Items collected incrementally via didAdd. iPhones enumerate lazily, so this
    // stream keeps arriving after deviceDidBecomeReady fires.
    private var collectedItems: [ICCameraItem] = []
    // Debounces tree rebuilds until the catalog stops growing, so the count
    // reflects the fully-loaded catalog instead of a racing partial snapshot.
    private var rebuildWorkItem: DispatchWorkItem?
    private let rebuildQuietPeriod: TimeInterval = 1.5

    override init() {
        super.init()
        browser.delegate = self
        let mask = ICDeviceTypeMask(rawValue:
            ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue)
        browser.browsedDeviceTypeMask = mask ?? .camera
        browser.start()
    }

    deinit {
        browser.stop()
        selectedDevice?.requestCloseSession()
    }

    func selectDevice(_ device: ICCameraDevice) {
        if let prev = selectedDevice, prev != device {
            prev.delegate = nil
            prev.requestCloseSession()
        }
        selectedDevice = device
        rootFolders = []
        fileMap = [:]
        collectedItems = []
        rebuildWorkItem?.cancel()
        isLoading = true
        statusMessage = "Opening session…"
        device.delegate = self
        device.requestOpenSession()
    }

    func requestThumbnail(for file: MediaFile) {
        file.cameraFile.requestThumbnail()
    }

    func refresh() {
        guard let device = selectedDevice else { return }
        // Reset state and reopen the session on the same device
        rootFolders = []
        fileMap = [:]
        collectedItems = []
        rebuildWorkItem?.cancel()
        isLoading = true
        statusMessage = "Refreshing…"
        device.requestOpenSession()
    }

    // MARK: - Tree building

    // Debounce a rebuild: each new batch of items pushes the rebuild out, so the
    // tree is only built once the catalog stops growing. Also called from
    // deviceDidBecomeReady so a rebuild always happens even if no didAdd fires.
    private func scheduleRebuild() {
        rebuildWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.rebuildTree()
        }
        rebuildWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + rebuildQuietPeriod, execute: work)
    }

    // Build the tree from the union of the recursive camera.contents walk and the
    // incremental didAdd stream, deduplicated by object identity. Neither source is
    // reliably complete on its own during lazy enumeration, but their union is stable.
    private func rebuildTree() {
        guard let camera = selectedDevice else { return }

        var seen = Set<ObjectIdentifier>()
        var allItems: [ICCameraItem] = []
        flatten(camera.contents ?? [], into: &allItems, seen: &seen)
        for item in collectedItems where seen.insert(ObjectIdentifier(item)).inserted {
            allItems.append(item)
        }

        fileMap = [:]
        let tree = buildTreeFromFlatList(allItems)
        let count = totalFileCount(tree)

        rootFolders = tree
        isLoading = false
        statusMessage = count == 0
            ? "No files found on device"
            : "\(count) files across \(tree.count) folder(s)"
    }

    // Reconstruct the hierarchy from a flat item list using parentFolder links.
    // This is the authoritative builder: it is fed the union of the recursive
    // camera.contents walk and the didAdd stream, so no item is dropped.
    private func buildTreeFromFlatList(_ items: [ICCameraItem]) -> [FolderNode] {
        var nodeMap: [ObjectIdentifier: FolderNode] = [:]

        // Ensure a node exists for a folder and every ancestor up the parentFolder chain,
        // so a file whose parent only appears implicitly still lands in the right place.
        @discardableResult
        func ensureNode(for folder: ICCameraFolder) -> FolderNode {
            let key = ObjectIdentifier(folder)
            if let existing = nodeMap[key] { return existing }
            let node = FolderNode(
                name: folder.name ?? "Folder",
                folder: folder,
                path: folderPath(for: folder)
            )
            nodeMap[key] = node
            return node
        }

        // Create nodes for all folders present in the list (and their ancestors).
        for case let folder as ICCameraFolder in items {
            ensureNode(for: folder)
            var ancestor = folder.parentFolder
            while let f = ancestor {
                ensureNode(for: f)
                ancestor = f.parentFolder
            }
        }

        // Wire folder parent/child relationships.
        var rootNodes: [FolderNode] = []
        for (key, node) in nodeMap {
            guard let folder = node.cameraFolder else { continue }
            if let parent = folder.parentFolder, let parentNode = nodeMap[ObjectIdentifier(parent)] {
                parentNode.children.append(node)
            } else {
                rootNodes.append(node)
            }
            _ = key
        }

        // A catch-all root for files whose parent folder never appears in the catalog,
        // so they are still counted rather than silently dropped.
        var orphanRoot: FolderNode?
        func rootFolderNode() -> FolderNode {
            if let existing = orphanRoot { return existing }
            let node = FolderNode(name: "Other", path: "Unfiled")
            orphanRoot = node
            return node
        }

        var seen = Set<ObjectIdentifier>()
        for case let file as ICCameraFile in items {
            let key = ObjectIdentifier(file)
            guard seen.insert(key).inserted else { continue }
            let mf = MediaFile(file: file, folderPath: folderPath(for: file.parentFolder))
            fileMap[key] = mf
            if let parent = file.parentFolder, let parentNode = nodeMap[ObjectIdentifier(parent)] {
                parentNode.files.append(mf)
            } else {
                rootFolderNode().files.append(mf)
            }
        }

        for node in nodeMap.values { markLivePhotos(in: node.files) }
        if let orphanRoot {
            markLivePhotos(in: orphanRoot.files)
            rootNodes.append(orphanRoot)
        }
        return rootNodes
    }

    private func folderPath(for folder: ICCameraFolder?) -> String {
        var names: [String] = []
        var current = folder
        while let node = current {
            if let name = node.name, !name.isEmpty {
                names.insert(name, at: 0)
            }
            current = node.parentFolder
        }
        return names.joined(separator: "/")
    }

    // Flatten a recursive ICCameraItem tree into a deduplicated list (folders + files).
    private func flatten(_ items: [ICCameraItem],
                         into acc: inout [ICCameraItem],
                         seen: inout Set<ObjectIdentifier>) {
        for item in items {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            acc.append(item)
            if let folder = item as? ICCameraFolder {
                flatten(folder.contents ?? [], into: &acc, seen: &seen)
            }
        }
    }

    private func markLivePhotos(in files: [MediaFile]) {
        var liveMovNames = Set<String>()
        for file in files {
            guard let sidecars = file.cameraFile.sidecarFiles else { continue }
            for sidecar in sidecars {
                guard let name = sidecar.name else { continue }
                if (name as NSString).pathExtension.lowercased() == "mov" {
                    liveMovNames.insert(name.uppercased())
                }
            }
        }
        let photoBasenames = Set(
            files
                .filter { $0.mediaType == .photo }
                .map { ($0.name as NSString).deletingPathExtension.uppercased() }
        )
        for file in files {
            guard (file.name as NSString).pathExtension.lowercased() == "mov" else { continue }
            let basename = (file.name as NSString).deletingPathExtension.uppercased()
            if liveMovNames.contains(file.name.uppercased()) || photoBasenames.contains(basename) {
                file.isLivePhotoComponent = true
            }
        }
    }

    private func totalFileCount(_ nodes: [FolderNode]) -> Int {
        nodes.reduce(0) { $0 + $1.totalCount }
    }
}

// MARK: - ICDeviceBrowserDelegate
extension DeviceManager: ICDeviceBrowserDelegate {
    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        guard let camera = device as? ICCameraDevice else { return }
        DispatchQueue.main.async {
            guard !self.connectedDevices.contains(where: { $0 == camera }) else { return }
            self.connectedDevices.append(camera)
            self.statusMessage = "\(camera.name ?? "Device") connected — select it to browse"
        }
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        guard let camera = device as? ICCameraDevice else { return }
        DispatchQueue.main.async {
            self.connectedDevices.removeAll { $0 == camera }
            if self.selectedDevice == camera {
                self.selectedDevice = nil
                self.rootFolders = []
                self.fileMap = [:]
                self.statusMessage = "Device disconnected. Connect an iPhone via USB."
            }
        }
    }
}

// MARK: - ICCameraDeviceDelegate
extension DeviceManager: ICCameraDeviceDelegate {
    func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        DispatchQueue.main.async {
            if let error = error {
                self.isLoading = false
                let nsErr = error as NSError
                if nsErr.domain == NSCocoaErrorDomain && nsErr.code == 4099 {
                    self.statusMessage = "Device busy — quit Photos.app or Image Capture and try again"
                } else {
                    self.statusMessage = "Session error: \(error.localizedDescription)"
                }
            } else {
                self.statusMessage = "Loading folders…"
            }
        }
    }

    func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {}

    func didRemove(_ device: ICDevice) {
        guard let camera = device as? ICCameraDevice else { return }
        DispatchQueue.main.async {
            self.connectedDevices.removeAll { $0 == camera }
            if self.selectedDevice == camera {
                self.selectedDevice = nil
                self.rootFolders = []
                self.fileMap = [:]
                self.statusMessage = "Device disconnected."
            }
        }
    }

    func deviceDidBecomeReady(withCompleteContentCatalog camera: ICCameraDevice) {
        // Despite the name, on iPhones this can fire while contents are still being
        // enumerated lazily. Schedule a debounced rebuild rather than snapshotting now,
        // so the final count reflects the fully-loaded catalog.
        DispatchQueue.main.async {
            self.statusMessage = "Loading files…"
            self.scheduleRebuild()
        }
    }

    func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {
        // The authoritative incremental stream. Keep accumulating and push the
        // rebuild out until the catalog stops growing.
        DispatchQueue.main.async {
            self.collectedItems.append(contentsOf: items)
            self.scheduleRebuild()
        }
    }

    func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}

    func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}

    func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: Error?) {
        guard let thumbnail,
              let mediaFile = fileMap[ObjectIdentifier(item)] else { return }
        let image = NSImage(cgImage: thumbnail, size: .zero)
        DispatchQueue.main.async {
            mediaFile.thumbnail = image
        }
    }

    func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem, error: Error?) {}

    func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}

    func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}

    func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}

    func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}
}
