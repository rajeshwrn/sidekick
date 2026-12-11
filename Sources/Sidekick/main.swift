import Foundation

// Entry point. `--selftest` runs headless diagnostics for every subsystem
// (calendars, notification capture, local model) and exits without the GUI.

if CommandLine.arguments.contains("--selftest") {
    await SelftestRunner.run()
    exit(0)
}

SidekickApp.main()