//
//  KeptDefault.swift
//  SolaPraise
//
//  A choice kept in the defaults, for a view to draw from: `@Kept("key")`.
//
//  WHY NOT @AppStorage: it reran the body of the view that held it
//  whenever anything was written to the defaults, whatever the key — and
//  the quota ledger writes there at every call to YouTube. Through one
//  feed refresh the 찬양 tab was drawn eighty-nine times, seventy-four of
//  them for its two stored choices, neither of which had changed; those
//  were the seconds before a scroll went smoothly (user, 2026-11-27,
//  counted with `Self._printChanges()`).
//
//  `@Kept` is the same thing to the view — the value, a `$binding`, kept
//  across launches, and following the key when another screen writes it
//  (설정 changes the appearance, the app's root follows) — but the view is
//  drawn again only when its own key's value is another one. Every write
//  to the defaults is still heard; it costs one read of the key.
//
//  Tools/check-kept-default.swift writes to a defaults of its own and
//  counts what is published.
//

import Combine
import SwiftUI

/// One key of the defaults as a value that says when it has changed — and
/// only then.
final class KeptValue<Value: Equatable>: ObservableObject {

    @Published private(set) var value: Value

    private let defaults: UserDefaults
    private let read: (UserDefaults) -> Value
    private let write: (Value, UserDefaults) -> Void
    private var watching: NSObjectProtocol?

    init(defaults: UserDefaults = .standard,
         read: @escaping (UserDefaults) -> Value,
         write: @escaping (Value, UserDefaults) -> Void) {
        self.defaults = defaults
        self.read = read
        self.write = write
        value = read(defaults)
        // Posted on whichever thread wrote; what is published is for the
        // main one.
        watching = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: defaults, queue: nil
        ) { [weak self] _ in
            if Thread.isMainThread {
                self?.readAgain()
            } else {
                DispatchQueue.main.async { self?.readAgain() }
            }
        }
    }

    deinit {
        if let watching { NotificationCenter.default.removeObserver(watching) }
    }

    /// Published only when the key holds another value: most writes to the
    /// defaults are to some other key.
    private func readAgain() {
        let now = read(defaults)
        if now != value { value = now }
    }

    func set(_ new: Value) {
        guard new != value else { return }
        value = new
        write(new, defaults)
    }
}

@propertyWrapper
struct Kept<Value: Equatable>: DynamicProperty {

    @StateObject private var kept: KeptValue<Value>

    var wrappedValue: Value {
        get { kept.value }
        nonmutating set { kept.set(newValue) }
    }

    var projectedValue: Binding<Value> {
        let kept = kept
        return Binding(get: { kept.value }, set: { kept.set($0) })
    }

    fileprivate init(read: @escaping (UserDefaults) -> Value, write: @escaping (Value, UserDefaults) -> Void) {
        _kept = StateObject(wrappedValue: KeptValue(read: read, write: write))
    }
}

extension Kept where Value == String {
    init(wrappedValue usual: String, _ key: String) {
        self.init(read: { $0.string(forKey: key) ?? usual }, write: { $1.set($0, forKey: key) })
    }
}

extension Kept where Value == Double {
    init(wrappedValue usual: Double, _ key: String) {
        self.init(read: { $0.object(forKey: key) as? Double ?? usual }, write: { $1.set($0, forKey: key) })
    }
}

extension Kept where Value == Bool {
    init(wrappedValue usual: Bool, _ key: String) {
        self.init(read: { $0.object(forKey: key) as? Bool ?? usual }, write: { $1.set($0, forKey: key) })
    }
}

/// A choice among cases, kept by its name. One the defaults hold that is no
/// case any more reads as the usual.
extension Kept where Value: RawRepresentable, Value.RawValue == String {
    init(wrappedValue usual: Value, _ key: String) {
        self.init(read: { $0.string(forKey: key).flatMap(Value.init(rawValue:)) ?? usual },
                  write: { $1.set($0.rawValue, forKey: key) })
    }
}

extension KeptValue where Value == String {
    /// For the check, and for anything that is not a view.
    convenience init(_ key: String, usual: String, defaults: UserDefaults = .standard) {
        self.init(defaults: defaults, read: { $0.string(forKey: key) ?? usual }, write: { $1.set($0, forKey: key) })
    }
}

extension KeptValue where Value: RawRepresentable, Value.RawValue == String {
    convenience init(_ key: String, usual: Value, defaults: UserDefaults = .standard) {
        self.init(defaults: defaults,
                  read: { $0.string(forKey: key).flatMap(Value.init(rawValue:)) ?? usual },
                  write: { $1.set($0.rawValue, forKey: key) })
    }
}
