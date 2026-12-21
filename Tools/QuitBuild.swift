import AppKit

let bundle = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath().path
let running = NSWorkspace.shared.runningApplications.filter {
    $0.bundleURL?.resolvingSymlinksInPath().path == bundle
}
for app in running where !app.isTerminated {
    if !app.terminate() && !app.isTerminated {
        fputs("Could not quit the local Usage Dashboard build.\n", stderr)
        exit(1)
    }
}

let deadline = Date().addingTimeInterval(10)
while running.contains(where: { !$0.isTerminated }) {
    guard Date() < deadline else {
        fputs("The local Usage Dashboard build did not quit.\n", stderr)
        exit(1)
    }
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
}
