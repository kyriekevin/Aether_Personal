import SwiftUI
import PersonalCore

enum LocalResultEditorMode: Equatable, Identifiable {
    case add
    case edit(LocalResult)
    case editParseCandidate(NoteParseCandidate)

    var id: String {
        switch self {
        case .add:
            return "add"
        case .edit(let result):
            return result.id.uuidString
        case .editParseCandidate(let candidate):
            return "parse-\(candidate.id.uuidString)"
        }
    }
}

enum LocalResultEditorSubmission: Equatable {
    case add([LocalResultDraft])
    case edit(LocalResultKind)
}

private extension View {
    /// Card chrome shared by every editor section.
    func localResultEditorCardChrome() -> some View {
        self
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
    }

    /// Input field chrome shared by the amount and promise fields.
    func localResultEditorFieldChrome() -> some View {
        self
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.tertiarySystemGroupedBackground))
            )
    }
}

/// Manual, model-free editor for local results. In `.add` mode it splits one raw note into an
/// expense candidate, a coffee and a promise in one commit; in `.edit` mode it corrects a single
/// suggestion in place.
struct LocalResultEditorSheet: View {
    let mode: LocalResultEditorMode
    /// Returns nil when the change was saved, or a user-facing error message shown inside the sheet.
    let onSubmit: (LocalResultEditorSubmission) -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var includeExpense: Bool
    @State private var includeCoffee: Bool
    @State private var includePromise: Bool
    @State private var expenseText: String
    @State private var coffeeCups: Int
    @State private var promiseText: String
    @State private var errorMessage: String?

    init(mode: LocalResultEditorMode, onSubmit: @escaping (LocalResultEditorSubmission) -> String?) {
        self.mode = mode
        self.onSubmit = onSubmit
        switch mode {
        case .add:
            _includeExpense = State(initialValue: true)
            _includeCoffee = State(initialValue: true)
            _includePromise = State(initialValue: true)
            _expenseText = State(initialValue: "")
            _coffeeCups = State(initialValue: 1)
            _promiseText = State(initialValue: "")
        case .edit(let result):
            switch result.kind {
            case .expenseCandidate(let amountCents):
                _includeExpense = State(initialValue: true)
                _includeCoffee = State(initialValue: false)
                _includePromise = State(initialValue: false)
                _expenseText = State(initialValue: LocalResultKind.yuanInputText(cents: amountCents))
                _coffeeCups = State(initialValue: 1)
                _promiseText = State(initialValue: "")
            case .coffee(let cups):
                _includeExpense = State(initialValue: false)
                _includeCoffee = State(initialValue: true)
                _includePromise = State(initialValue: false)
                _expenseText = State(initialValue: "")
                _coffeeCups = State(initialValue: cups)
                _promiseText = State(initialValue: "")
            case .promise(let text):
                _includeExpense = State(initialValue: false)
                _includeCoffee = State(initialValue: false)
                _includePromise = State(initialValue: true)
                _expenseText = State(initialValue: "")
                _coffeeCups = State(initialValue: 1)
                _promiseText = State(initialValue: text)
            }
        case .editParseCandidate(let candidate):
            switch candidate.kind {
            case .expenseCandidate(let amountCents):
                _includeExpense = State(initialValue: true)
                _includeCoffee = State(initialValue: false)
                _includePromise = State(initialValue: false)
                _expenseText = State(initialValue: LocalResultKind.yuanInputText(cents: amountCents))
                _coffeeCups = State(initialValue: 1)
                _promiseText = State(initialValue: "")
            case .coffee(let cups):
                _includeExpense = State(initialValue: false)
                _includeCoffee = State(initialValue: true)
                _includePromise = State(initialValue: false)
                _expenseText = State(initialValue: "")
                _coffeeCups = State(initialValue: cups)
                _promiseText = State(initialValue: "")
            case .promise(let text):
                _includeExpense = State(initialValue: false)
                _includeCoffee = State(initialValue: false)
                _includePromise = State(initialValue: true)
                _expenseText = State(initialValue: "")
                _coffeeCups = State(initialValue: 1)
                _promiseText = State(initialValue: text)
            }
        }
    }

    private var isAddMode: Bool {
        if case .add = mode { return true }
        return false
    }

    private var editingCategory: LocalResultCategory? {
        switch mode {
        case .add:
            return nil
        case .edit(let result):
            return result.category
        case .editParseCandidate(let candidate):
            return candidate.category
        }
    }

    private var navigationTitleText: String {
        switch mode {
        case .add:
            return "手动添加本地结果"
        case .edit(let result):
            return "修改\(result.categoryText)"
        case .editParseCandidate(let candidate):
            return "修改\(candidate.category.displayTitle)建议"
        }
    }

    private var confirmTitle: String {
        isAddMode ? "添加为建议" : "保存修正"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("不调用模型。每项可单独修正、撤销；原文不会被改动。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if isAddMode {
                        if includeExpense {
                            expenseSection
                        } else {
                            collapsedToggle(.expenseCandidate, isOn: $includeExpense)
                        }
                        if includeCoffee {
                            coffeeSection(showToggle: true)
                        } else {
                            collapsedToggle(.coffee, isOn: $includeCoffee)
                        }
                        if includePromise {
                            promiseSection(showToggle: true)
                        } else {
                            collapsedToggle(.promise, isOn: $includePromise)
                        }
                    } else if let category = editingCategory {
                        switch category {
                        case .expenseCandidate:
                            expenseSection
                        case .coffee:
                            coffeeSection(showToggle: false)
                        case .promise:
                            promiseSection(showToggle: false)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle(navigationTitleText)
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                actionBar
            }
        }
    }

    private var actionBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("localResultEditor.error")
            }
            AdaptiveRow(horizontalSpacing: 12, verticalSpacing: 10) {
                Button {
                    dismiss()
                } label: {
                    Text("取消")
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("localResultEditor.cancel")
            } trailing: {
                Button {
                    submit()
                } label: {
                    Text(confirmTitle)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .accessibilityIdentifier("localResultEditor.confirm")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var expenseSection: some View {
        let category = LocalResultCategory.expenseCandidate
        return VStack(alignment: .leading, spacing: 10) {
            if isAddMode {
                Toggle(category.displayTitle, isOn: $includeExpense)
                    .font(.headline)
                    .accessibilityIdentifier("localResultEditor.include.\(category.rawValue)")
            } else {
                sectionHeader(category)
            }
            HStack(spacing: 8) {
                TextField(category.editorInputPlaceholder, text: $expenseText)
                    .font(.body.monospacedDigit())
                    .keyboardType(.decimalPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .localResultEditorFieldChrome()
                    .accessibilityIdentifier("localResultEditor.expense.amount")
                    .accessibilityLabel(category.editorInputAccessibilityLabel)
                if !expenseText.isEmpty {
                    clearFieldButton(label: "清除金额", identifier: "localResultEditor.expense.clear") {
                        expenseText = ""
                    }
                }
            }
            sectionHint(category)
        }
        .localResultEditorCardChrome()
    }

    private func coffeeSection(showToggle: Bool) -> some View {
        let category = LocalResultCategory.coffee
        return VStack(alignment: .leading, spacing: 10) {
            if showToggle {
                Toggle(category.displayTitle, isOn: $includeCoffee)
                    .font(.headline)
                    .accessibilityIdentifier("localResultEditor.include.\(category.rawValue)")
            } else {
                sectionHeader(category)
            }
            HStack(spacing: 12) {
                Text("杯数")
                    .font(.body)
                Stepper("", value: $coffeeCups, in: 1...99)
                    .labelsHidden()
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("localResultEditor.coffee.cups")
                    .accessibilityLabel(category.editorInputAccessibilityLabel)
                Text("\(coffeeCups) 杯")
                    .font(.body.monospacedDigit())
                    .accessibilityIdentifier("localResultEditor.coffee.cupsValue")
                    .accessibilityLabel("\(coffeeCups) 杯")
            }
            sectionHint(category)
        }
        .localResultEditorCardChrome()
    }

    private func promiseSection(showToggle: Bool) -> some View {
        let category = LocalResultCategory.promise
        return VStack(alignment: .leading, spacing: 10) {
            if showToggle {
                Toggle(category.displayTitle, isOn: $includePromise)
                    .font(.headline)
                    .accessibilityIdentifier("localResultEditor.include.\(category.rawValue)")
            } else {
                sectionHeader(category)
            }
            HStack(spacing: 8) {
                TextField(category.editorInputPlaceholder, text: $promiseText)
                    .font(.body)
                    .localResultEditorFieldChrome()
                    .accessibilityIdentifier("localResultEditor.promise.text")
                    .accessibilityLabel(category.editorInputAccessibilityLabel)
                if !promiseText.isEmpty {
                    clearFieldButton(label: "清除承诺内容", identifier: "localResultEditor.promise.clear") {
                        promiseText = ""
                    }
                }
            }
            sectionHint(category)
        }
        .localResultEditorCardChrome()
    }

    private func sectionHeader(_ category: LocalResultCategory) -> some View {
        Text(category.editorValueTitle)
            .font(.headline)
            .foregroundStyle(.secondary)
    }

    private func sectionHint(_ category: LocalResultCategory) -> some View {
        Text(category.editorHint)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func clearFieldButton(label: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            errorMessage = nil
        } label: {
            Image(systemName: "xmark.circle.fill")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(label)
    }

    private func collapsedToggle(_ category: LocalResultCategory, isOn: Binding<Bool>) -> some View {
        Toggle(category.displayTitle, isOn: isOn)
            .font(.headline)
            .localResultEditorCardChrome()
            .accessibilityIdentifier("localResultEditor.include.\(category.rawValue)")
    }

    private func submit() {
        errorMessage = nil
        let submission: LocalResultEditorSubmission
        switch mode {
        case .add:
            var drafts: [LocalResultDraft] = []
            if includeExpense {
                let category = LocalResultCategory.expenseCandidate
                guard let cents = LocalResultKind.parseCNYToCents(expenseText) else {
                    errorMessage = category.editorValidationMessage
                    return
                }
                drafts.append(LocalResultDraft(kind: .expenseCandidate(amountCents: cents)))
            }
            if includeCoffee {
                drafts.append(LocalResultDraft(kind: .coffee(cups: coffeeCups)))
            }
            if includePromise {
                let category = LocalResultCategory.promise
                let trimmed = promiseText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    errorMessage = category.editorValidationMessage
                    return
                }
                drafts.append(LocalResultDraft(kind: .promise(text: trimmed)))
            }
            guard !drafts.isEmpty else {
                errorMessage = "请至少选择一项"
                return
            }
            submission = .add(drafts)
        case .edit, .editParseCandidate:
            guard let category = editingCategory else { return }
            switch category {
            case .expenseCandidate:
                guard let cents = LocalResultKind.parseCNYToCents(expenseText) else {
                    errorMessage = category.editorValidationMessage
                    return
                }
                submission = .edit(.expenseCandidate(amountCents: cents))
            case .coffee:
                submission = .edit(.coffee(cups: coffeeCups))
            case .promise:
                let trimmed = promiseText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    errorMessage = category.editorValidationMessage
                    return
                }
                submission = .edit(.promise(text: trimmed))
            }
        }
        if let message = onSubmit(submission) {
            errorMessage = message
        } else {
            dismiss()
        }
    }
}
