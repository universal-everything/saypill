import AppKit

/// Quits SayPill and opens it again as soon as it is gone.
@MainActor func startAgain() {
    let helper = Process()
    helper.executableURL = URL(fileURLWithPath: "/bin/sh")
    helper.arguments = startAgainArguments(process: getpid(), app: Bundle.main.bundleURL)
    guard (try? helper.run()) != nil else { return }
    NSApp.terminate(nil)
}
/// Gives up after 10 seconds, so that nothing opens much later.
func startAgainArguments(process: pid_t, app: URL) -> [String] {
    ["-c", "for i in $(/usr/bin/seq 100); do /bin/kill -0 \"$1\" 2>/dev/null || exec /usr/bin/open \"$2\"; /bin/sleep 0.1; done", "sh", String(process), app.path]
}
