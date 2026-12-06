import AppKit
import Darwin

// A floating accessory receives tracking events while another app owns the keyboard.
// Opt this connection into background cursor updates when WindowServer supports it.
enum PointerFeedback {
    static func configureConnection() {
        typealias Connection = @convention(c) () -> UInt32
        typealias SetProperty = @convention(c) (UInt32, UInt32, CFString, CFTypeRef) -> Int32
        guard let framework = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
              let current = dlsym(framework, "CGSMainConnectionID"),
              let property = dlsym(framework, "CGSSetConnectionProperty") else { return }
        let id = unsafeBitCast(current, to: Connection.self)()
        _ = unsafeBitCast(property, to: SetProperty.self)(id, id, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
        dlclose(framework)
    }
}
