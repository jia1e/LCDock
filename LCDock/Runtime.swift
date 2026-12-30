import Foundation
import ObjectiveC
import UIKit

/// Small Objective-C runtime helpers.  LCDock is an external framework and
/// intentionally does not link against the LiveContainer Swift module:
/// every host symbol is discovered at runtime so a mismatch disables the
/// affected feature instead of crashing the host.
enum Runtime {
    static func classNamed(_ names: [String]) -> AnyClass? {
        for name in names {
            if let cls = NSClassFromString(name) { return cls }
        }
        return nil
    }

    /// Call a zero-argument class method returning an object.
    static func classObject(_ cls: AnyClass, _ name: String) -> AnyObject? {
        let sel = NSSelectorFromString(name)
        guard let method = class_getClassMethod(cls, sel) else { return nil }
        typealias IMP = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>?
        let imp = unsafeBitCast(method_getImplementation(method), to: IMP.self)
        return imp(cls, sel)?.takeUnretainedValue()
    }

    static func bool(_ obj: NSObject, _ key: String, default fallback: Bool = false) -> Bool {
        (obj.value(forKey: key) as? Bool) ?? fallback
    }

    /// Attach `hookSelector` (implemented on `hookClass`) to `target`,
    /// then exchange it with `originalSelector`.  After this returns,
    /// `hookSelector` holds the original implementation — the same
    /// convention used throughout LCDock.
    @discardableResult
    static func swizzle(_ target: AnyClass,
                        original originalName: String,
                        hook hookName: String,
                        from hookClass: AnyClass) -> Bool {
        let originalSelector = NSSelectorFromString(originalName)
        let hookSelector = NSSelectorFromString(hookName)
        guard let original = class_getInstanceMethod(target, originalSelector),
              let hook = class_getInstanceMethod(hookClass, hookSelector)
        else { return false }

        let types = method_getTypeEncoding(original)!
        class_addMethod(target, hookSelector, method_getImplementation(hook), types)
        guard let added = class_getInstanceMethod(target, hookSelector) else {
            return false
        }
        method_exchangeImplementations(original, added)
        return true
    }
}
