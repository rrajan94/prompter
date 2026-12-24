import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let args = CommandLine.arguments
    if let i = args.firstIndex(of: "--self-test") { exit(SelfTest.run(args.dropFirst(i + 1).first)) }
    if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count { exit(SelfTest.snapshot(to: args[i + 1])) }
    let delegate = AppDelegate()
    app.delegate = delegate
    // `delegate` is a weak property, so keep the object alive while the app runs.
    withExtendedLifetime(delegate) { app.run() }
}
