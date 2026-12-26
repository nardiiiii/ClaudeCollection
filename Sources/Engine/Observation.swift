import Foundation

// Combine only exists on Apple systems. These have the same names, so the shared code does not change.

@MainActor
enum ChangeHub {
    /// Called after each change of a published property, with the object it belongs to.
    static var onChange: (AnyObject) -> Void = { _ in }
}

struct ChangeSender {
    let owner: AnyObject
    @MainActor func send() { ChangeHub.onChange(owner) }
}

protocol ObservableObject: AnyObject {}
extension ObservableObject {
    var objectWillChange: ChangeSender { ChangeSender(owner: self) }
}

@propertyWrapper
struct Published<Value> {
    private var value: Value
    init(wrappedValue: Value) { value = wrappedValue }

    @available(*, unavailable, message: "Only for classes")
    var wrappedValue: Value { get { fatalError() } set { fatalError() } }

    static subscript<Owner: ObservableObject>(_enclosingInstance owner: Owner,
                                              wrapped wrapped: ReferenceWritableKeyPath<Owner, Value>,
                                              storage storage: ReferenceWritableKeyPath<Owner, Published<Value>>) -> Value {
        get { owner[keyPath: storage].value }
        set {
            owner[keyPath: storage].value = newValue
            // Every published property belongs to an object of the main actor.
            MainActor.assumeIsolated { ChangeHub.onChange(owner) }
        }
    }
}
