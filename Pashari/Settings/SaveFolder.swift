import AppKit

/// The folder saves go to. A chosen folder can go missing, for example with
/// the drive it is on. Pashari then asks for another one rather than save
/// somewhere the user did not choose, which could be synced to iCloud.
enum SaveFolder {
    static func isAvailable(_ folder: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }

    /// The folder in Settings, or the one the user picks when that is not
    /// available, which Settings then remembers. Returns nil when the user
    /// cancels: nothing may be written then.
    ///
    /// This can show a dialog, so call it straight from the user's action,
    /// before any work starts.
    static func resolve(
        in defaults: UserDefaults = .standard,
        askForAnother: @MainActor (URL) -> URL? = askForAnother(insteadOf:)
    ) -> URL? {
        let folder = Preferences.saveDirectory(in: defaults)
        if isAvailable(folder) { return folder }
        guard let chosen = askForAnother(folder) else { return nil }
        Preferences.setSaveDirectory(chosen, in: defaults)
        return chosen
    }

    /// Lets the user pick a folder. Returns nil when they cancel.
    static func choose(startingAt folder: URL) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = folder
        panel.prompt = String(localized: "Choose")
        panel.message = String(localized: "Choose the folder Pashari saves screenshots and recordings to.")

        return ModalPresentation.run { panel.runModal() } == .OK ? panel.url : nil
    }

    private static func askForAnother(insteadOf folder: URL) -> URL? {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "The save folder is not available")
        alert.informativeText = String(
            localized: "Pashari could not find the folder \(folder.path). Choose another folder, or cancel and try again once it is back. Unsaved captures are kept."
        )
        alert.addButton(withTitle: String(localized: "Choose Folder…"))
        alert.addButton(withTitle: String(localized: "Cancel"))

        guard ModalPresentation.run({ alert.runModal() }) == .alertFirstButtonReturn else { return nil }
        return choose(startingAt: folder)
    }
}
