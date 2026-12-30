import UIKit
import ObjectiveC

/// Private breadcrumb navigation, used only for a recent shield handoff.
@MainActor
final class PreviousAppReturn {
    private let action: NSObject
    private let destination: UInt
    private let capturedAt = Date()
    private init(action: NSObject, destination: UInt) {
        self.action = action; self.destination = destination
    }

    static func capture() -> PreviousAppReturn? {
        let app = UIApplication.shared
        let getter = NSSelectorFromString("_systemNavigationAction")
        let candidate: Any?
        if app.responds(to: getter) {
            candidate = app.perform(getter)?.takeUnretainedValue()
        } else if let ivar = class_getInstanceVariable(UIApplication.self, "_systemNavigationAction") {
            candidate = object_getIvar(app, ivar)
        } else { return nil }
        let destinations = NSSelectorFromString("destinations")
        guard let action = candidate as? NSObject, action.responds(to: destinations),
              let values = action.perform(destinations)?.takeUnretainedValue() as? [NSNumber],
              let first = values.first else { return nil }
        return PreviousAppReturn(action: action, destination: first.uintValue)
    }

    func open() -> Bool {
        guard Date().timeIntervalSince(capturedAt) < 120,
              UIApplication.shared.applicationState == .active else { return false }
        let selector = NSSelectorFromString("sendResponseForDestination:")
        guard action.responds(to: selector),
              let method = class_getInstanceMethod(type(of: action), selector),
              method_getNumberOfArguments(method) == 3,
              let argumentType = method_copyArgumentType(method, 2) else { return false }
        let returnType = method_copyReturnType(method)
        defer { free(argumentType); free(returnType) }
        // Don't call a changed ABI on a future iOS release.
        guard String(cString: argumentType) == "Q",
              ["B", "c"].contains(String(cString: returnType)) else { return false }
        typealias Send = @convention(c) (AnyObject, Selector, UInt) -> Bool
        let send = unsafeBitCast(method_getImplementation(method), to: Send.self)
        return send(action, selector, destination)
    }
}
