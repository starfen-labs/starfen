import AppKit

// No field here takes a password that the system keeps. It would walk through every view to look for one, each time the keys move.
UserDefaults.standard.register(defaults: ["NSAutoFillHeuristicsEnabled": false])

if let unknown = Launch.current.unknown {
    FileHandle.standardError.write(Data("Starfen has no flag \(unknown). apps/mac/README.md lists those it has.\n".utf8))
    exit(64)
}
Marks.reached("the app's own code")
Recalled.begin()
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
