import Foundation

enum AppRelaunch {
    static func schedule(application: URL, afterExit pid: Int32) throws {
        let relay = Process()
        relay.executableURL = URL(fileURLWithPath: "/bin/sh")
        relay.arguments = [
            "-c",
            """
            remaining=80
            while kill -0 "$1" 2>/dev/null; do
                if [ "$remaining" -eq 0 ]; then exit 1; fi
                remaining=$((remaining - 1))
                /bin/sleep 0.1
            done
            exec /usr/bin/open "$2"
            """,
            "smartype-relaunch", String(pid), application.path
        ]
        try relay.run()
    }
}
