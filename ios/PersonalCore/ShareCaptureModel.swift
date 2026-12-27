import Foundation
import Observation

/// State of the share extension's compose screen: shows the URL and selected excerpt, saves to the
/// protected handoff queue, and only shows a local receipt after the handoff write succeeded.
@MainActor
@Observable
public final class ShareCaptureModel {
    public enum Phase: Equatable, Sendable {
        case ready
        case duplicatePrompt(ShareKnownLink)
        case saved(ShareHandoffReceipt)
        case failed(String)
    }

    public let input: ShareSaveInput
    public let requestId: String
    public private(set) var phase: Phase = .ready

    private let queue: ShareHandoffQueue?
    private let clock: any TimelineClock
    private let onFinish: ((Bool) -> Void)?

    public init(
        input: ShareSaveInput,
        queue: ShareHandoffQueue?,
        clock: any TimelineClock = SystemTimelineClock(),
        requestId: String = UUID().uuidString,
        onFinish: ((Bool) -> Void)? = nil
    ) {
        self.input = input
        self.queue = queue
        self.clock = clock
        self.requestId = requestId
        self.onFinish = onFinish
    }

    public init(
        errorMessage: String,
        requestId: String = UUID().uuidString,
        onFinish: ((Bool) -> Void)? = nil
    ) {
        self.input = ShareSaveInput(url: "", excerpt: "", source: "")
        self.queue = nil
        self.clock = SystemTimelineClock()
        self.requestId = requestId
        self.onFinish = onFinish
        self.phase = .failed(errorMessage)
    }

    public var trimmedExcerpt: String {
        input.excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var excerptDisplayText: String {
        let trimmed = trimmedExcerpt
        return trimmed.isEmpty ? "未提供摘录" : trimmed
    }

    public var sourceDisplayText: String {
        let trimmed = input.source.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let url = (try? SharedLinkValidator.validate(urlText: input.url)) ?? input.url
        let host = SharedLinkValidator.hostText(for: url)
        return host.isEmpty ? "未提供来源" : host
    }

    public var bodyNoticeText: String { SavedLinkBodyStatus.unavailable.displayTitle }

    public var canSave: Bool {
        switch phase {
        case .ready, .failed:
            return true
        default:
            return false
        }
    }

    public func save() {
        guard canSave else { return }
        performSave(mode: .new, existingLinkId: nil, promptOnDuplicate: true)
    }

    public func chooseAppend() {
        guard case .duplicatePrompt(let match) = phase else { return }
        performSave(mode: .appendExisting, existingLinkId: match.id, promptOnDuplicate: false)
    }

    public func chooseSaveIndependently() {
        guard case .duplicatePrompt = phase else { return }
        performSave(mode: .saveIndependent, existingLinkId: nil, promptOnDuplicate: false)
    }

    public func cancel() {
        onFinish?(false)
    }

    public func finish() {
        if case .saved = phase {
            onFinish?(true)
        }
    }

    private func performSave(
        mode: SharedLinkReshareMode,
        existingLinkId: String?,
        promptOnDuplicate: Bool
    ) {
        let validatedURL: String
        do {
            validatedURL = try SharedLinkValidator.validate(urlText: input.url)
        } catch let error as ShareHandoffError {
            phase = .failed(error.displayMessage)
            return
        } catch {
            phase = .failed(ShareHandoffError.unsupportedScheme(input.url).displayMessage)
            return
        }

        guard UUID(uuidString: requestId) != nil else {
            phase = .failed(ShareHandoffError.invalidRequestId.displayMessage)
            return
        }
        guard let queue else {
            phase = .failed(ShareHandoffError.storageUnavailable.displayMessage)
            return
        }

        if promptOnDuplicate {
            let known = (try? queue.knownLinks(excludingRequestId: requestId)) ?? []
            if let match = known.first(where: { $0.url == validatedURL }) {
                phase = .duplicatePrompt(match)
                return
            }
        }

        let source = resolvedSource(for: validatedURL)
        let now = clock.now()
        let handoff = SharedLinkHandoff(
            requestId: requestId,
            url: validatedURL,
            excerpt: trimmedExcerpt,
            source: source,
            mode: mode,
            existingLinkId: existingLinkId,
            createdAt: now
        )
        do {
            let receipt = try queue.enqueue(handoff, savedAt: now)
            phase = .saved(receipt)
        } catch let error as ShareHandoffError {
            phase = .failed(error.displayMessage)
        } catch {
            phase = .failed(ShareHandoffError.writeFailed(error.localizedDescription).displayMessage)
        }
    }

    private func resolvedSource(for validatedURL: String) -> String {
        let trimmed = input.source.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? SharedLinkValidator.hostText(for: validatedURL) : trimmed
    }
}
