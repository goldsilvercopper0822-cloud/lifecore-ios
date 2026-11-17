import Social
import UniformTypeIdentifiers
import UIKit

final class TaskShareController: SLComposeServiceViewController {
    override func isContentValid() -> Bool { true }
    override func configurationItems() -> [Any]! { [] }

    override func didSelectPost() {
        let typed = contentText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let context = extensionContext
        Task { @MainActor in
            let items = context?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
            let providers = items.flatMap { $0.attachments ?? [] }
            let link: URL?
            if let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.url.identifier) }) {
                let value = await Self.loadURL(from: provider)
                link = value.flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
            } else {
                link = nil
            }
            let image: Data?
            if let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }) {
                image = await Self.loadImage(from: provider)
            } else {
                image = nil
            }
            var text = typed.isEmpty ? items.compactMap { $0.attributedContentText?.string }.first ?? "" : typed
            if text.isEmpty,
               let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) }) {
                text = await Self.loadPlainText(from: provider) ?? ""
            }
            text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(10_000))
            guard !text.isEmpty || link != nil || image != nil else {
                context?.cancelRequest(withError: CocoaError(.fileReadCorruptFile))
                return
            }
            do {
                try SharedCapture.save(SharedCapture(id: UUID(), text: text, link: link, image: image))
                context?.completeRequest(returningItems: nil)
            } catch {
                context?.cancelRequest(withError: error)
            }
        }
    }

    private static func loadURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                continuation.resume(returning: item as? URL)
            }
        }
    }

    private static func loadPlainText(from provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                continuation.resume(returning: item as? String)
            }
        }
    }

    private static func loadImage(from provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                guard let data, data.count <= 12_000_000 else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: data)
            }
        }
    }
}
