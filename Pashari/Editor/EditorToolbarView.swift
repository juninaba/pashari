import SwiftUI

struct EditorToolbarView: View {
    static let height: CGFloat = 50

    @Bindable var model: EditorModel
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onRemoveBackground: () -> Void
    let onKeepSubjects: () -> Void
    let onFindSameText: () -> Void
    let onPin: () -> Void
    let onCopy: () -> Void
    let onSave: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if let review = model.redactionReview {
                reviewControls(review)
            } else if let review = model.subjectReview {
                subjectControls(review)
            } else {
                editingControls
            }
        }
        .padding(.horizontal, 12)
        .frame(height: Self.height)
        .disabled(model.isBusy)
    }

    @ViewBuilder
    private var editingControls: some View {
        ForEach(EditorTool.Group.allCases) { toolGroup in
            group {
                ForEach(toolGroup.tools) { tool in
                    toolButton(tool)
                }
                if toolGroup == .adjust {
                    removeBackgroundButton
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(toolGroup.label)
        }
        if model.pendingCrop != nil {
            Button(String(localized: "Cancel")) { model.pendingCrop = nil }
                .buttonStyle(PillButtonStyle(isProminent: false))
            Button(String(localized: "Crop"), action: model.applyPendingCrop)
                .buttonStyle(PillButtonStyle(isProminent: true))
        } else if model.tool == .redact || model.redactionSource != nil {
            Button(String(localized: "Find Same Text"), action: onFindSameText)
                .buttonStyle(PillButtonStyle(isProminent: false))
                .disabled(model.redactionSource == nil)
                .help(String(localized: "Draw or select a black box to find the same text elsewhere"))
        } else if model.tool == .eyedropper {
            group {
                EyedropperControls(eyedropper: model.eyedropper)
            }
        } else {
            group {
                ForEach(AnnotationColor.allCases) { color in
                    colorButton(color)
                }
                Divider().frame(height: 18).padding(.horizontal, 4)
                ForEach(StrokeSize.allCases) { size in
                    sizeButton(size)
                }
            }
            .disabled(!model.canEditStyle)
            .opacity(model.canEditStyle ? 1 : 0.35)
        }

        Spacer(minLength: 12)

        group {
            iconButton("arrow.uturn.backward", label: String(localized: "Undo"), action: onUndo)
                .disabled(!model.canUndo)
            iconButton("arrow.uturn.forward", label: String(localized: "Redo"), action: onRedo)
                .disabled(!model.canRedo)
        }
        iconButton("pin", label: String(localized: "Pin to Screen"), action: onPin)
        Button(String(localized: "Copy"), action: onCopy)
            .buttonStyle(PillButtonStyle(isProminent: false))
            .fixedSize()
        Button(String(localized: "Save"), action: onSave)
            .buttonStyle(PillButtonStyle(isProminent: true))
            .fixedSize()
    }

    @ViewBuilder
    private var removeBackgroundButton: some View {
        if model.isRemovingBackground {
            ProgressView()
                .controlSize(.small)
                .frame(width: 30, height: 30)
                .accessibilityLabel(String(localized: "Removing Background…"))
        } else {
            iconButton("wand.and.stars", label: String(localized: "Remove Background"), action: onRemoveBackground)
                .disabled(model.screenshot.isCutout)
        }
    }

    @ViewBuilder
    private func reviewControls(_ review: RedactionReview) -> some View {
        if let message = review.message {
            reviewTitle(review, detail: message)
            Spacer()
            Button(String(localized: "Done"), action: model.cancelSmartRedaction)
                .buttonStyle(PillButtonStyle(isProminent: false))
                .fixedSize()
        } else {
            if review.boxes.isEmpty {
                reviewTitle(review, detail: String(localized: "Finding matches on this Mac…"))
                ProgressView().controlSize(.small)
                Spacer()
            } else {
                reviewTitle(review, detail: String(localized: "Click to toggle matches. Check for missed text."))
                stepper(
                    review, previous: String(localized: "Previous Match"), next: String(localized: "Next Match")
                ) { model.redactionReview?.advance(by: $0) }
                    .fixedSize()
                Spacer()
                toggleAllButton(review) { model.redactionReview?.toggleAll() }
                    .fixedSize()
            }
            Button(String(localized: "Cancel"), action: model.cancelSmartRedaction)
                .buttonStyle(PillButtonStyle(isProminent: false))
                .fixedSize()
            if !review.boxes.isEmpty {
                Button(String(localized: "Redact (\(review.selected.count))"), action: model.applySmartRedaction)
                    .buttonStyle(PillButtonStyle(isProminent: true))
                    .fixedSize()
                    .disabled(review.selected.isEmpty)
            }
        }
    }

    private func reviewTitle(_ review: RedactionReview, detail: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.headline)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(review.title)
                    .font(.headline)
                    // Keeps both the start of the text and the count.
                    .truncationMode(.middle)
                    .help(review.title)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
        }
        .layoutPriority(1)
    }

    @ViewBuilder
    private func subjectControls(_ review: SubjectReview) -> some View {
        Label(String(localized: "Remove Background"), systemImage: "wand.and.stars")
            .font(.headline)
        stepper(
            review, previous: String(localized: "Previous Subject"), next: String(localized: "Next Subject")
        ) { model.subjectReview?.advance(by: $0) }
        Text(String(localized: "Click a subject to keep or remove it."))
            .foregroundStyle(.secondary)
        Spacer()
        toggleAllButton(review) { model.subjectReview?.toggleAll() }
        Button(String(localized: "Cancel")) { model.subjectReview = nil }
            .buttonStyle(PillButtonStyle(isProminent: false))
        Button(String(localized: "Keep (\(review.selected.count))"), action: onKeepSubjects)
            .buttonStyle(PillButtonStyle(isProminent: true))
            .disabled(review.selected.isEmpty)
    }

    private func stepper(
        _ review: some CandidateReview, previous: String, next: String, advance: @escaping (Int) -> Void
    ) -> some View {
        group {
            iconButton("chevron.left", label: previous) { advance(-1) }
            Text(verbatim: "\(review.current + 1) / \(review.count)")
                .monospacedDigit()
                .accessibilityAddTraits(review.selected.contains(review.current) ? .isSelected : [])
            iconButton("chevron.right", label: next) { advance(1) }
        }
    }

    private func toggleAllButton(_ review: some CandidateReview, action: @escaping () -> Void) -> some View {
        Button(
            review.selected.count == review.count ? String(localized: "Deselect All") : String(localized: "Select All"),
            action: action
        )
        .buttonStyle(.link)
        .padding(.horizontal, 8)
    }

    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 2) {
            content()
        }
        .padding(3)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
    }

    private func toolButton(_ tool: EditorTool) -> some View {
        iconButton(tool.symbolName, label: tool.label, help: tool.help, isSelected: model.tool == tool) {
            model.tool = tool
        }
    }

    private func colorButton(_ color: AnnotationColor) -> some View {
        let isSelected = model.displayedColor == color
        return Button {
            model.chooseColor(color)
        } label: {
            Circle()
                .fill(Color(cgColor: color.cgColor))
                .overlay(Circle().strokeBorder(.primary.opacity(0.2), lineWidth: 1))
                .frame(width: 16, height: 16)
                .padding(3)
                .overlay(Circle().strokeBorder(Color.primary.opacity(isSelected ? 0.85 : 0), lineWidth: 2))
                .frame(width: 28, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(color.label)
        .accessibilityLabel(color.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func sizeButton(_ size: StrokeSize) -> some View {
        let isSelected = model.displayedSize == size
        return Button {
            model.chooseSize(size)
        } label: {
            Circle()
                .fill(.primary)
                .frame(width: size.lineWidth + 3, height: size.lineWidth + 3)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.primary.opacity(isSelected ? 0.14 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(size.label)
        .accessibilityLabel(size.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func iconButton(
        _ symbolName: String,
        label: String,
        help: String? = nil,
        isSelected: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbolName)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .frame(width: 30, height: 30)
                .background(Circle().fill(isSelected ? EditorStyle.accent : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(ToolButtonStyle())
        .help(help ?? label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct ToolButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ToolButtonBody(configuration: configuration)
    }
}

private struct ToolButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .background(Circle().fill(Color.primary.opacity(isHovered && isEnabled ? 0.08 : 0)))
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.35)
            .onHover { isHovered = $0 }
    }
}

struct PillButtonStyle: ButtonStyle {
    let isProminent: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(isProminent ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 16)
            .frame(height: 30)
            .background(
                Capsule().fill(isProminent ? AnyShapeStyle(EditorStyle.accent) : AnyShapeStyle(Color.primary.opacity(0.08)))
            )
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
    }
}

extension AnnotationColor {
    var label: String {
        switch self {
        case .red: String(localized: "Red")
        case .orange: String(localized: "Orange")
        case .yellow: String(localized: "Yellow")
        case .green: String(localized: "Green")
        case .blue: String(localized: "Blue")
        case .black: String(localized: "Black")
        case .white: String(localized: "White")
        }
    }
}

extension StrokeSize {
    var label: String {
        switch self {
        case .small: String(localized: "Small")
        case .medium: String(localized: "Medium")
        case .large: String(localized: "Large")
        }
    }
}
