@main
enum PrecisionStartupChecks {
    static func main() {
        var startup = PrecisionStartupPolicy()
        precondition(!startup.shouldAttempt(ready: false))
        precondition(startup.shouldAttempt(ready: true))
        precondition(!startup.shouldAttempt(ready: true))
        startup.resetAttempt()
        precondition(startup.shouldAttempt(ready: true))
        startup.disable()
        startup.resetAttempt()
        precondition(!startup.shouldAttempt(ready: true))
        startup.enable()
        precondition(startup.shouldAttempt(ready: true))
        print("PASS: default-on PTP, permission gating, one attempt per connection and reactivation after reconnect or wake")
    }
}
