import Cocoa
import Darwin

let lockFile = "/tmp/com.merryhong.screentranslator.lock"
let lockFD = open(lockFile, O_CREAT | O_RDWR, 0o600)
if lockFD >= 0 && flock(lockFD, LOCK_EX | LOCK_NB) != 0 {
    // 已经有一个实例在运行，直接退出
    exit(0)
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.delegate = delegate
    application.setActivationPolicy(.accessory)
    application.run()
}
