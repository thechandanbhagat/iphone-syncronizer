import SwiftUI
import ImageCaptureCore

enum FilterType: String, CaseIterable, Identifiable {
    case all = "All"
    case photos = "Photos"
    case videos = "Videos"
    case other = "Other"
    var id: String { rawValue }
}

struct ContentView: View {
    @EnvironmentObject var deviceManager: DeviceManager
    @EnvironmentObject var syncManager: SyncManager

    @State private var selectedFolder: FolderNode?
    @State private var selectedFile: MediaFile?
    @State private var filterType: FilterType = .all
    @State private var outputFolder: URL?

    var visibleFiles: [MediaFile] {
        guard let folder = selectedFolder else { return [] }
        // Use recursive so selecting DCIM shows everything, selecting 100APPLE shows just that folder.
        let all = folder.allFilesRecursively
        switch filterType {
        case .all:
            return all
        case .photos:
            return all.filter { $0.mediaType == .photo }
        case .videos:
            // Exclude Live Photo motion clips — those are .MOV paired with a .HEIC/.JPEG
            return all.filter { $0.mediaType == .video && !$0.isLivePhotoComponent }
        case .other:
            return all.filter { $0.mediaType == .other }
        }
    }

    var selectedFiles: [MediaFile] { visibleFiles.filter { $0.isSelected } }

    var body: some View {
        NavigationSplitView {
            sidebarView
                .navigationSplitViewColumnWidth(min: 180, ideal: 210)
        } content: {
            contentColumn
                .navigationSplitViewColumnWidth(min: 280, ideal: 360)
        } detail: {
            previewColumn
        }
        .frame(minWidth: 900, minHeight: 560)
    }

    // MARK: - Sidebar: devices + folder tree
    private var sidebarView: some View {
        List(selection: Binding<ICCameraDevice?>(
            get: { deviceManager.selectedDevice },
            set: { d in
                selectedFolder = nil
                selectedFile = nil
                // Defer to avoid "Publishing changes from within view updates"
                DispatchQueue.main.async {
                    if let d { deviceManager.selectDevice(d) }
                }
            }
        )) {
            Section("Devices") {
                if deviceManager.connectedDevices.isEmpty {
                    Label("No devices", systemImage: "iphone.slash")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                } else {
                    ForEach(deviceManager.connectedDevices, id: \.self) { device in
                        Label(device.name ?? "iPhone", systemImage: "iphone")
                            .tag(device)
                    }
                }
            }

            if !deviceManager.rootFolders.isEmpty {
                Section("Folders") {
                    FolderTreeView(folders: deviceManager.rootFolders, selectedFolder: $selectedFolder)
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("iPhone Sync")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    deviceManager.refresh()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(deviceManager.selectedDevice == nil || deviceManager.isLoading)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if deviceManager.isLoading {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(deviceManager.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(8)
            }
        }
    }

    // MARK: - Content: filter + file list + sync bar
    private var contentColumn: some View {
        VStack(spacing: 0) {
            if selectedFolder == nil {
                emptyFolderState
            } else {
                filterBar
                Divider()
                fileList
                Divider()
                syncBar
            }
        }
        .navigationTitle(selectedFolder?.name ?? "")
    }

    private var emptyFolderState: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(deviceManager.selectedDevice == nil
                 ? "Select a device from the sidebar"
                 : "Select a folder to browse its files")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var filterBar: some View {
        HStack {
            Picker("📂", selection: $filterType) {
                ForEach(FilterType.allCases) { t in Text(t.rawValue).tag(t) }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 300)

            Spacer()

            Button {
                let allSelected = selectedFiles.count == visibleFiles.count && !visibleFiles.isEmpty
                visibleFiles.forEach { $0.isSelected = !allSelected }
            } label: {
                Text(selectedFiles.count == visibleFiles.count && !visibleFiles.isEmpty
                     ? "Deselect All" : "Select All")
            }
            .disabled(visibleFiles.isEmpty)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var fileList: some View {
        Group {
            if visibleFiles.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("No files")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(visibleFiles) { file in
                    FileRowView(file: file)
                        .contentShape(Rectangle())
                        .background(selectedFile?.id == file.id
                            ? Color.accentColor.opacity(0.12) : .clear)
                        .onTapGesture {
                            file.isSelected.toggle()
                            selectedFile = file
                            deviceManager.requestThumbnail(for: file)
                        }
                }
                .listStyle(.inset)
            }
        }
    }

    private var syncBar: some View {
        VStack(spacing: 0) {
            if syncManager.isDownloading {
                VStack(spacing: 4) {
                    ProgressView(value: syncManager.progress)
                        .progressViewStyle(.linear)
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(syncManager.currentFileNames, id: \.self) { name in
                                Text(name)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 1) {
                            Text("\(syncManager.completedCount) / \(syncManager.totalCount)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            if !syncManager.transferSpeed.isEmpty {
                                Text(syncManager.transferSpeed)
                                    .font(.caption.bold())
                                    .foregroundStyle(.primary)
                                    .monospacedDigit()
                            }
                            if syncManager.skippedCount > 0 {
                                Text("\(syncManager.skippedCount) skipped")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.top, 8)
            }

            HStack(spacing: 10) {
                Group {
                    if let folder = outputFolder {
                        Label(folder.lastPathComponent, systemImage: "folder.fill")
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .font(.callout)
                    } else {
                        Text("No output folder")
                            .foregroundStyle(.secondary)
                            .font(.callout)
                    }
                }

                Spacer()

                Text("\(selectedFiles.count) selected")
                    .foregroundStyle(.secondary)
                    .font(.callout)

                Button("Choose…") { pickFolder() }

                if syncManager.isDownloading {
                    Button("Cancel", role: .destructive) { syncManager.cancel() }
                } else {
                    Button("Sync") { startSync() }
                        .buttonStyle(.borderedProminent)
                        .disabled(selectedFiles.isEmpty || outputFolder == nil)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
        }
        .background(.bar)
    }

    // MARK: - Detail: preview
    private var previewColumn: some View {
        Group {
            if let file = selectedFile {
                PreviewPanel(file: file)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 48))
                        .foregroundStyle(.quaternary)
                    Text("Select a file to preview")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: - Actions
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
        syncManager.start(files: selectedFiles, device: device, outputURL: folder)
    }
}

// MARK: - FolderTreeView
struct FolderTreeView: View {
    let folders: [FolderNode]
    @Binding var selectedFolder: FolderNode?

    var body: some View {
        ForEach(folders) { folder in
            if folder.children.isEmpty {
                folderRow(folder)
            } else {
                DisclosureGroup {
                    FolderTreeView(folders: folder.children, selectedFolder: $selectedFolder)
                } label: {
                    folderRow(folder)
                }
            }
        }
    }

    @ViewBuilder
    private func folderRow(_ folder: FolderNode) -> some View {
        HStack {
            Label(folder.name, systemImage: "folder")
            Spacer()
            if folder.totalCount > 0 {
                Text("\(folder.totalCount)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .contentShape(Rectangle())
        .background(selectedFolder?.id == folder.id ? Color.accentColor.opacity(0.15) : .clear)
        .cornerRadius(4)
        .onTapGesture { selectedFolder = folder }
    }
}

// MARK: - FileRowView
struct FileRowView: View {
    @ObservedObject var file: MediaFile

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: file.isSelected ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(file.isSelected ? Color.accentColor : Color.secondary)
                .font(.title3)

            Group {
                if let img = file.thumbnail {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.secondary.opacity(0.1))
                            .frame(width: 44, height: 44)
                        Image(systemName: file.mediaType.sfSymbol)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(file.name)
                        .lineLimit(1)
                    if file.isLivePhotoComponent {
                        Text("Live")
                            .font(.caption2)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.2))
                            .foregroundStyle(.orange)
                            .clipShape(Capsule())
                    }
                }
                HStack(spacing: 6) {
                    Text(file.formattedSize)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(file.formattedDate)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer()

            downloadIndicator
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var downloadIndicator: some View {
        switch file.downloadState {
        case .pending:
            Color.clear.frame(width: 28, height: 28)
        case .downloading(let pct):
            ZStack {
                Circle()
                    .stroke(Color.secondary.opacity(0.25), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: pct > 0 ? CGFloat(pct) : 0.05)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.2), value: pct)
            }
            .frame(width: 22, height: 22)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.title3)
        case .failed(let msg):
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.red)
                .font(.title3)
                .help(msg)
        }
    }
}

// MARK: - PreviewPanel
struct PreviewPanel: View {
    @ObservedObject var file: MediaFile

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let img = file.thumbnail {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: 360)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .shadow(radius: 4)
                        .padding(.horizontal)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color.secondary.opacity(0.08))
                            .frame(height: 240)
                        VStack(spacing: 8) {
                            Image(systemName: file.mediaType.sfSymbol)
                                .font(.system(size: 56))
                                .foregroundStyle(.secondary)
                            Text("Loading preview…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ProgressView().controlSize(.small)
                        }
                    }
                    .padding(.horizontal)
                }

                VStack(alignment: .leading, spacing: 8) {
                    metadataRow(label: "Name", value: file.name)
                    metadataRow(label: "Type", value: file.isLivePhotoComponent
                        ? "Live Photo (motion)"
                        : file.mediaType.rawValue)
                    metadataRow(label: "Size", value: file.formattedSize)
                    metadataRow(label: "Modified", value: file.formattedDate)
                    metadataRow(label: "Folder", value: file.folderName)
                }
                .padding(.horizontal)
                .padding(.bottom)
            }
            .padding(.top)
        }
    }

    @ViewBuilder
    private func metadataRow(label: String, value: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .trailing)
            Text(value)
                .font(.caption)
                .textSelection(.enabled)
            Spacer()
        }
    }
}
