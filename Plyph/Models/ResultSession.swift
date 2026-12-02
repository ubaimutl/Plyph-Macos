import AppKit
import Combine
import Foundation

struct DiscussionTurn: Identifiable, Equatable {
    enum Role: String, Equatable {
        case user
        case assistant
    }

    let id = UUID()
    let role: Role
    let content: String
    let currentResult: String?
    let revision: Int?

    init(role: Role, content: String, currentResult: String? = nil, revision: Int? = nil) {
        self.role = role
        self.content = content
        self.currentResult = currentResult
        self.revision = revision
    }
}

@MainActor
final class ResultSession: ObservableObject {
    let actionTitle: String
    let actionIconName: String
    let providerBadge: String
    let originalText: String?
    let canReplace: Bool
    let replaceDisabledReason: String?
    let anchorPoint: NSPoint
    let selectionRect: NSRect?
    let prefersRawMarkdown: Bool

    @Published var revisions: [String]
    @Published var revisionIndex: Int = 0
    @Published var showChanges: Bool
    @Published var sideBySideCompare: Bool = false
    @Published var renderMarkdownPreview: Bool
    @Published var wrapText: Bool = true
    @Published var pinned: Bool = false
    @Published var discussion: [DiscussionTurn] = []
    @Published var refineDraft: String = ""
    @Published var discussDraft: String = ""
    @Published var isFollowUpBusy: Bool = false
    @Published var statusError: String?

    private var userChoseRawEdit = false

    let onRefine: ((String, String) async throws -> String)?
    let onDiscuss: (([DiscussionTurn]) async throws -> String)?
    private let onReplace: (String) -> Void
    private let onCopy: (String) -> Void
    private let onCancel: () -> Void

    private(set) var finished = false

    init(
        initialResult: String,
        actionTitle: String,
        actionIconName: String,
        providerBadge: String,
        originalText: String?,
        showChanges: Bool,
        prefersRawMarkdown: Bool = false,
        canReplace: Bool,
        replaceDisabledReason: String?,
        anchorPoint: NSPoint,
        selectionRect: NSRect?,
        onRefine: ((String, String) async throws -> String)?,
        onDiscuss: (([DiscussionTurn]) async throws -> String)?,
        onReplace: @escaping (String) -> Void,
        onCopy: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        let normalizedInitial = initialResult.replacingOccurrences(of: "\r\n", with: "\n")
        self.revisions = [normalizedInitial]
        self.actionTitle = actionTitle
        self.actionIconName = actionIconName
        self.providerBadge = providerBadge
        self.originalText = originalText?.replacingOccurrences(of: "\r\n", with: "\n")
        self.showChanges = showChanges
        self.prefersRawMarkdown = prefersRawMarkdown
        self.renderMarkdownPreview = !showChanges
            && !prefersRawMarkdown
            && MarkdownParser.containsMarkdownFormatting(normalizedInitial)
        self.canReplace = canReplace
        self.replaceDisabledReason = replaceDisabledReason
        self.anchorPoint = anchorPoint
        self.selectionRect = selectionRect
        self.onRefine = onRefine
        self.onDiscuss = onDiscuss
        self.onReplace = onReplace
        self.onCopy = onCopy
        self.onCancel = onCancel
    }

    var currentText: String {
        get {
            guard !revisions.isEmpty else { return "" }
            let idx = min(max(0, revisionIndex), revisions.count - 1)
            return revisions[idx]
        }
        set {
            guard !revisions.isEmpty else { return }
            let idx = min(max(0, revisionIndex), revisions.count - 1)
            let normalized = newValue.replacingOccurrences(of: "\r\n", with: "\n")
            if revisions[idx] != normalized {
                revisions[idx] = normalized
            }
            if !hasOriginalDiff && showChanges {
                showChanges = false
            }
        }
    }

    var hasOriginalDiff: Bool {
        guard let originalText else { return false }
        return currentText != originalText
    }

    var canGoPreviousRevision: Bool {
        revisionIndex > 0 && !isFollowUpBusy
    }

    var canGoNextRevision: Bool {
        revisionIndex < revisions.count - 1 && !isFollowUpBusy
    }

    var hasFollowUp: Bool {
        onRefine != nil || onDiscuss != nil
    }

    var hasMarkdownFormatting: Bool {
        MarkdownParser.containsMarkdownFormatting(currentText)
    }

    func setMarkdownPreview(_ enabled: Bool) {
        renderMarkdownPreview = enabled
        userChoseRawEdit = !enabled
        if enabled {
            showChanges = false
            sideBySideCompare = false
        }
    }

    func switchRevision(by delta: Int) {
        guard !revisions.isEmpty else { return }
        let next = min(max(0, revisionIndex + delta), revisions.count - 1)
        guard next != revisionIndex else { return }
        revisionIndex = next
        if !hasOriginalDiff && showChanges {
            showChanges = false
        }
        if renderMarkdownPreview && !hasMarkdownFormatting {
            renderMarkdownPreview = false
        }
    }

    func removeMarkdownInCurrentText() {
        let cleaned = MarkdownTextCleaner.plainText(from: currentText)
        if cleaned != currentText {
            currentText = cleaned
        }
        if !hasMarkdownFormatting {
            renderMarkdownPreview = false
        }
    }

    func submitRefine(_ instruction: String) async {
        let trimmed = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isFollowUpBusy, let onRefine else { return }
        isFollowUpBusy = true
        statusError = nil
        defer { isFollowUpBusy = false }

        do {
            let updated = try await onRefine(currentText, trimmed)
                .replacingOccurrences(of: "\r\n", with: "\n")
            revisions.append(updated)
            revisionIndex = revisions.count - 1
            if MarkdownParser.requestsMarkdownOutput(trimmed) {
                renderMarkdownPreview = false
                userChoseRawEdit = true
            } else if !prefersRawMarkdown && !userChoseRawEdit && !showChanges && !sideBySideCompare {
                renderMarkdownPreview = MarkdownParser.containsMarkdownFormatting(updated)
            }
            refineDraft = ""
        } catch is CancellationError {
        } catch {
            statusError = error.localizedDescription
        }
    }

    func submitDiscuss(_ question: String) async {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isFollowUpBusy, let onDiscuss else { return }
        isFollowUpBusy = true
        statusError = nil
        defer { isFollowUpBusy = false }

        let userTurn = DiscussionTurn(
            role: .user,
            content: trimmed,
            currentResult: currentText,
            revision: revisionIndex + 1)
        let history = discussion + [userTurn]

        do {
            let reply = try await onDiscuss(history)
            discussion.append(userTurn)
            discussion.append(DiscussionTurn(role: .assistant, content: reply))
            discussDraft = ""
        } catch is CancellationError {
        } catch {
            statusError = error.localizedDescription
        }
    }

    func completeReplace() {
        guard !finished, canReplace else { return }
        finished = true
        onReplace(currentText)
    }

    func completeCopy() {
        guard !finished else { return }
        finished = true
        onCopy(currentText)
    }

    func completeCancel() {
        guard !finished else { return }
        finished = true
        onCancel()
    }

    static func shouldAutoEnlarge(_ text: String, modePreference: String) -> Bool {
        let pref = modePreference.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if pref == "compact" { return false }
        if text.count > 700 { return true }
        var lines = 1
        for ch in text where ch == "\n" {
            lines += 1
            if lines > 10 { return true }
        }
        return false
    }
}
