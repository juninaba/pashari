import KeyboardShortcuts
import SwiftUI

/// Dressed like Settings: the header with the app's icon, and one step at a
/// time on a paper card on the dotted desk.
struct FirstLaunchGuideView: View {
    private static let width: CGFloat = 460
    /// Enough for every step, so that the window keeps its size. Only a
    /// list of conflicting shortcuts makes it grow.
    private static let cardHeight: CGFloat = 300

    let model: FirstLaunchGuideModel
    let conflicts: ShortcutConflicts
    let askForPermission: () -> Void
    let reopenPashari: () -> Void
    let goOn: () -> Void
    let takeScreenshot: () -> Void
    let onResize: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var isTitleFocused: Bool
    @State private var areaShortcut = KeyboardShortcuts.Name.captureArea.shortcut

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            card
                .padding(20)
                .background(SettingsDesk())
        }
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in onResize() }
        .onReceive(NotificationCenter.default.publisher(for: ShortcutConflicts.shortcutDidChange)) { _ in
            areaShortcut = KeyboardShortcuts.Name.captureArea.shortcut
        }
        // VoiceOver starts each step at its title.
        .onChange(of: model.step) { isTitleFocused = true }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 36, height: 36)
                .accessibilityHidden(true)
            Text("Welcome to Pashari")
                .font(.system(size: 15, weight: .semibold))
            Spacer(minLength: 0)
            StepDots(step: model.step)
        }
        .padding(.horizontal, 20)
        .frame(height: EditorToolbarView.height)
        .background(Color(nsColor: EditorStyle.header))
    }

    private var card: some View {
        ZStack {
            switch model.step {
            case .permission: permission.transition(.opacity)
            case .shortcuts: shortcuts.transition(.opacity)
            case .capture: capture.transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.step)
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: Self.cardHeight)
        .background(SettingsCard())
        // The paper is light in Dark Mode too.
        .environment(\.colorScheme, .light)
    }

    private var permission: some View {
        step("Allow screen recording") {
            Text(
                model.hasAskedForPermission
                    ? "Turn on Pashari in System Settings. If macOS reopens Pashari, you’ll continue from here."
                    : "macOS asks you to allow this before Pashari can take screenshots. They stay on this Mac."
            )
        } picture: {
            VStack(spacing: 12) {
                PermissionPicture()
                if model.hasAskedForPermission {
                    Button("Already on? Reopen Pashari", action: reopenPashari)
                        .buttonStyle(.link)
                        .font(.system(size: 12))
                }
            }
        } buttons: {
            Spacer()
            Button("Later", action: goOn)
                .buttonStyle(PillButtonStyle(isProminent: false))
                .keyboardShortcut(.cancelAction)
            Button(model.hasAskedForPermission ? "Open System Settings" : "Allow…", action: askForPermission)
                .buttonStyle(PillButtonStyle(isProminent: true))
                .keyboardShortcut(.defaultAction)
        }
    }

    private var shortcuts: some View {
        step("Capture from any app") {
            Text("You can change these keys here, or later in Settings.")
        } picture: {
            VStack(alignment: .leading, spacing: 0) {
                ShortcutRow(title: "Capture Area", name: .captureArea, conflicts: conflicts)
                Divider()
                ShortcutRow(title: "Capture Window", name: .captureWindow, conflicts: conflicts)
                Divider()
                ShortcutRow(title: "Capture Fullscreen", name: .captureFullscreen, conflicts: conflicts)
                ShortcutConflictHelp(
                    conflicts: conflicts, names: [.captureArea, .captureWindow, .captureFullscreen]
                )
            }
            .labeledContentStyle(SettingsRowStyle())
        } buttons: {
            Spacer()
            Button("Continue", action: goOn)
                .buttonStyle(PillButtonStyle(isProminent: true))
                .keyboardShortcut(.defaultAction)
        }
    }

    private var capture: some View {
        step("Take your first screenshot") {
            // The keys do not help when macOS may take them first.
            if let areaShortcut, !conflicts.names.contains(.captureArea) {
                Text("Press \(areaShortcut.description) and drag over part of the screen. The picture lands in the bottom-left corner.")
            } else {
                Text("Click the button and drag over part of the screen. The picture lands in the bottom-left corner.")
            }
        } picture: {
            VStack(spacing: 12) {
                CapturePicture()
                Text("Everything else is under \(Image(systemName: "camera.viewfinder")) in the menu bar. If you can’t see it, open Pashari again after this guide for Settings.")
                    .font(.system(size: 11))
                    .foregroundStyle(.black.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } buttons: {
            Spacer()
            Button("Later", action: goOn)
                .buttonStyle(PillButtonStyle(isProminent: false))
                .keyboardShortcut(.cancelAction)
            Button("Take a Screenshot", action: takeScreenshot)
                .buttonStyle(PillButtonStyle(isProminent: true))
                .keyboardShortcut(.defaultAction)
        }
    }

    private func step(
        _ title: LocalizedStringKey,
        @ViewBuilder text: () -> some View,
        @ViewBuilder picture: () -> some View,
        @ViewBuilder buttons: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 17, weight: .bold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($isTitleFocused)
                .padding(.bottom, 6)
            text()
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 14)
            picture()
            Spacer(minLength: 14)
            HStack(spacing: 8) {
                buttons()
            }
        }
    }
}

/// Which of the three steps this is.
private struct StepDots: View {
    let step: FirstLaunchStep

    var body: some View {
        let steps = FirstLaunchStep.allCases
        HStack(spacing: 6) {
            ForEach(steps, id: \.self) { other in
                Circle()
                    .fill(other == step ? AnyShapeStyle(EditorStyle.accent) : AnyShapeStyle(.primary.opacity(0.2)))
                    .frame(width: 7, height: 7)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \((steps.firstIndex(of: step) ?? 0) + 1) of \(steps.count)")
    }
}

/// The line to look for in System Settings, turned on.
private struct PermissionPicture: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 30, height: 30)
            Text(verbatim: "Pashari")
                .font(.system(size: 13))
            Spacer()
            Capsule()
                .fill(EditorStyle.accent)
                .frame(width: 38, height: 22)
                .overlay(alignment: .trailing) {
                    Circle().fill(.white).padding(2)
                }
        }
        .padding(.horizontal, 14)
        .frame(width: 280, height: 54)
        .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.black.opacity(0.1), lineWidth: 0.5)
        )
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }
}

/// A screen with an area being selected, and a print in its corner.
private struct CapturePicture: View {
    private static let ink = Color(nsColor: ThumbnailStyle.Colors.light.ink)

    var body: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(Self.ink.opacity(0.16))
            .overlay(alignment: .topTrailing) {
                Rectangle()
                    .fill(.white.opacity(0.75))
                    .overlay(Rectangle().strokeBorder(Self.ink, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Self.ink)
                            .offset(x: 7, y: 7)
                    }
                    .frame(width: 86, height: 46)
                    .padding(.top, 14)
                    .padding(.trailing, 26)
            }
            .overlay(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Self.ink.opacity(0.35))
                    .padding(3)
                    .padding(.bottom, 4)
                    .background(Color(cgColor: ThumbnailStyle.paper), in: RoundedRectangle(cornerRadius: 3))
                    .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    .frame(width: 38, height: 30)
                    .rotationEffect(.degrees(-4))
                    .padding(9)
            }
            .frame(width: 210, height: 92)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
    }
}
