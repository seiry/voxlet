import AppKit

@main
enum VoxletMain {
    static func main() {
        Prefs.registerDefaults()
        let arguments = CommandLine.arguments
        if arguments.contains("--selftest") {
            exit(SelfTest.run(arguments: arguments))
        }
        if arguments.contains("--meeting-selftest") {
            exit(MeetingSelfTest.run(arguments: arguments))
        }
        if arguments.contains("--tap-selftest") {
            exit(TapSelfTest.run(arguments: arguments))
        }
        if arguments.contains("--hotkey-selftest") {
            exit(HotkeySelfTest.run(arguments: arguments))
        }
        if arguments.contains("--paste-selftest") {
            exit(PasteSelfTest.run(arguments: arguments))
        }
        if arguments.contains("--window-selftest") {
            exit(WindowSelfTest.run(arguments: arguments))
        }
        if arguments.contains("--render-previews") {
            exit(PreviewRenderer.run(arguments: arguments))
        }
        guard SingleInstance.acquire(arguments: arguments) else {
            SingleInstance.requestSettings()
            return
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
