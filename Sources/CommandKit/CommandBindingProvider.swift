import Observation
import SwiftUI
import Tagged

/// Bind to an `Observable` by `KeyPath`. Show it with a `View`. Change it with a `Command`.
///
/// Requires a ``CommandProcessor`` in the SwiftUI `Environment`.
///
/// Use this in SwiftUI views to connect property editing to the command processor. You won't need to explicitly
/// post the command. You just need to return a new command instance.
///
/// Provide undo support with an ``UndoableCommand``, which will be posted to the command processor via the
/// Foundation provided `UndoManager`.
///
/// Handle your provided commands elsewhere, not in the SwiftUI stack -- too easy to have the command
/// handlers created over and over!
/// Good locations for command handlers include in your Store or directly in your Model objects.
///
/// Using a command rather than direct data binding allows you handle the command in multiple locations,
/// which is useful to synchronize multiple systems, particularly remote / multiplayer / multiuser cases.
public struct CommandBindingProvider<Observed, Value, WrappedView>: View
    where
    Observed: Observable & AnyObject,
    Value: Equatable,
    WrappedView: View {
    public typealias ChangeTuple = (observed: Observed, oldValue: Value, newValue: Value)
    public typealias ChangeCommandClosure = (ChangeTuple) -> any Command

    private var commandProcessor: CommandProcessor
    private var wrappedView: (Binding<Value>) -> WrappedView
    private var onChangeCommand: ChangeCommandClosure?
    private var observable: Observed
    private var bindTo: KeyPath<Observed, Value>

    public init(
        _ observable: Observed,
        bindTo: WritableKeyPath<Observed, Value>,
        @ViewBuilder wrappedView: @escaping (Binding<Value>) -> WrappedView,
        onChangeCommand: ChangeCommandClosure?,
        _ commandProcessor: CommandProcessor = .main
    ) {
        self.commandProcessor = commandProcessor
        self.observable = observable
        self.bindTo = bindTo
        self.wrappedView = wrappedView
        self.onChangeCommand = onChangeCommand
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
            if let changeCommand = onChangeCommand?((observed: self.observable, oldValue: currentValue, newValue: newValue)) {
                commandProcessor.post(changeCommand)
            }
        }
    }

    public var body: some View {
        wrappedView(interceptedBinding)
    }
}
