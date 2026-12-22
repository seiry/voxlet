import AppKit

/// One Voxlet at a time: two copies would both answer the dictation shortcut. `--allow-multiple` skips the check for
/// a debug build beside the installed app. The lock belongs to the process, so a crash releases it.
enum SingleInstance {
    static let overrideFlag = "--allow-multiple"

    private static var lock: Int32 = -1

    static func acquire(arguments: [String]) -> Bool {
        if arguments.contains(overrideFlag) { return true }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = support.appendingPathComponent("Voxlet")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        lock = open(folder.appendingPathComponent("instance.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else { return true }
        return flock(lock, LOCK_EX | LOCK_NB) == 0 || errno != EWOULDBLOCK
    }

    static func requestSettings() {
        DistributedNotificationCenter.default().postNotificationName(
            .voxletShowSettings, object: nil, userInfo: nil, deliverImmediately: true)
    }
}

extension Notification.Name {
    static let voxletShowSettings = Notification.Name("dev.seiry.voxlet.show-settings")
}
