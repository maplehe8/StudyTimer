import AppKit
import Darwin

// Desktop Spaces slide as separate scenes. Keep the timer in one process-owned
// compositor space so the live panel can stay at its screen coordinates mid-swipe.
final class PanelOverlaySpace {
    private typealias Connection = @convention(c) () -> UInt32
    private typealias Create = @convention(c) (UInt32, Int32, UInt32) -> UInt64
    private typealias Destroy = @convention(c) (UInt32, UInt64) -> Void
    private typealias SetLevel = @convention(c) (UInt32, UInt64, Int32) -> Int32
    private typealias Show = @convention(c) (UInt32, CFArray) -> Void
    private typealias MoveWindow = @convention(c) (UInt32, UInt64, CFArray, UInt32) -> Void
    private typealias Membership = @convention(c) (UInt32, UInt32, CFArray) -> Unmanaged<CFArray>?

    private let library: UnsafeMutableRawPointer
    private let connection: UInt32
    private let space: UInt64
    private let destroy: Destroy

    @MainActor init?(for window: NSWindow) {
        guard window.windowNumber > 0,
              let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        else { return nil }
        guard let current = dlsym(handle, "SLSMainConnectionID"),
              let create = dlsym(handle, "SLSSpaceCreate"),
              let release = dlsym(handle, "SLSSpaceDestroy"),
              let setLevel = dlsym(handle, "SLSSpaceSetAbsoluteLevel"),
              let show = dlsym(handle, "SLSShowSpaces"),
              let move = dlsym(handle, "SLSSpaceAddWindowsAndRemoveFromSpaces"),
              let query = dlsym(handle, "SLSCopySpacesForWindows")
        else { dlclose(handle); return nil }

        let cid = unsafeBitCast(current, to: Connection.self)()
        // Type 1 is an application-owned space. Level zero keeps it in the
        // regular desktop session and respects the timer's existing window level.
        let sid = unsafeBitCast(create, to: Create.self)(cid, 1, 0)
        guard sid != 0 else { dlclose(handle); return nil }
        let destroy = unsafeBitCast(release, to: Destroy.self)
        guard unsafeBitCast(setLevel, to: SetLevel.self)(cid, sid, 0) == 0 else {
            destroy(cid, sid)
            dlclose(handle)
            return nil
        }

        let windows = [NSNumber(value: window.windowNumber)] as CFArray
        unsafeBitCast(show, to: Show.self)(cid, [NSNumber(value: sid)] as CFArray)
        // Remove only this window's managed-desktop memberships. The user's
        // desktop list and active Space are never selected or changed here.
        unsafeBitCast(move, to: MoveWindow.self)(cid, sid, windows, 7)
        let memberships = unsafeBitCast(query, to: Membership.self)(cid, 15, windows)?.takeRetainedValue()
        guard (memberships as? [UInt64])?.contains(sid) == true else {
            destroy(cid, sid)
            dlclose(handle)
            let fallback = window.collectionBehavior
            window.collectionBehavior = fallback.subtracting(.canJoinAllSpaces)
            window.collectionBehavior = fallback
            return nil
        }
        self.library = handle
        self.connection = cid
        self.space = sid
        self.destroy = destroy
    }

    deinit {
        destroy(connection, space)
        dlclose(library)
    }
}
