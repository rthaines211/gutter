import AppKit

// Claude starts `LCS --claude`: become the bundled helper before any window,
// supervisor or Flutter engine exists. Standard output belongs to the helper.
if CommandLine.arguments.contains("--claude") {
    // Alone only: `-readingServerURL x` would override the saved address and get the password.
    guard CommandLine.arguments.dropFirst() == ["--claude"] else {
        fputs("LCS: --claude takes no other arguments\n", stderr)
        exit(1)
    }
    // Nothing inherited may stand in for the app's own settings.
    let env = ProcessInfo.processInfo.environment
        .filter { !$0.key.hasPrefix("GUTTER_") && !$0.key.hasPrefix("LCS_") }
        .merging(ReadingServer.standard.environment()) { $1 }
    let argv: [UnsafeMutablePointer<CChar>?] = [strdup("gutter-server"), strdup("-mcp"), nil]
    let envp: [UnsafeMutablePointer<CChar>?] = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
    if let helper = Bundle.main.url(forAuxiliaryExecutable: "gutter-server") {
        execve(helper.path, argv, envp)
    } else {
        errno = ENOENT
    }
    fputs("LCS can't start its helper: \(String(cString: strerror(errno)))\n", stderr)
    exit(1)
}

// The app delegate comes from MainMenu.xib.
exit(NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv))
