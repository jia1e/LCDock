import Foundation

@_cdecl("LCDockStart")
public func LCDockStart() {
    // Add-on constructors run very early in the process.  Let the host
    // finish booting before touching its window manager.
    DispatchQueue.main.async {
        DockCoordinator.shared.start()
    }
}
