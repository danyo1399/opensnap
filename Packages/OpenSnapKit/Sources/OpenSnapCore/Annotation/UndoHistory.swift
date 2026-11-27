import Foundation

/// Snapshot-based undo/redo for small value types such as `AnnotationDocument`.
public struct UndoHistory<State: Equatable> {
    public private(set) var current: State
    public let limit: Int
    private var undoStack: [State] = []
    private var redoStack: [State] = []

    public init(_ initial: State, limit: Int = 200) {
        self.current = initial
        self.limit = limit
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Applies `change` to the current state, recording an undo step if anything changed.
    public mutating func apply(_ change: (inout State) -> Void) {
        var next = current
        change(&next)
        guard next != current else { return }
        undoStack.append(current)
        if undoStack.count > limit { undoStack.removeFirst(undoStack.count - limit) }
        redoStack.removeAll()
        current = next
    }

    public mutating func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(current)
        current = previous
    }

    public mutating func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(current)
        current = next
    }
}
