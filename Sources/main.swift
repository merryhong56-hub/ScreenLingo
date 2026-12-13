import Cocoa
import Darwin

let lockFile = "/tmp/com.merryhong.screentranslator.lock"
let lockFD = open(lockFile, O_CREAT | O_RDWR, 0o600)
if lockFD >= 0 && flock(lockFD, LOCK_EX | LOCK_NB) != 0 {
    // 已有实例时不再静默退出：通知它把控制窗拉到前台，用户体验上等于“重新打开”。
    DistributedNotificationCenter.default().postNotificationName(
        Notification.Name("com.merryhong.screentranslator.activate"),
        object: nil, userInfo: nil, deliverImmediately: true)
    exit(0)
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.delegate = delegate
    // 使用普通应用策略，保证 Dock 图标存在；刘海屏挡住菜单栏图标时仍能点 Dock 回到控制窗。
    application.setActivationPolicy(.regular)
    application.run()
}
