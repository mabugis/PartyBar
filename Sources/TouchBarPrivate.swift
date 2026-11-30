import AppKit
import Darwin

/// Runtime bridge to the private Touch Bar API (DFRFoundation plus private NSTouchBar
/// class methods), the same calls MTMR and Pock use.
///
/// Everything is looked up at runtime, so if a future macOS drops a symbol the app keeps
/// running and simply reports the feature as unavailable instead of crashing at launch.
@MainActor
enum TouchBarPrivate {
    private typealias SetPresenceFn = @convention(c) (NSString, ObjCBool) -> Void
    private typealias SetBoolFn = @convention(c) (ObjCBool) -> Void
    private typealias GetMainFn = @convention(c) () -> OpaquePointer?
    private typealias GetSizeFn = @convention(c) (OpaquePointer?) -> CGSize
    private typealias ItemFn = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
    private typealias BarFn = @convention(c) (AnyClass, Selector, NSTouchBar) -> Void
    private typealias PresentFn = @convention(c) (AnyClass, Selector, NSTouchBar, NSString) -> Void
    private typealias PresentPlacementFn = @convention(c) (AnyClass, Selector, NSTouchBar, Int64, NSString) -> Void

    private static let dfr = dlopen(
        "/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let dfr, let sym = dlsym(dfr, name) else { return nil }
        return unsafeBitCast(sym, to: type)
    }

    private static func classMethod<T>(_ cls: AnyClass, _ names: [String], as type: T.Type) -> (T, Selector)? {
        _ = dfr  // make sure DFRFoundation (and any categories it adds) is loaded first
        for name in names {
            let sel = NSSelectorFromString(name)
            if let method = class_getClassMethod(cls, sel) {
                return (unsafeBitCast(method_getImplementation(method), to: type), sel)
            }
        }
        return nil
    }

    private static let setPresenceFn = symbol("DFRElementSetControlStripPresenceForIdentifier", as: SetPresenceFn.self)
    private static let setCloseBoxFn = symbol("DFRSystemModalShowsCloseBoxWhenFrontMost", as: SetBoolFn.self)
    private static let getMainFn = symbol("DFRTouchBarGetMain", as: GetMainFn.self)
    private static let getSizeFn = symbol("DFRTouchBarGetScreenSize", as: GetSizeFn.self)

    private static let addTray = classMethod(NSTouchBarItem.self, ["addSystemTrayItem:"], as: ItemFn.self)
    private static let removeTray = classMethod(NSTouchBarItem.self, ["removeSystemTrayItem:"], as: ItemFn.self)
    private static let presentWithPlacement = classMethod(NSTouchBar.self, [
        "presentSystemModalTouchBar:placement:systemTrayItemIdentifier:",
        "presentSystemModalFunctionBar:placement:systemTrayItemIdentifier:",
    ], as: PresentPlacementFn.self)
    private static let presentPlain = classMethod(NSTouchBar.self, [
        "presentSystemModalTouchBar:systemTrayItemIdentifier:",
        "presentSystemModalFunctionBar:systemTrayItemIdentifier:",
    ], as: PresentFn.self)
    private static let minimizeFn = classMethod(NSTouchBar.self, [
        "minimizeSystemModalTouchBar:", "minimizeSystemModalFunctionBar:",
    ], as: BarFn.self)
    private static let dismissFn = classMethod(NSTouchBar.self, [
        "dismissSystemModalTouchBar:", "dismissSystemModalFunctionBar:",
    ], as: BarFn.self)

    /// True when every call the app needs was found on this macOS.
    static var isAvailable: Bool { missingPieces.isEmpty }

    /// Names of required pieces that could not be found (for diagnostics).
    static var missingPieces: [String] {
        var missing: [String] = []
        if dfr == nil { missing.append("DFRFoundation.framework") }
        if setPresenceFn == nil { missing.append("DFRElementSetControlStripPresenceForIdentifier") }
        if addTray == nil { missing.append("+[NSTouchBarItem addSystemTrayItem:]") }
        if presentWithPlacement == nil && presentPlain == nil { missing.append("+[NSTouchBar presentSystemModalTouchBar:…]") }
        if minimizeFn == nil && dismissFn == nil { missing.append("+[NSTouchBar minimizeSystemModalTouchBar:]") }
        return missing
    }

    static func setControlStripPresence(_ id: NSTouchBarItem.Identifier, _ visible: Bool) {
        setPresenceFn?(id.rawValue as NSString, ObjCBool(visible))
    }

    static func showCloseBoxWhenFrontmost(_ show: Bool) {
        setCloseBoxFn?(ObjCBool(show))
    }

    static func addSystemTrayItem(_ item: NSTouchBarItem) {
        if case let (fn, sel)? = addTray { fn(NSTouchBarItem.self, sel, item) }
    }

    static func removeSystemTrayItem(_ item: NSTouchBarItem) {
        if case let (fn, sel)? = removeTray { fn(NSTouchBarItem.self, sel, item) }
    }

    /// Shows `bar` over the whole Touch Bar. Placement 1 also hides the Control Strip.
    static func present(_ bar: NSTouchBar, placement: Int64, tray id: NSTouchBarItem.Identifier) {
        if case let (fn, sel)? = presentWithPlacement {
            fn(NSTouchBar.self, sel, bar, placement, id.rawValue as NSString)
        } else if case let (fn, sel)? = presentPlain {
            fn(NSTouchBar.self, sel, bar, id.rawValue as NSString)
        }
    }

    /// Hides a bar shown with `present`, bringing the normal Touch Bar back.
    static func minimize(_ bar: NSTouchBar) {
        if case let (fn, sel)? = minimizeFn {
            fn(NSTouchBar.self, sel, bar)
        } else if case let (fn, sel)? = dismissFn {
            fn(NSTouchBar.self, sel, bar)
        }
    }

    static func dismiss(_ bar: NSTouchBar) {
        if case let (fn, sel)? = dismissFn { fn(NSTouchBar.self, sel, bar) }
    }

    private typealias StatusFn = @convention(c) () -> Int
    private static let getStatusFn = symbol("DFRGetStatus", as: StatusFn.self)

    /// Whether the Touch Bar has turned itself off (idle). `DFRGetStatus()` is 1 while lit and
    /// has bit 0x4 set once it's off. Nil if this macOS doesn't provide it.
    static var isTouchBarOff: Bool? {
        getStatusFn.map { $0() & 0x4 != 0 }
    }

    /// Size of the physical Touch Bar, if the system reports it.
    static var screenSize: CGSize? {
        guard let getMainFn, let getSizeFn, let main = getMainFn() else { return nil }
        let size = getSizeFn(main)
        return size.width > 0 ? size : nil
    }
}
