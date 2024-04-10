import Observation
import SwiftUI

/// Bind to an ``Observable`` by `KeyPath`, providing a wrapped view and a ``Command`` to post on change.
///
/// Use this in SwiftUI views to connect property editing to the command processor. You won't need to explicitly
/// post the command. You just need to return a new command instance.
///
/// Provide undo support with an `onUndoCommand`, which will be posted to the command processor via the
/// Foundation provided UndoManager. Redo support is automatically created.
///
/// Handle your provided commands elsewhere, not in the SwiftUI stack.
/// Good locations include in your Store or directly in your Model objects.
///
/// Using a command rather than direct data binding allows you handle the command in multiple locations,
/// which is useful to synchronize multiple systems, particularly remote / multiplayer / multiuser cases.
public struct CommandBindingProvider<Observed, Value, WrappedView>: View
    where
    Observed: Observable & AnyObject,
    Value: Equatable,
    WrappedView: View {
    public typealias ChangeTuple = (observed: Observed, oldValue: Value, newValue: Value)
    public typealias ChangeCommandClosure = (ChangeTuple) -> Command

    private var wrappedView: (Binding<Value>) -> WrappedView
    private var onChangeCommand: ChangeCommandClosure?
    private var onUndoCommand: ChangeCommandClosure?
    private var observable: Observed
    private var bindTo: KeyPath<Observed, Value>
    private let localUndoManager: UndoManager?

    // undo is provided by the environment
    @Environment(\.undoManager) private var environmentUndoManager

    public init(
        _ observable: Observed,
        bindTo: WritableKeyPath<Observed, Value>,
        undoManager: UndoManager? = nil,
        @ViewBuilder wrappedView: @escaping (Binding<Value>) -> WrappedView,
        onChangeCommand: ChangeCommandClosure?,
        onUndoCommand: ChangeCommandClosure?
    ) {
        self.observable = observable
        self.bindTo = bindTo
        self.localUndoManager = undoManager
        self.wrappedView = wrappedView
        self.onChangeCommand = onChangeCommand
        self.onUndoCommand = onUndoCommand
    }

    var interceptedBinding: Binding<Value> {
        Binding {
            let value = observable[keyPath: bindTo]
            return value
        } set: { newValue in
            // There is a specific bug in ``ColorPicker`` that fires the change twice when selecting a color.
            // Duplicate 'non change' changes are worth discarding!
            let currentValue = observable[keyPath: bindTo]
            if currentValue == newValue {
                return
            }
            // build the command and post it for processing
            let changeCommand = onChangeCommand?((observed: self.observable, oldValue: currentValue, newValue: newValue))
            if changeCommand != nil {
                commandProcessor.post(changeCommand!)
            }
            let undoCommand = onUndoCommand?((observed: self.observable, oldValue: currentValue, newValue: newValue))
            if undoCommand != nil {
                // undo in a group so we get a nice atomic undo
                undoManager?.beginUndoGrouping()
                defer {
                    undoManager?.endUndoGrouping()
                }
                // and here is our actual redo
                undoManager?.registerUndo(withTarget: commandProcessor) { commandProcessor in
                    // this is the 'redo' reversing new and old values
                    if changeCommand != nil {
                        undoManager?.registerUndo(withTarget: commandProcessor) { commandProcessor in
                            commandProcessor.post(changeCommand!)
                        }
                    }
                    commandProcessor.post(undoCommand!)
                }
            }
        }
    }

    private var undoManager: UndoManager? {
        return localUndoManager ?? environmentUndoManager
    }

    private var commandProcessor: CommandProcessor {
        return CommandProcessor.main
    }

    public var body: some View {
        wrappedView(interceptedBinding)
    }
}
