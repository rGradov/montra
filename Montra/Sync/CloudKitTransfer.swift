import CoreData
import Foundation
import ObjectiveC
import SwiftData

/// Asks SwiftData's CloudKit mirror to export and import now.
///
/// `NSPersistentCloudKitContainer` has no public "sync now". The mirror already
/// registers export and import activities with CloudKit's scheduler and normally
/// waits for that scheduler. A restore, or the sidebar reload button, invokes
/// those same activities immediately. A store without a mirror — in-memory
/// tests, snapshots — reports that nothing was started and does not touch the
/// network.
enum CloudKitTransfer {
    /// Starts export and import. `completion` runs on the main queue once both
    /// activities have called back. Returns false when there is nothing to ask.
    static func request(in container: ModelContainer?, completion: @escaping @Sendable () -> Void) -> Bool {
        guard let container, let store = persistentStore(in: container) else { return false }
        let delegateSelector = NSSelectorFromString("mirroringDelegate")
        guard store.responds(to: delegateSelector),
              let delegate = store.perform(delegateSelector)?.takeUnretainedValue() as? NSObject else { return false }
        let ready = (delegate.value(forKey: "_successfullyInitialized") as? NSNumber)?.boolValue ?? false
        guard ready else { return false }
        guard let scheduler = delegate.value(forKey: "_scheduler") as? NSObject,
              scheduler.responds(to: NSSelectorFromString("handlersByCKActivityIdentifier")),
              let handlers = scheduler.perform(NSSelectorFromString("handlersByCKActivityIdentifier"))?
                .takeUnretainedValue() as? NSDictionary else { return false }

        var wanted: [(String, AnyObject)] = []
        for case let identifier as String in handlers.allKeys {
            guard identifier.contains(".export.") || identifier.contains(".import."),
                  let block = handlers[identifier] as? AnyObject else { continue }
            wanted.append((identifier, block))
        }
        guard !wanted.isEmpty else { return false }

        let cloudContainer = delegate.value(forKey: "_container")
        let containerID = (cloudContainer as? NSObject)?.value(forKey: "containerIdentifier") as? String
            ?? SyncService.containerIdentifier

        let group = DispatchGroup()
        var started = 0
        for (identifier, block) in wanted {
            guard let activity = makeActivity(
                identifier: identifier,
                containerID: containerID,
                cloudContainer: cloudContainer
            ) else { continue }
            started += 1
            group.enter()
            invoke(block, activity: activity) { _ in
                group.leave()
            }
        }
        guard started > 0 else { return false }
        group.notify(queue: .main, execute: completion)
        return true
    }

    private static func persistentStore(in container: ModelContainer) -> NSPersistentStore? {
        let mirror = Mirror(reflecting: container)
        guard let stores = mirror.children.first(where: { $0.label == "datastores" })?.value else { return nil }
        for element in Mirror(reflecting: stores).children {
            for part in Mirror(reflecting: element.value).children {
                if let store = unwrapStore(part.value) { return store }
            }
        }
        return nil
    }

    private static func unwrapStore(_ value: Any) -> NSPersistentStore? {
        if let store = value as? NSPersistentStore { return store }
        let mirror = Mirror(reflecting: value)
        if let nested = mirror.children.first(where: { $0.label == "store" })?.value {
            return unwrapStore(nested)
        }
        if mirror.displayStyle == .optional, let some = mirror.children.first?.value {
            return unwrapStore(some)
        }
        return nil
    }

    private static func makeActivity(identifier: String, containerID: String, cloudContainer: Any?) -> AnyObject? {
        guard let activityClass = NSClassFromString("CKSchedulerActivity") else { return nil }
        let allocSelector = NSSelectorFromString("alloc")
        typealias Alloc = @convention(c) (AnyClass, Selector) -> AnyObject
        let allocated = unsafeBitCast(
            class_getMethodImplementation(object_getClass(activityClass)!, allocSelector),
            to: Alloc.self
        )(activityClass, allocSelector)

        let initSelector = NSSelectorFromString("initWithIdentifier:containerID:priority:")
        typealias Init = @convention(c) (AnyObject, Selector, NSString, NSString, Int64) -> AnyObject
        let activity = unsafeBitCast(
            class_getMethodImplementation(activityClass, initSelector),
            to: Init.self
        )(allocated, initSelector, identifier as NSString, containerID as NSString, 1)
        activity.setValue(true, forKey: "overrideRateLimiting")
        activity.setValue(false, forKey: "shouldDefer")
        activity.setValue(Date.distantPast, forKey: "earliestStartDate")
        if let cloudContainer {
            activity.setValue(cloudContainer, forKey: "container")
        }
        return activity
    }

    private static func invoke(_ block: AnyObject, activity: AnyObject, completion: @escaping @Sendable (Int64) -> Void) {
        typealias Callback = @convention(block) (Int64) -> Void
        typealias Handler = @convention(block) (AnyObject, @escaping Callback) -> Void
        let handler = unsafeBitCast(block, to: Handler.self)
        let callback: Callback = { code in completion(code) }
        handler(activity, callback)
    }
}
