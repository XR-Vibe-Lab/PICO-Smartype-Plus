import Foundation

@main
enum AppRelaunchCheck {
    static func main() throws {
        let application = URL(fileURLWithPath: CommandLine.arguments[1])
        let marker = application.deletingLastPathComponent().appendingPathComponent("opened")
        let previous = Process()
        previous.executableURL = URL(fileURLWithPath: "/bin/sleep")
        previous.arguments = ["1.3"]
        try previous.run()
        try AppRelaunch.schedule(application: application, afterExit: previous.processIdentifier)
        Thread.sleep(forTimeInterval: 0.4)
        precondition(previous.isRunning && !FileManager.default.fileExists(atPath: marker.path))
        previous.waitUntilExit()
        for _ in 0..<40 where !FileManager.default.fileExists(atPath: marker.path) {
            Thread.sleep(forTimeInterval: 0.1)
        }
        precondition(FileManager.default.fileExists(atPath: marker.path))
        print("PASS: LaunchServices opened the signed fixture only after its predecessor exited")
    }
}
