import UIKit
import SwiftUI
import UniformTypeIdentifiers
import PersonalCore

/// System share sheet entry: reads only the shared URL and the text/title the user shared or
/// selected, then hands control to `ShareCaptureView` backed by the protected transfer queue.
final class ShareViewController: UIViewController {
    private var hostingController: UIHostingController<ShareCaptureView>?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []

        Task { @MainActor in
            let payload = await ShareInputReader.read(items: items)
            let model: ShareCaptureModel
            do {
                let input = try payload.resolvedInput()
                model = ShareCaptureModel(
                    input: input,
                    queue: ShareHandoffQueue.defaultQueue(),
                    onFinish: { [weak self] saved in
                        self?.finish(saved: saved)
                    }
                )
            } catch let error as ShareHandoffError {
                model = ShareCaptureModel(
                    errorMessage: error.displayMessage,
                    onFinish: { [weak self] saved in
                        self?.finish(saved: saved)
                    }
                )
            } catch {
                model = ShareCaptureModel(
                    errorMessage: ShareHandoffError.writeFailed(error.localizedDescription).displayMessage,
                    onFinish: { [weak self] saved in
                        self?.finish(saved: saved)
                    }
                )
            }
            let host = UIHostingController(rootView: ShareCaptureView(model: model))
            addChild(host)
            host.view.frame = view.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(host.view)
            host.didMove(toParent: self)
            hostingController = host
        }
    }

    private func finish(saved: Bool) {
        if saved {
            extensionContext?.completeRequest(returningItems: nil)
        } else {
            extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
        }
    }
}

/// Collects the shared URL, page title and text from `NSExtensionItem` attachments. Safari's
/// property list comes from `SharePage.js` (title, URL, selected text); other apps share a URL
/// attachment and/or plain text.
enum ShareInputReader {
    @MainActor
    static func read(items: [NSExtensionItem]) async -> ShareExtensionPayload {
        var payload = ShareExtensionPayload()
        for item in items {
            if let content = item.attributedContentText?.string,
               !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                payload.textPieces.append(content)
            }
            if let title = item.attributedTitle?.string,
               !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               payload.attributedTitle == nil {
                payload.attributedTitle = title
            }
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier) {
                    if let hint = await loadPageHint(provider) {
                        payload.mergePage(hint)
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    if let urlText = await loadURLString(provider) {
                        payload.attachmentURLs.append(urlText)
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
                            || provider.hasItemConformingToTypeIdentifier(UTType.text.identifier) {
                    if let text = await loadText(provider) {
                        payload.textPieces.append(text)
                    }
                }
            }
        }
        return payload
    }

    @MainActor
    private static func loadPageHint(_ provider: NSItemProvider) async -> SharePageHint? {
        await withCheckedContinuation { (continuation: CheckedContinuation<SharePageHint?, Never>) in
            provider.loadItem(forTypeIdentifier: UTType.propertyList.identifier, options: nil) { item, _ in
                let hint = (item as? [String: Any]).flatMap {
                    ShareExtensionPayload.page(fromPreprocessingPlist: $0)
                }
                continuation.resume(returning: hint)
            }
        }
    }

    @MainActor
    private static func loadURLString(_ provider: NSItemProvider) async -> String? {
        let direct: String? = await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                if let url = item as? NSURL {
                    continuation.resume(returning: url.absoluteString)
                } else if let url = item as? URL {
                    continuation.resume(returning: url.absoluteString)
                } else if let string = item as? NSString {
                    continuation.resume(returning: string as String)
                } else if let data = item as? NSData, let text = String(data: data as Data, encoding: .utf8) {
                    continuation.resume(returning: text)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
        if let direct { return direct }
        return await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            provider.loadDataRepresentation(forTypeIdentifier: UTType.url.identifier) { data, _ in
                let text = data.flatMap { String(data: $0, encoding: .utf8) }
                continuation.resume(returning: text)
            }
        }
    }

    @MainActor
    private static func loadText(_ provider: NSItemProvider) async -> String? {
        let typeIdentifier = provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
            ? UTType.plainText.identifier
            : (provider.hasItemConformingToTypeIdentifier(UTType.text.identifier)
                ? UTType.text.identifier
                : nil)
        if let typeIdentifier {
            let direct: String? = await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
                provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                    if let string = item as? NSString {
                        continuation.resume(returning: string as String)
                    } else if let data = item as? NSData {
                        continuation.resume(returning: String(data: data as Data, encoding: .utf8))
                    } else {
                        continuation.resume(returning: nil)
                    }
                }
            }
            if let direct { return direct }
        }
        return await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            provider.loadDataRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier) { data, _ in
                let text = data.flatMap { String(data: $0, encoding: .utf8) }
                continuation.resume(returning: text)
            }
        }
    }
}
