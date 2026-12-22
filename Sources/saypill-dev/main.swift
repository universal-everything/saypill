import AppKit
import SayPillKit

// saypill-dev clips <folder> <model id>  |  saypill-dev render <folder>
let args = CommandLine.arguments
guard args.count >= 3 else { print("usage: saypill-dev clips <folder> <model> | render <folder>"); exit(2) }
let folder = URL(fileURLWithPath: args[2])
if args[1] == "render" {
    NSApplication.shared.setActivationPolicy(.prohibited)
    try DevTools.render(to: folder)
} else if args[1] == "screenshots" {
    NSApplication.shared.setActivationPolicy(.prohibited)
    try Screenshots.make(in: folder, icon: URL(fileURLWithPath: "Icon.icns"))
} else if args[1] == "waveforms" {
    try DevTools.waveforms(folder)
} else if args[1] == "layout" {
    try await DevTools.layout(folder)
} else if args[1] == "type" {  // type <log file> <seconds,seconds> <text>: goes to whatever has the cursor. An empty text only tests the connection.
    try await DevTools.type(args.count > 4 ? args[4] : "", times: args[3].split(separator: ",").compactMap { Double($0) }, log: folder)
} else if args[1] == "long" {
    try await DevTools.long(folder, model: args.count > 3 ? args[3] : "nano")
} else if args[1] == "words" {
    try await DevTools.words(folder, list: URL(fileURLWithPath: args[3]), model: args.count > 4 ? args[4] : "nano")
} else if args[1] == "numbers" {
    try await DevTools.numbers(folder, model: args.count > 3 ? args[3] : "nano")
} else if args[1] == "stop-allow" {
    await DevTools.stopAndAllow()
} else if args[1] == "clipboard" {
    try await DevTools.clipboard()
} else {
    try await DevTools.clips(folder, model: args.count > 3 ? args[3] : "nano")
}
