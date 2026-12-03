/// Requests that arrive while the value loads wait for that load instead of starting another.
@MainActor final class SharedLoad<Value> {
    private var value: Value?
    private var waiting: [@MainActor (Value) -> Void]?

    func use(
        loading make: @escaping @MainActor @Sendable () async -> Value,
        then body: @escaping @MainActor (Value) -> Void
    ) {
        if let value { return body(value) }
        if waiting != nil {
            waiting?.append(body)
            return
        }
        waiting = [body]
        Task {
            let made = await make()
            value = made
            let ready = waiting ?? []
            waiting = nil
            for body in ready { body(made) }
        }
    }

    func clear() { value = nil }
}
