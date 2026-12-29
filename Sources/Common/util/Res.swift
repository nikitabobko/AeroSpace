// periphery:ignore:all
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

    public init(catching body: () async throws(Failure) -> Success) async where Failure: Error {
        do {
            self = .success(try await body())
        } catch {
            self = .failure(error)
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

    public func getOrNil(appendErrorTo errors: inout [Failure]) -> Success? {
        switch self {
            case .success(let success):
                return success
            case .failure(let error):
                errors.append(error)
                return nil
        }
    }

    public func filter(_ failure: @autoclosure () -> Failure, _ predicate: (Success) -> Bool) -> Self {
        flatMap { succ in predicate(succ) ? .success(succ) : .failure(failure()) }
    }

    public func getIgnoringErrorsOrNil() -> Success? {
        return switch self {
            case .success(let success): success
            case .failure: nil
        }
    }

    public func getOrNil(onFailure handle: (Failure) -> ()) -> Success? {
        switch self {
            case .success(let it): return it
            case .failure(let err):
                handle(err)
                return nil
        }
    }

    public func getOrNil(onFailure handle: (Failure) async -> ()) async -> Success? {
        switch self {
            case .success(let it): return it
            case .failure(let err):
                await handle(err)
                return nil
        }
    }

    public func get(or handle: (Failure) async -> Success) async -> Success {
        switch self {
            case .success(let it): return it
            case .failure(let err): return await handle(err)
        }
    }

    @discardableResult
    public func getOrDie(_ msgPrefix: String = "", fileId: MyFileId = #myFileId) -> Success {
        switch self {
            case .success(let suc):
                return suc
            case .failure(let e):
                die(msgPrefix + "\(e)", fileId: fileId)
        }
    }

    public var failureOrNil: Failure? {
        return switch self {
            case .success: nil
            case .failure(let f): f
        }
    }

    public var isSuccess: Bool {
        switch self {
            case .success: true
            case .failure: false
        }
    }
}

extension Res where Failure == String {
    public func get() throws(StrError) -> Success {
        switch self {
            case .success(let it): return it
            case .failure(let err): throw StrError(err)
        }
    }
}

extension Res: Sendable where Success: Sendable, Failure: Sendable {}
extension Res: Equatable where Success: Equatable, Failure: Equatable {}
extension Res: Hashable where Success: Hashable, Failure: Hashable {}
