import SwiftUI
import ImageCaptureCore
import AppKit
import AVKit

enum LibraryScope: String, CaseIterable, Identifiable {
    case cameraRoll = "Camera Roll"
    case photos = "Photos"
    case videos = "Videos"
    case other = "Other"
    case all = "All Files"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .cameraRoll: return "camera"
        case .photos: return "photo.on.rectangle"
        case .videos: return "film"
        case .other: return "doc.on.doc"
        case .all: return "square.grid.2x2"
        }
    }

    func includes(_ file: MediaFile) -> Bool {
        switch self {
        case .cameraRoll:
            return !file.isLivePhotoComponent && (file.mediaCategory == .photos || file.mediaCategory == .videos)
        case .photos:
            return !file.isLivePhotoComponent && file.mediaCategory == .photos
        case .videos:
            return !file.isLivePhotoComponent && file.mediaCategory == .videos
        case .other:
            return file.mediaCategory == .other
        case .all:
            return true
        }
    }
}

enum GroupMode: String, CaseIterable, Identifiable {
    case date = "Date"
    case folder = "Folder"
    case type = "Type"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .date: return "calendar"
        case .folder: return "folder"
        case .type: return "square.grid.2x2"
        }
    }
}

enum SortOption: String, CaseIterable, Identifiable {
    case newest = "Newest"
    case oldest = "Oldest"
    case name = "Name"
    case largest = "Largest"
    case smallest = "Smallest"

    var id: String { rawValue }

    func sort(_ files: [MediaFile]) -> [MediaFile] {
        switch self {
        case .newest:
            return files.sorted {
                ($0.modificationDate ?? .distantPast) > ($1.modificationDate ?? .distantPast)
            }
        case .oldest:
            return files.sorted {
                ($0.modificationDate ?? .distantFuture) < ($1.modificationDate ?? .distantFuture)
            }
        case .name:
            return files.sorted {
                $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        case .largest:
            return files.sorted { $0.fileSize > $1.fileSize }
        case .smallest:
            return files.sorted { $0.fileSize < $1.fileSize }
        }
    }
}

struct FileGroupSection: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let files: [MediaFile]
}

enum DateGroupKey: Hashable {
    case day(Date)
    case unknown
}

struct ContentView: View {
    @EnvironmentObject var deviceManager: DeviceManager
    @EnvironmentObject var syncManager: SyncManager

    @State private var selectedFolder: FolderNode?
    @State private var selectedFile: MediaFile?
    @State private var selectedLibrary: LibraryScope = .cameraRoll
    @State private var groupMode: GroupMode = .date
    @State private var sortOption: SortOption = .newest
    @State private var searchText = ""
    @State private var tileSize = 126.0
    @State private var outputFolder: URL?
    @State private var outputOrganization: OutputOrganization = .typeAndFolder

    private var allDeviceFiles: [MediaFile] {
        deviceManager.rootFolders.flatMap { $0.allFilesRecursively }
    }

    private var browsableFolders: [FolderNode] {
        deviceManager.rootFolders
            .flatMap { $0.browsableFolders }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    private var baseFiles: [MediaFile] {
        selectedFolder?.allFilesRecursively ?? allDeviceFiles
    }

    private var scopedFiles: [MediaFile] {
        baseFiles.filter { selectedLibrary.includes($0) }
    }

    private var visibleFiles: [MediaFile] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = query.isEmpty ? scopedFiles : scopedFiles.filter {
            $0.name.localizedCaseInsensitiveContains(query)
            || $0.folderPath.localizedCaseInsensitiveContains(query)
            || $0.mediaCategory.rawValue.localizedCaseInsensitiveContains(query)
            || $0.formattedDate.localizedCaseInsensitiveContains(query)
        }
        return sortOption.sort(filtered)
    }

    private var visibleSelectedFiles: [MediaFile] {
        visibleFiles.filter { $0.isSelected }
    }

    private var allSelectedFiles: [MediaFile] {
        allDeviceFiles.filter { $0.isSelected }
    }

    private var filesToSync: [MediaFile] {
        selectedWithLivePhotoComponents(allSelectedFiles)
    }

    private var deviceSummary: MediaSummary {
        MediaSummary(files: allDeviceFiles)
    }

    private var currentSummary: MediaSummary {
        MediaSummary(files: scopedFiles)
    }

    private var screenTitle: String {
        if let selectedFolder {
            return selectedFolder.name
        }
        return selectedLibrary.rawValue
    }

    private var screenSubtitle: String {
        if let selectedFolder {
            return selectedFolder.path
        }
        if selectedLibrary == .cameraRoll {
            return "\(sidebarCount(for: .photos)) photos, \(sidebarCount(for: .videos)) videos"
        }
        return currentSummary.formattedSize
    }

    private var fileSections: [FileGroupSection] {
        switch groupMode {
        case .date:
            let grouped = Dictionary(grouping: visibleFiles) { dateGroupKey(for: $0) }
            return sortedDateGroupKeys(Array(grouped.keys)).map { key in
                let files = sortOption.sort(grouped[key] ?? [])
                return FileGroupSection(
                    id: "date:\(dateGroupID(for: key))",
                    title: dateGroupTitle(for: key),
                    subtitle: sectionSubtitle(for: files),
                    icon: "calendar",
                    files: files
                )
            }
        case .folder:
            let grouped = Dictionary(grouping: visibleFiles) {
                $0.folderPath.isEmpty ? "Unfiled" : $0.folderPath
            }
            return grouped.keys.sorted {
                $0.localizedStandardCompare($1) == .orderedAscending
            }.map { path in
                let files = sortOption.sort(grouped[path] ?? [])
                return FileGroupSection(
                    id: "folder:\(path)",
                    title: path,
                    subtitle: sectionSubtitle(for: files),
                    icon: "folder",
                    files: files
                )
            }
        case .type:
            return MediaCategory.allCases.compactMap { category in
                let files = sortOption.sort(visibleFiles.filter { $0.mediaCategory == category })
                guard !files.isEmpty else { return nil }
                return FileGroupSection(
                    id: "type:\(category.id)",
                    title: category.rawValue,
                    subtitle: sectionSubtitle(for: files),
                    icon: category.sfSymbol,
                    files: files
                )
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            sidebarView
                .navigationSplitViewColumnWidth(min: 230, ideal: 250, max: 300)
        } content: {
            galleryColumn
                .navigationSplitViewColumnWidth(min: 660, ideal: 780)
        } detail: {
            inspectorColumn
                .navigationSplitViewColumnWidth(min: 300, ideal: 340)
        }
        .frame(minWidth: 1180, minHeight: 680)
    }

    // MARK: - Sidebar
    private var sidebarView: some View {
        List(selection: Binding<ICCameraDevice?>(
            get: { deviceManager.selectedDevice },
            set: { device in
                selectedFolder = nil
                selectedFile = nil
                setLibraryScope(.cameraRoll, clearFolder: true)
                DispatchQueue.main.async {
                    if let device { deviceManager.selectDevice(device) }
                }
            }
        )) {
            Section("Device") {
                if deviceManager.connectedDevices.isEmpty {
                    Label("No iPhone", systemImage: "iphone.slash")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(deviceManager.connectedDevices, id: \.self) { device in
                        Label(device.name ?? "iPhone", systemImage: "iphone")
                            .tag(device)
                    }
                }
            }

            if deviceManager.selectedDevice != nil {
                Section("Library") {
                    ForEach(LibraryScope.allCases) { scope in
                        Button {
                            setLibraryScope(scope, clearFolder: true)
                        } label: {
                            SidebarLibraryRow(
                                title: scope.rawValue,
                                icon: scope.icon,
                                count: sidebarCount(for: scope),
                                isSelected: selectedFolder == nil && selectedLibrary == scope
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !browsableFolders.isEmpty {
                Section("Device Folders") {
                    ForEach(browsableFolders) { folder in
                        Button {
                            selectFolder(folder)
                        } label: {
                            SidebarFolderRow(
                                folder: folder,
                                isSelected: selectedFolder?.id == folder.id
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("iPhone Sync")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    selectedFile = nil
                    deviceManager.refresh()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(deviceManager.selectedDevice == nil || deviceManager.isLoading)
                .help("Refresh device contents")
            }
        }
        .safeAreaInset(edge: .bottom) {
            statusFooter
        }
    }

    private var statusFooter: some View {
        HStack(spacing: 8) {
            if deviceManager.isLoading {
                ProgressView().controlSize(.small)
            }
            Text(deviceManager.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(10)
    }

    // MARK: - Gallery
    private var galleryColumn: some View {
        VStack(spacing: 0) {
            if deviceManager.selectedDevice == nil {
                emptyDeviceState
            } else {
                galleryHeader
                Divider()
                galleryContent
                Divider()
                syncDock
            }
        }
        .navigationTitle(screenTitle)
    }

    private var galleryHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(screenTitle)
                        .font(.title.weight(.semibold))
                        .lineLimit(1)
                    Text(screenSubtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 12)

                HStack(spacing: 8) {
                    MetricPill(title: "Photos", value: currentSummary.photos, icon: "photo")
                    MetricPill(title: "Videos", value: currentSummary.videos, icon: "film")
                    MetricPill(title: "Shown", value: visibleFiles.count, icon: "square.grid.2x2")
                }
            }

            HStack(spacing: 10) {
                Picker("Library", selection: Binding(
                    get: { selectedLibrary },
                    set: { setLibraryScope($0, clearFolder: false) }
                )) {
                    ForEach(LibraryScope.allCases) { scope in
                        Label(scope.rawValue, systemImage: scope.icon).tag(scope)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 142)

                TextField("Search photos, videos, dates, or folders", text: $searchText)
                    .textFieldStyle(.roundedBorder)

                Picker("Group", selection: $groupMode) {
                    ForEach(GroupMode.allCases) { mode in
                        Label(mode.rawValue, systemImage: mode.icon).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 210)

                Picker("Sort", selection: $sortOption) {
                    ForEach(SortOption.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 116)
            }

            HStack(spacing: 10) {
                Label("Size", systemImage: "photo")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Slider(value: $tileSize, in: 92...176, step: 2)
                    .frame(width: 150)

                Spacer()

                Button {
                    toggleVisibleSelection()
                } label: {
                    Label(selectionButtonTitle, systemImage: selectionButtonIcon)
                }
                .disabled(visibleFiles.isEmpty)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(.bar)
    }

    @ViewBuilder
    private var galleryContent: some View {
        if deviceManager.isLoading && visibleFiles.isEmpty {
            LoadingGalleryView()
        } else if visibleFiles.isEmpty {
            EmptyGalleryView(hasSearch: !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26, pinnedViews: [.sectionHeaders]) {
                    ForEach(fileSections) { section in
                        Section {
                            LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 18) {
                                ForEach(section.files) { file in
                                    MediaTileView(
                                        file: file,
                                        tileSize: CGFloat(tileSize),
                                        isActive: selectedFile?.id == file.id,
                                        select: {
                                            selectedFile = file
                                            deviceManager.requestThumbnail(for: file)
                                        },
                                        toggleSelection: {
                                            file.isSelected.toggle()
                                        }
                                    )
                                    .onAppear {
                                        deviceManager.requestThumbnail(for: file)
                                    }
                                }
                            }
                        } header: {
                            GallerySectionHeader(section: section)
                        }
                    }
                }
                .padding(20)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
    }

    private var gridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: CGFloat(tileSize), maximum: CGFloat(tileSize + 38)), spacing: 16)]
    }

    // MARK: - Sync
    private var syncDock: some View {
        VStack(spacing: 8) {
            if syncManager.isDownloading {
                VStack(spacing: 5) {
                    ProgressView(value: syncManager.progress)
                        .progressViewStyle(.linear)
                    HStack {
                        Text(syncManager.currentFileNames.last ?? "Syncing files")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Text("\(syncManager.completedCount) / \(syncManager.totalCount)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        if !syncManager.transferSpeed.isEmpty {
                            Text(syncManager.transferSpeed)
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                Label(destinationLabel, systemImage: outputFolder == nil ? "folder" : "folder.fill")
                    .foregroundStyle(outputFolder == nil ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 12)

                Text("\(allSelectedFiles.count) selected")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()

                Picker("Organize", selection: $outputOrganization) {
                    ForEach(OutputOrganization.allCases) { organization in
                        Text(organization.rawValue).tag(organization)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 150)
                .disabled(syncManager.isDownloading)

                Button {
                    pickFolder()
                } label: {
                    Label("Choose", systemImage: "folder.badge.plus")
                }
                .disabled(syncManager.isDownloading)

                if syncManager.isDownloading {
                    Button(role: .destructive) {
                        syncManager.cancel()
                    } label: {
                        Label("Cancel", systemImage: "xmark.circle")
                    }
                } else {
                    Button {
                        startSync()
                    } label: {
                        Label("Sync", systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(allSelectedFiles.isEmpty || outputFolder == nil)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private var destinationLabel: String {
        outputFolder?.lastPathComponent ?? "Choose an output folder"
    }

    // MARK: - Inspector
    private var inspectorColumn: some View {
        Group {
            if let file = selectedFile {
                InspectorPanel(
                    file: file,
                    device: deviceManager.selectedDevice,
                    outputFolder: outputFolder,
                    outputOrganization: outputOrganization
                )
            } else {
                CollectionInspector(
                    title: screenTitle,
                    summary: currentSummary,
                    selectedCount: allSelectedFiles.count,
                    outputOrganization: outputOrganization
                )
            }
        }
    }

    private var emptyDeviceState: some View {
        VStack(spacing: 16) {
            Image(systemName: "iphone")
                .font(.system(size: 52))
                .foregroundStyle(.quaternary)
            Text("Connect an iPhone")
                .font(.title2.weight(.semibold))
            Text("Unlock it, tap Trust, then select the device in the sidebar.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Actions
    private var selectionButtonTitle: String {
        visibleSelectedFiles.count == visibleFiles.count && !visibleFiles.isEmpty
            ? "Deselect Visible"
            : "Select Visible"
    }

    private var selectionButtonIcon: String {
        visibleSelectedFiles.count == visibleFiles.count && !visibleFiles.isEmpty
            ? "checkmark.circle"
            : "checkmark.circle.fill"
    }

    private func toggleVisibleSelection() {
        let shouldSelect = visibleSelectedFiles.count != visibleFiles.count
        visibleFiles.forEach { $0.isSelected = shouldSelect }
    }

    private func setLibraryScope(_ scope: LibraryScope, clearFolder: Bool) {
        if clearFolder {
            selectedFolder = nil
        }
        selectedFile = nil
        selectedLibrary = scope
        groupMode = defaultGroupMode(for: scope)
    }

    private func defaultGroupMode(for scope: LibraryScope) -> GroupMode {
        switch scope {
        case .cameraRoll, .photos, .videos:
            return .date
        case .other, .all:
            return .folder
        }
    }

    private func selectFolder(_ folder: FolderNode) {
        selectedFolder = folder
        selectedFile = nil
        let summary = folder.mediaSummary
        selectedLibrary = summary.photos + summary.videos > 0 ? .cameraRoll : .all
        groupMode = summary.photos + summary.videos > 0 ? .date : .folder
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Select Output Folder"
        if panel.runModal() == .OK { outputFolder = panel.url }
    }

    private func startSync() {
        guard let folder = outputFolder, let device = deviceManager.selectedDevice else { return }
        syncManager.start(
            files: filesToSync,
            device: device,
            outputURL: folder,
            organization: outputOrganization
        )
    }

    private func sidebarCount(for scope: LibraryScope) -> Int {
        allDeviceFiles.filter { scope.includes($0) }.count
    }

    private func selectedWithLivePhotoComponents(_ selectedFiles: [MediaFile]) -> [MediaFile] {
        let selectedPhotoKeys = Set(
            selectedFiles
                .filter { $0.mediaType == .photo }
                .map { livePhotoPairKey(for: $0) }
        )

        guard !selectedPhotoKeys.isEmpty else { return selectedFiles }

        let companions = allDeviceFiles.filter {
            $0.isLivePhotoComponent && selectedPhotoKeys.contains(livePhotoPairKey(for: $0))
        }

        var seen = Set<ObjectIdentifier>()
        return (selectedFiles + companions).filter {
            seen.insert(ObjectIdentifier($0.cameraFile)).inserted
        }
    }

    private func livePhotoPairKey(for file: MediaFile) -> String {
        let basename = (file.name as NSString).deletingPathExtension.uppercased()
        return "\(file.folderPath.uppercased())/\(basename)"
    }

    private func sectionSubtitle(for files: [MediaFile]) -> String {
        let summary = MediaSummary(files: files)
        var parts: [String] = []

        if summary.photos > 0 {
            parts.append("\(summary.photos) \(summary.photos == 1 ? "photo" : "photos")")
        }
        if summary.videos > 0 {
            parts.append("\(summary.videos) \(summary.videos == 1 ? "video" : "videos")")
        }
        if summary.other > 0 {
            parts.append("\(summary.other) other")
        }

        parts.append(summary.formattedSize)
        return parts.joined(separator: " - ")
    }

    private func dateGroupKey(for file: MediaFile) -> DateGroupKey {
        guard let date = file.modificationDate else { return .unknown }
        return .day(Calendar.current.startOfDay(for: date))
    }

    private func sortedDateGroupKeys(_ keys: [DateGroupKey]) -> [DateGroupKey] {
        let newestFirst = sortOption != .oldest
        return keys.sorted { lhs, rhs in
            switch (lhs, rhs) {
            case (.unknown, .unknown):
                return false
            case (.unknown, .day):
                return false
            case (.day, .unknown):
                return true
            case (.day(let left), .day(let right)):
                return newestFirst ? left > right : left < right
            }
        }
    }

    private func dateGroupID(for key: DateGroupKey) -> String {
        switch key {
        case .unknown:
            return "unknown"
        case .day(let date):
            return String(Int(date.timeIntervalSince1970))
        }
    }

    private func dateGroupTitle(for key: DateGroupKey) -> String {
        switch key {
        case .unknown:
            return "Unknown Date"
        case .day(let date):
            let calendar = Calendar.current
            if calendar.isDateInToday(date) { return "Today" }
            if calendar.isDateInYesterday(date) { return "Yesterday" }

            let formatter = DateFormatter()
            formatter.dateStyle = .full
            formatter.timeStyle = .none
            return formatter.string(from: date)
        }
    }
}

// MARK: - Sidebar
struct SidebarLibraryRow: View {
    let title: String
    let icon: String
    let count: Int
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 9) {
            Label(title, systemImage: icon)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer()
            Text("\(count)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(minWidth: 30, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? Color.accentColor.opacity(0.16) : .clear)
        .clipShape(RoundedRectangle(cornerRadius: 7))
    }
}

struct SidebarFolderRow: View {
    let folder: FolderNode
    let isSelected: Bool

    var body: some View {
        let summary = folder.mediaSummary
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Label(folder.name, systemImage: "folder")
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
                Spacer()
                Text("\(summary.total)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(minWidth: 30, alignment: .trailing)
            }
            Text(folder.path)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.leading, 22)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? Color.accentColor.opacity(0.16) : .clear)
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .help("Photos: \(summary.photos), Videos: \(summary.videos), Other: \(summary.other)")
    }
}

// MARK: - Gallery Components
struct MetricPill: View {
    let title: String
    let value: Int
    let icon: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
            Text(title)
                .foregroundStyle(.secondary)
            Text("\(value)")
                .fontWeight(.semibold)
                .monospacedDigit()
        }
        .font(.caption)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Color.secondary.opacity(0.09))
        .clipShape(RoundedRectangle(cornerRadius: 7))
    }
}

struct GallerySectionHeader: View {
    let section: FileGroupSection

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: section.icon)
                .foregroundStyle(.secondary)
            Text(section.title)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Text(section.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 2)
        .background(.bar)
    }
}

struct MediaTileView: View {
    @ObservedObject var file: MediaFile
    let tileSize: CGFloat
    let isActive: Bool
    let select: () -> Void
    let toggleSelection: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Button(action: select) {
                    thumbnail
                }
                .buttonStyle(.plain)

                Button(action: toggleSelection) {
                    Image(systemName: file.isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(file.isSelected ? Color.accentColor : Color.white)
                        .shadow(radius: 2)
                        .padding(7)
                }
                .buttonStyle(.plain)

                VStack {
                    Spacer()
                    HStack {
                        mediaBadge
                        Spacer()
                        downloadIndicator
                    }
                    .padding(7)
                }
            }
            .frame(width: tileSize, height: tileSize)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isActive ? Color.accentColor : Color.clear, lineWidth: 3)
            )

            Text(file.name)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: tileSize, alignment: .leading)
        }
        .frame(width: tileSize, alignment: .leading)
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let image = file.thumbnail {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: tileSize, height: tileSize)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.secondary.opacity(0.12))
                Image(systemName: file.mediaType.sfSymbol)
                    .font(.system(size: tileSize * 0.32))
                    .foregroundStyle(.secondary)
            }
            .frame(width: tileSize, height: tileSize)
        }
    }

    @ViewBuilder
    private var mediaBadge: some View {
        if file.mediaCategory == .videos || file.isLivePhotoComponent {
            Label(file.isLivePhotoComponent ? "Live" : "Video", systemImage: file.isLivePhotoComponent ? "livephoto" : "film")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(.regularMaterial)
                .clipShape(Capsule())
        }
    }

    @ViewBuilder
    private var downloadIndicator: some View {
        switch file.downloadState {
        case .pending:
            EmptyView()
        case .downloading(let pct):
            ProgressView(value: pct)
                .controlSize(.small)
                .frame(width: 22)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .background(.regularMaterial)
                .clipShape(Circle())
        case .failed(let message):
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.red)
                .background(.regularMaterial)
                .clipShape(Circle())
                .help(message)
        }
    }
}

struct LoadingGalleryView: View {
    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("Loading iPhone library")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct EmptyGalleryView: View {
    let hasSearch: Bool

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: hasSearch ? "magnifyingglass" : "photo.on.rectangle.angled")
                .font(.system(size: 44))
                .foregroundStyle(.quaternary)
            Text(hasSearch ? "No matches" : "No media here")
                .font(.headline)
            Text(hasSearch ? "Try a different search." : "Try another library or folder.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

final class VideoPreviewManager: NSObject, ObservableObject {
    @Published var previewURL: URL?
    @Published var isLoading = false
    @Published var errorMessage: String?

    private let previewDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("iPhoneSyncronizerVideoPreviews", isDirectory: true)
    private var activeKey: ObjectIdentifier?
    private var activeTargetURL: URL?

    func load(file: MediaFile, device: ICCameraDevice?) {
        guard file.mediaType == .video else {
            reset()
            return
        }

        let key = ObjectIdentifier(file.cameraFile)
        if activeKey == key, previewURL != nil || isLoading {
            return
        }

        activeKey = key
        previewURL = nil
        errorMessage = nil

        guard let device else {
            isLoading = false
            errorMessage = "Select an iPhone to preview this video."
            return
        }

        do {
            try FileManager.default.createDirectory(
                at: previewDirectory,
                withIntermediateDirectories: true
            )
        } catch {
            isLoading = false
            errorMessage = error.localizedDescription
            return
        }

        let targetURL = previewDirectory.appendingPathComponent(previewFilename(for: file))
        activeTargetURL = targetURL

        if FileManager.default.fileExists(atPath: targetURL.path) {
            isLoading = false
            previewURL = targetURL
            return
        }

        isLoading = true
        let options: [ICDownloadOption: Any] = [
            .downloadsDirectoryURL: previewDirectory,
            .saveAsFilename: targetURL.lastPathComponent,
            .overwrite: true
        ]

        device.requestDownloadFile(
            file.cameraFile,
            options: options,
            downloadDelegate: self,
            didDownloadSelector: #selector(VideoPreviewManager.didDownloadFile(_:error:options:contextInfo:)),
            contextInfo: nil
        )
    }

    private func reset() {
        activeKey = nil
        activeTargetURL = nil
        previewURL = nil
        isLoading = false
        errorMessage = nil
    }

    private func previewFilename(for file: MediaFile) -> String {
        let safeName = file.name
            .components(separatedBy: CharacterSet(charactersIn: "/:"))
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        return "\(file.id.uuidString)-\(safeName.isEmpty ? "preview.mov" : safeName)"
    }
}

extension VideoPreviewManager: ICCameraDeviceDownloadDelegate {
    func didDownloadFile(
        _ file: ICCameraFile,
        error: Error?,
        options: [String: Any],
        contextInfo: UnsafeMutableRawPointer?
    ) {
        DispatchQueue.main.async {
            guard self.activeKey == ObjectIdentifier(file) else { return }
            self.isLoading = false

            if let error {
                self.errorMessage = error.localizedDescription
                self.previewURL = nil
                return
            }

            self.previewURL = self.activeTargetURL
        }
    }
}

struct VideoPreviewPlayer: View {
    let url: URL
    @State private var player: AVPlayer?

    var body: some View {
        ZStack {
            if let player {
                VideoPlayer(player: player)
            } else {
                Color.black
            }
        }
        .frame(maxWidth: .infinity, minHeight: 220, maxHeight: 280)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .onAppear {
            configurePlayer(for: url)
        }
        .onChange(of: url) { newURL in
            configurePlayer(for: newURL)
        }
        .onDisappear {
            player?.pause()
        }
    }

    private func configurePlayer(for url: URL) {
        player?.pause()
        let nextPlayer = AVPlayer(url: url)
        player = nextPlayer
        nextPlayer.play()
    }
}

struct VideoPreviewPane: View {
    @ObservedObject var manager: VideoPreviewManager
    let file: MediaFile
    let device: ICCameraDevice?

    var body: some View {
        ZStack {
            if let url = manager.previewURL {
                VideoPreviewPlayer(url: url)
            } else {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.black.opacity(0.88))
                    .frame(height: 220)

                VStack(spacing: 10) {
                    if manager.isLoading {
                        ProgressView()
                            .controlSize(.small)
                        Text("Preparing video preview")
                    } else {
                        Image(systemName: "play.rectangle")
                            .font(.system(size: 42))
                        Text(manager.errorMessage ?? "Video preview unavailable")
                    }
                }
                .font(.caption)
                .foregroundStyle(.white)
            }
        }
        .onAppear {
            manager.load(file: file, device: device)
        }
        .onChange(of: file.id) { _ in
            manager.load(file: file, device: device)
        }
    }
}

// MARK: - Inspector
struct InspectorPanel: View {
    @ObservedObject var file: MediaFile
    let device: ICCameraDevice?
    let outputFolder: URL?
    let outputOrganization: OutputOrganization
    @StateObject private var videoPreviewManager = VideoPreviewManager()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                preview
                VStack(alignment: .leading, spacing: 10) {
                    Text(file.name)
                        .font(.headline)
                        .lineLimit(2)
                        .textSelection(.enabled)
                    metadataRow("Type", file.isLivePhotoComponent ? "Live Photo motion" : file.mediaType.rawValue)
                    metadataRow("Group", file.mediaCategory.rawValue)
                    metadataRow("Size", file.formattedSize)
                    metadataRow("Date", file.formattedDate)
                    metadataRow("Folder", file.folderPath.isEmpty ? "Unfiled" : file.folderPath)
                    metadataRow("Sync To", destinationDescription)
                }
            }
            .padding(18)
        }
    }

    @ViewBuilder
    private var preview: some View {
        if file.mediaType == .video {
            VideoPreviewPane(
                manager: videoPreviewManager,
                file: file,
                device: device
            )
        } else if let image = file.thumbnail {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: 280)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .shadow(radius: 2)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.secondary.opacity(0.1))
                    .frame(height: 220)
                VStack(spacing: 8) {
                    Image(systemName: file.mediaType.sfSymbol)
                        .font(.system(size: 48))
                        .foregroundStyle(.secondary)
                    Text("Preview loading")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var destinationDescription: String {
        guard let outputFolder else { return outputOrganization.rawValue }
        let base = outputFolder.lastPathComponent
        switch outputOrganization {
        case .typeAndFolder:
            return [base, file.mediaCategory.outputFolderName, file.folderPath]
                .filter { !$0.isEmpty }
                .joined(separator: "/")
        case .typeOnly:
            return [base, file.mediaCategory.outputFolderName].joined(separator: "/")
        case .originalFolders:
            return [base, file.folderPath].filter { !$0.isEmpty }.joined(separator: "/")
        case .singleFolder:
            return base
        }
    }

    private func metadataRow(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout)
                .textSelection(.enabled)
                .lineLimit(4)
        }
    }
}

struct CollectionInspector: View {
    let title: String
    let summary: MediaSummary
    let selectedCount: Int
    let outputOrganization: OutputOrganization

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.title3.weight(.semibold))
                Text(summary.formattedSize)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 10) {
                inspectorStat("Photos", summary.photos, "photo")
                inspectorStat("Videos", summary.videos, "film")
                inspectorStat("Other", summary.other, "doc")
                inspectorStat("Selected", selectedCount, "checkmark.circle")
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Sync Layout")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(outputOrganization.rawValue)
                    .font(.callout.weight(.semibold))
                Text(outputOrganization.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(18)
    }

    private func inspectorStat(_ label: String, _ value: Int, _ icon: String) -> some View {
        HStack {
            Label(label, systemImage: icon)
            Spacer()
            Text("\(value)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .font(.callout)
    }
}
