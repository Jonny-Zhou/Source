import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.colorScheme) var scheme
    @State private var showDebug = false
    @State private var editingID: UUID? = nil
    @State private var pickerItem: PhotosPickerItem? = nil
    @State private var showPicker = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                GlassMetalView()
                    .ignoresSafeArea()

                ForEach(state.modules) { m in
                    ModuleOverlay(module: m, screenSize: geo.size,
                                  onEdit: { editingID = m.id })
                }

                VStack {
                    HStack(spacing: 10) {
                        capsuleButton(title: "添加", icon: "plus") {
                            state.addModule(screenSize: geo.size)
                        }
                        Spacer()
                        Menu {
                            Button("选择图片或视频", systemImage: "photo.on.rectangle") { showPicker = true }
                            Button("恢复系统背景", systemImage: "circle.lefthalf.filled") {
                                state.wallpaperKind = .system
                                state.wallpaperVersion += 1
                                state.save()
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "photo")
                                Text("壁纸")
                            }
                            .font(.system(size: 15, weight: .semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                        }
                        capsuleButton(title: "调试", icon: "slider.horizontal.3") {
                            showDebug = true
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    Spacer()
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { state.selectedID = nil }
        }
        .photosPicker(isPresented: $showPicker, selection: $pickerItem,
                      matching: .any(of: [.images, .videos]))
        .onChange(of: pickerItem) { item in
            guard let item else { return }
            Task { await importWallpaper(item) }
        }
        .sheet(isPresented: $showDebug) {
            DebugPanel()
                .environmentObject(state)
        }
        .sheet(item: Binding(get: { editingID.map { IDBox(id: $0) } },
                             set: { editingID = $0?.id })) { box in
            if let m = state.module(with: box.id) {
                ModuleEditor(moduleID: m.id)
                    .environmentObject(state)
            }
        }
    }

    private func capsuleButton(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                Text(title)
            }
            .font(.system(size: 15, weight: .semibold))
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    private func importWallpaper(_ item: PhotosPickerItem) async {
        if let movie = try? await item.loadTransferable(type: MovieFile.self) {
            let dst = state.wallpaperVideoURL
            try? FileManager.default.removeItem(at: dst)
            try? FileManager.default.copyItem(at: movie.url, to: dst)
            state.wallpaperKind = .video
            state.wallpaperVersion += 1
            state.save()
            return
        }
        if let data = try? await item.loadTransferable(type: Data.self),
           let img = UIImage(data: data),
           let jpg = img.jpegData(compressionQuality: 0.9) {
            try? jpg.write(to: state.wallpaperImageURL, options: .atomic)
            state.wallpaperKind = .image
            state.wallpaperVersion += 1
            state.save()
        }
    }
}

struct IDBox: Identifiable { let id: UUID }

struct MovieFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let dst = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString + ".mov")
            try FileManager.default.copyItem(at: received.file, to: dst)
            return MovieFile(url: dst)
        }
    }
}
