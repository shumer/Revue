/// The state of something fetched from GitHub.
public enum Loadable<Value> {
    case idle
    case loading
    case loaded(Value)
    case failed(any Error)

    public var value: Value? {
        if case .loaded(let value) = self { value } else { nil }
    }

    public var isLoading: Bool {
        if case .loading = self { true } else { false }
    }

    public var error: (any Error)? {
        if case .failed(let error) = self { error } else { nil }
    }
}
