import Foundation
import ObjectiveC
import UIKit

/// Small Objective-C runtime helpers.  LCDock is an external dylib and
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

    /// Call a zero-argument instance method returning an object.
    static func object(_ obj: AnyObject, _ name: String) -> AnyObject? {
        let sel = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(type(of: obj), sel) else { return nil }
        typealias IMP = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
        let imp = unsafeBitCast(method_getImplementation(method), to: IMP.self)
        return imp(obj, sel)?.takeUnretainedValue()
    }

    /// Call a one-object-argument instance method returning an object.
    static func object(_ obj: AnyObject, _ name: String, with arg: AnyObject?) -> AnyObject? {
        let sel = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(type(of: obj), sel) else { return nil }
        typealias IMP = @convention(c) (AnyObject, Selector, AnyObject?) -> Unmanaged<AnyObject>?
        let imp = unsafeBitCast(method_getImplementation(method), to: IMP.self)
        return imp(obj, sel, arg)?.takeUnretainedValue()
    }

    static func bool(_ obj: NSObject, _ key: String, default fallback: Bool = false) -> Bool {
        (obj.value(forKey: key) as? Bool) ?? fallback
    }

    static func string(_ obj: NSObject, _ key: String) -> String? {
        obj.value(forKey: key) as? String
    }

    /// Attach `hookSelector` (implemented on `hookClass`) to `target`,
    /// then exchange it with `originalSelector`.  After this returns,
    /// `hookSelector` holds the original implementation — the same
    /// convention used throughout the reference plugin.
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

extension NSObject {
    /// KVC value as a trimmed string, tolerating NSString bridging.
    func lcdockString(_ key: String) -> String? {
        value(forKey: key) as? String
    }
}
