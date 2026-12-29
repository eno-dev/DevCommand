import AppKit

/// Permission for commands launched by DevCommand. Agent setup has its own consent.
/// Never inherit a parent's trust across nested projects or worktrees.
struct ProjectTrust: Equatable {
    let path: String
    let identity: String
    private static let key = "trustedCommandFolders.v1"

    init?(_ path: String) {
        guard !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              StorageSafety.realDirectory(path),
              let info = try? FileManager.default.attributesOfItem(atPath: path),
              let device = info[.systemNumber] as? NSNumber,
              let inode = info[.systemFileNumber] as? NSNumber else { return nil }
        self.path = path
        self.identity = "\(device):\(inode)"
    }

    func isTrusted(in defaults: UserDefaults = .standard) -> Bool {
        defaults.dictionary(forKey: Self.key)?[path] as? String == identity && ProjectTrust(path) == self
    }

    func remember(in defaults: UserDefaults = .standard) {
        guard ProjectTrust(path) == self else { return }
        var entries = defaults.dictionary(forKey: Self.key) as? [String:String] ?? [:]
        entries[path] = identity
        defaults.set(entries, forKey: Self.key)
    }

    static func revoke(_ path: String, in defaults: UserDefaults = .standard) {
        var entries = defaults.dictionary(forKey: key) as? [String:String] ?? [:]
        entries.removeValue(forKey: path)
        defaults.set(entries, forKey: key)
    }

    @MainActor static func manage(_ path: String) {
        let trusted = ProjectTrust(path)?.isTrusted() == true
        let alert = NSAlert()
        alert.messageText = trusted ? "Trusted for project commands" : "Ask before running commands"
        alert.informativeText = path + "\n\n" + (trusted
            ? "Commands in this folder can run without prompting. Revoking access leaves running processes alone."
            : "DevCommand asks for permission when you run a project command. Approval is separate for each checkout.")
        alert.addButton(withTitle: "Done")
        if trusted { alert.addButton(withTitle: "Revoke Trust") }
        NSApp.activate()
        if alert.runModal() == .alertSecondButtonReturn { revoke(path) }
    }

    @MainActor static func authorize(_ path: String, command: String) -> ProjectTrust? {
        guard let folder = ProjectTrust(path) else {
            let alert = NSAlert()
            alert.messageText = "Couldn’t verify this project"
            alert.informativeText = "Choose an existing project folder without symbolic links or control characters."
            alert.runModal()
            return nil
        }
        if folder.isTrusted() { return folder }
        let alert = NSAlert()
        alert.messageText = "Allow this project to run code?"
        alert.informativeText = "\(path)\n\n\(command)\n\nProject scripts and dependencies run with your Mac account’s permissions. Trust only folders you control. You can revoke access in Projects."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Run Once")
        alert.addButton(withTitle: "Trust Folder and Run")
        NSApp.activate()
        let choice = alert.runModal()
        guard choice == .alertSecondButtonReturn || choice == .alertThirdButtonReturn,
              ProjectTrust(path) == folder else { return nil }
        if choice == .alertThirdButtonReturn { folder.remember() }
        return folder
    }
}
