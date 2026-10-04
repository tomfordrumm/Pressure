import AppKit

final class FixtureDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    func applicationDidFinishLaunching(_ notification: Notification) {
        window = NSWindow(contentRect:NSRect(x:200,y:240,width:500,height:240),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
        window.title = "Pressure Action Fixture"
        let editor = NSTextView(frame:window.contentView!.bounds)
        editor.autoresizingMask = [.width,.height]
        editor.string = "Disposable test document. No user files are opened.\nEdit this text to exercise cancellation of quitting."
        window.contentView?.addSubview(editor)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        if CommandLine.arguments.contains("--busy") {
            DispatchQueue.global(qos:.utility).async {
                let until = ProcessInfo.processInfo.systemUptime + 120
                var value = 0.123
                while ProcessInfo.processInfo.systemUptime < until { value = sin(value + 0.123) }
                print(value)
            }
        }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard CommandLine.arguments.contains("--document") else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Save changes to the test document?"
        alert.informativeText = "This is a disposable Pressure fixture. Cancel keeps the application open."
        alert.addButton(withTitle:"Cancel")
        alert.addButton(withTitle:"Discard and Quit")
        if CommandLine.arguments.contains("--auto-cancel") {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.5) { NSApp.abortModal() }
        }
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
}
let delegate = FixtureDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
