import SwiftUI

/// What the player's toolbar shows. The window controller keeps it up to
/// date.
@Observable
final class RecordingPlayerModel {
    enum ExportKind {
        case trimming
        case convertingToGIF

        var label: String {
            switch self {
            case .trimming: String(localized: "Trimming…")
            case .convertingToGIF: String(localized: "Converting to GIF…")
            }
        }
    }

    var canTrim = false
    var canUndo = false
    var canRedo = false
    var format: RecordingFormat = .mp4
    /// While the trim handles are out, or the recording is being cut,
    /// copied or saved.
    var isBusy = false
    /// While the recording is being cut or converted to GIF, which can take a while.
    var isExporting = false
    var exportKind: ExportKind = .trimming
}

struct RecordingToolbarView: View {
    @Bindable var model: RecordingPlayerModel
    let onTrim: () -> Void
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onCopy: () -> Void
    let onSave: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            tray {
                iconButton("scissors", label: String(localized: "Trim"), action: onTrim)
                    .keyboardShortcut("t")
                    .disabled(!model.canTrim)
            }
            tray {
                iconButton("arrow.uturn.backward", label: String(localized: "Undo"), action: onUndo)
                    .disabled(!model.canUndo)
                iconButton("arrow.uturn.forward", label: String(localized: "Redo"), action: onRedo)
                    .disabled(!model.canRedo)
            }

            Spacer(minLength: 12)

            if model.isExporting {
                ProgressView()
                    .controlSize(.small)
                    .help(model.exportKind.label)
                    .accessibilityLabel(model.exportKind.label)
            }
            tray {
                ForEach(RecordingFormat.allCases) { format in
                    formatButton(format)
                }
            }
            Button(String(localized: "Copy"), action: onCopy)
                .buttonStyle(PillButtonStyle(isProminent: false))
                .fixedSize()
            Button(String(localized: "Save"), action: onSave)
                .buttonStyle(PillButtonStyle(isProminent: true))
                .fixedSize()
        }
        .padding(.horizontal, 12)
        .frame(height: EditorToolbarView.height)
        .disabled(model.isBusy)
    }

    private func tray<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 2) {
            content()
        }
        .padding(3)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
    }

    private func formatButton(_ format: RecordingFormat) -> some View {
        let isSelected = model.format == format
        return Button {
            model.format = format
        } label: {
            Text(format.label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(Capsule().fill(isSelected ? EditorStyle.accent : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(FormatSegmentButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func iconButton(_ symbolName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbolName)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 30, height: 30)
                .contentShape(Circle())
        }
        .buttonStyle(ToolButtonStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct FormatSegmentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        FormatSegmentButtonBody(configuration: configuration)
    }
}

private struct FormatSegmentButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .background(Capsule().fill(Color.primary.opacity(isHovered && isEnabled ? 0.08 : 0)))
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.35)
            .onHover { isHovered = $0 }
    }
}
