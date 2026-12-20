import DeckLink
import Dispatch
import Foundation

// The Linux helper: runs headless, from a terminal or as a systemd user service.
let helper = Helper()
helper.start()
logLine("WoW Bars Helper: waiting for the Stream Deck plugin on 127.0.0.1:\(DeckMessage.defaultPort)")

// Stop cleanly on Ctrl-C and on `systemctl --user stop`, so the plugin sees the connection close.
let signals = [SIGINT, SIGTERM].map { number in
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler {
        helper.stop()
        exit(0)
    }
    source.resume()
    return source
}

dispatchMain()
