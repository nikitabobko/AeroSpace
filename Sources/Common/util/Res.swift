public enum Res<Success, Failure> {
    case success(Success)
    case failure(Failure)

    public init(catching body: () throws(Failure) -> Success) where Failure: Error {
        do {
            self = .success(try body())
        } catch {
            self = .failure(error)
        }
    }

    public func get() throws(Failure) -> Success where Failure: Error {
        switch self {
            case .success(let it): return it
            case .failure(let err): throw err
        }
    }

    public func map<NewSuccess>(_ transform: (Success) throws -> NewSuccess) rethrows -> Res<NewSuccess, Failure> {
        switch self {
            case .success(let it): .success(try transform(it))
            case .failure(let err): .failure(err)
        }
    }

    public func mapError<NewFailure>(_ transform: (Failure) throws -> NewFailure) rethrows -> Res<Success, NewFailure> {
        switch self {
            case .success(let it): .success(it)
            case .failure(let err): .failure(try transform(err))
        }
    }

    public func flatMap<NewSuccess>(_ transform: (Success) throws -> Res<NewSuccess, Failure>) rethrows -> Res<NewSuccess, Failure> {
        switch self {
            case .success(let it): try transform(it)
            case .failure(let err): .failure(err)
        }
    }

    public func flatMapError<NewFailure>(_ transform: (Failure) throws -> Res<Success, NewFailure>) rethrows -> Res<Success, NewFailure> {
        switch self {
            case .success(let it): .success(it)
            case .failure(let err): try transform(err)
        }
    }
}

extension Res: Sendable where Success: Sendable, Failure: Sendable {}
extension Res: Equatable where Success: Equatable, Failure: Equatable {}
extension Res: Hashable where Success: Hashable, Failure: Hashable {}
