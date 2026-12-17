import SwiftUI
import PhotosUI

struct EditSongView: View {
    let song: Song
    @EnvironmentObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var artist: String
    @State private var album: String
    @State private var newArtworkData: Data?
    @State private var showPhotoPicker = false

    init(song: Song) {
        self.song = song
        _title = State(initialValue: song.title)
        _artist = State(initialValue: song.artist)
        _album = State(initialValue: song.album)
    }

    private var sourceLabel: String {
        switch song.source {
        case .youtube: return "YouTube"
        case .directURL: return "Web Bağlantısı"
        case .local: return "Yerel Dosya"
        }
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    HStack {
                        Spacer()
                        VStack(spacing: 10) {
                            if let data = newArtworkData, let uiImage = UIImage(data: data) {
                                Image(uiImage: uiImage)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                                    .frame(width: 150, height: 150)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            } else {
                                ArtworkView(fileName: song.artworkFile, size: 150, cornerRadius: 14, seed: song.title)
                            }
                            Button("Kapak Fotoğrafını Değiştir") {
                                showPhotoPicker = true
                            }
                            .font(.subheadline.weight(.medium))
                        }
                        Spacer()
                    }
                    .padding(.vertical, 8)
                }

                Section(header: Text("Etiketler")) {
                    TextField("Şarkı Adı", text: $title)
                    TextField("Sanatçı", text: $artist)
                    TextField("Albüm", text: $album)
                }

                Section(header: Text("Dosya Bilgisi")) {
                    LabeledRow(label: "Format", value: song.fileExtension)
                    LabeledRow(label: "Klasör", value: song.folderName)
                    LabeledRow(label: "Süre", value: Formatters.time(song.duration))
                    LabeledRow(label: "Boyut", value: Formatters.bytes(song.fileSize))
                    LabeledRow(label: "Kaynak", value: sourceLabel)
                    LabeledRow(label: "Çalma Sayısı", value: "\(song.playCount)")
                }
            }
            .navigationTitle("Bilgileri Düzenle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("İptal") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        save()
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showPhotoPicker) {
                PhotoPicker { data in
                    newArtworkData = data
                }
            }
        }
    }

    private func save() {
        var updated = song
        let t = title.trimmingCharacters(in: .whitespaces)
        let a = artist.trimmingCharacters(in: .whitespaces)
        let al = album.trimmingCharacters(in: .whitespaces)
        updated.title = t.isEmpty ? song.title : t
        updated.artist = a.isEmpty ? "Bilinmeyen Sanatçı" : a
        updated.album = al.isEmpty ? "Bilinmeyen Albüm" : al
        library.update(updated)
        if let data = newArtworkData {
            library.setArtwork(data, for: song.id)
        }
        library.showToast("Kaydedildi")
    }
}

struct LabeledRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            Text(value).foregroundColor(.secondary)
        }
    }
}

struct PhotoPicker: UIViewControllerRepresentable {
    let onPick: (Data) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPick: (Data) -> Void
        init(onPick: @escaping (Data) -> Void) { self.onPick = onPick }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard let provider = results.first?.itemProvider,
                  provider.canLoadObject(ofClass: UIImage.self) else { return }
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                if let image = object as? UIImage,
                   let data = image.jpegData(compressionQuality: 0.9) {
                    DispatchQueue.main.async { self.onPick(data) }
                }
            }
        }
    }
}
