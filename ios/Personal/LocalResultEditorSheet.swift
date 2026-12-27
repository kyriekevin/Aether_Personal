import SwiftUI
import PersonalCore

enum LocalResultEditorMode: Equatable {
    case add
    case edit(LocalResult)
}

enum LocalResultEditorSubmission: Equatable {
    case add([LocalResultDraft])
    case edit(LocalResultKind)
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
        }
    }

    private var isAddMode: Bool {
        if case .add = mode { return true }
        return false
    }

    private var navigationTitleText: String {
        switch mode {
        case .add:
            return "手动添加本地结果"
        case .edit(let result):
            return "修改\(result.categoryText)"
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
                        if includeExpense { expenseSection } else { collapsedToggle("支出候选", isOn: $includeExpense, identifier: "localResultEditor.include.expense_candidate") }
                        if includeCoffee { coffeeSection(showToggle: true) } else { collapsedToggle("咖啡", isOn: $includeCoffee, identifier: "localResultEditor.include.coffee") }
                        if includePromise { promiseSection(showToggle: true) } else { collapsedToggle("承诺", isOn: $includePromise, identifier: "localResultEditor.include.promise") }
                    } else if case .edit(let result) = mode {
                        switch result.kind {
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
        VStack(alignment: .leading, spacing: 10) {
            if isAddMode {
                Toggle("支出候选", isOn: $includeExpense)
                    .font(.headline)
                    .accessibilityIdentifier("localResultEditor.include.expense_candidate")
            } else {
                Text("支出候选金额")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                TextField("金额（元）", text: $expenseText)
                    .font(.body.monospacedDigit())
                    .keyboardType(.decimalPad)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.tertiarySystemGroupedBackground))
                    )
                    .accessibilityIdentifier("localResultEditor.expense.amount")
                    .accessibilityLabel("支出候选金额（元）")
                if !expenseText.isEmpty {
                    Button {
                        expenseText = ""
                        errorMessage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("localResultEditor.expense.clear")
                    .accessibilityLabel("清除金额")
                }
            }
            Text("按人民币整数分保存，仅待核对，不计入正式账本。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func coffeeSection(showToggle: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if showToggle {
                Toggle("咖啡", isOn: $includeCoffee)
                    .font(.headline)
                    .accessibilityIdentifier("localResultEditor.include.coffee")
            } else {
                Text("咖啡杯数")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                Text("杯数")
                    .font(.body)
                Stepper("", value: $coffeeCups, in: 1...99)
                    .labelsHidden()
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("localResultEditor.coffee.cups")
                    .accessibilityLabel("咖啡杯数")
                Text("\(coffeeCups) 杯")
                    .font(.body.monospacedDigit())
                    .accessibilityIdentifier("localResultEditor.coffee.cupsValue")
                    .accessibilityLabel("\(coffeeCups) 杯")
            }
            Text("只记杯数，不推算毫克。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func promiseSection(showToggle: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if showToggle {
                Toggle("承诺", isOn: $includePromise)
                    .font(.headline)
                    .accessibilityIdentifier("localResultEditor.include.promise")
            } else {
                Text("承诺内容")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
            TextField("例如 今晚把照片发给朋友", text: $promiseText)
                .font(.body)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )
                .accessibilityIdentifier("localResultEditor.promise.text")
                .accessibilityLabel("承诺内容")
            Text("本地意图，不写入外部系统。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func collapsedToggle(_ title: String, isOn: Binding<Bool>, identifier: String) -> some View {
        Toggle(title, isOn: isOn)
            .font(.headline)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .accessibilityIdentifier(identifier)
    }

    private func submit() {
        errorMessage = nil
        let submission: LocalResultEditorSubmission
        switch mode {
        case .add:
            var drafts: [LocalResultDraft] = []
            if includeExpense {
                guard let cents = LocalResultKind.parseCNYToCents(expenseText) else {
                    errorMessage = "请输入大于 0 的人民币金额（最多两位小数）"
                    return
                }
                drafts.append(LocalResultDraft(kind: .expenseCandidate(amountCents: cents)))
            }
            if includeCoffee {
                drafts.append(LocalResultDraft(kind: .coffee(cups: coffeeCups)))
            }
            if includePromise {
                let trimmed = promiseText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    errorMessage = "请输入承诺内容"
                    return
                }
                drafts.append(LocalResultDraft(kind: .promise(text: trimmed)))
            }
            guard !drafts.isEmpty else {
                errorMessage = "请至少选择一项"
                return
            }
            submission = .add(drafts)
        case .edit(let result):
            switch result.kind {
            case .expenseCandidate:
                guard let cents = LocalResultKind.parseCNYToCents(expenseText) else {
                    errorMessage = "请输入大于 0 的人民币金额（最多两位小数）"
                    return
                }
                submission = .edit(.expenseCandidate(amountCents: cents))
            case .coffee:
                submission = .edit(.coffee(cups: coffeeCups))
            case .promise:
                let trimmed = promiseText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    errorMessage = "请输入承诺内容"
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
