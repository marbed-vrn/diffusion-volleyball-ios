import DiffusionCore
import PhotosUI
import SwiftUI

struct LogoPicker: View {
    @Binding var logo: String
    let client: Base44Client
    @Environment(Account.self) private var account
    @State private var item: PhotosPickerItem?
    @State private var isBusy = false
    @State private var problem = Problem()

    var body: some View {
        HStack {
            PhotosPicker(selection: $item, matching: .images) {
                HStack {
                    if isBusy {
                        ProgressView().frame(width: 56, height: 40)
                    } else if !logo.isEmpty {
                        LogoImage(logo: logo)
                    }
                    Text(logo.isEmpty ? "Choisir un logo" : "Changer le logo")
                }
            }
            .disabled(isBusy)
            Spacer()
            if !logo.isEmpty {
                Button("Retirer le logo", systemImage: "xmark.circle.fill") { logo = "" }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.borderless)
        .onChange(of: item) { _, item in
            guard let item else { return }
            upload(item)
        }
        .alert(problem)
    }

    private func upload(_ picked: PhotosPickerItem) {
        isBusy = true
        Task {
            await problem.catching(account) {
                guard let data = try await picked.loadTransferable(type: Data.self), let png = UIImage(data: data)?.logoPNG else {
                    problem.message = "Cette image n'a pas pu être lue. Essayez un fichier PNG ou JPG."
                    return
                }
                logo = try await client.uploadLogo(png: png)
            }
            isBusy = false
            item = nil
        }
    }
}

struct LogoImage: View {
    let logo: String

    var body: some View {
        AsyncImage(url: URL(string: logo)) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
            .padding(4)
            .frame(width: 56, height: 40)
            .background(.white, in: .rect(cornerRadius: 6))
    }
}

private extension UIImage {
    /// PNG de 600 pixels au plus : la transparence est gardée et le fichier reste léger.
    var logoPNG: Data? {
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, 600 / max(size.width, size.height))
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: target, format: format).pngData { _ in draw(in: CGRect(origin: .zero, size: target)) }
    }
}
