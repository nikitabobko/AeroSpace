extension Array {
    public func transposed<T>() -> [[T]] where Self.Element == [T] {
        if isEmpty {
            return []
        }
        let table: [[T]] = self
        var result: [[T]] = []
        loop: for columnIndex in 0... {
            switch columnIndex < table.first.orDie().count {
                case true: result += [table.map { row in row.getOrNil(atIndex: columnIndex).orDie() }]
                case false: break loop
            }
        }
        return result
    }

    public func singleOrNil(where predicate: (Self.Element) throws -> Bool) rethrows -> Self.Element? {
        var found: Self.Element? = nil
        for elem in self where try predicate(elem) {
            switch found == nil {
                case true: found = elem
                case false: return nil
            }
        }
        return found
    }

    public func firstNotNilOf<R>(_ mapper: (Element) -> R?) -> R? {
        for elem in self {
            let mapped = mapper(elem)
            if let mapped { return mapped }
        }
        return nil
    }

    public mutating func removeFirst(where predicate: (Element) -> Bool) {
        if let index = firstIndex(where: predicate) {
            remove(at: index)
        }
    }
}
