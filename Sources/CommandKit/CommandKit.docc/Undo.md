# Undo

CommandKit provides structured undo/redo support for SwiftUI

## Overview

Do, undo, and redo in CommandKit is best thought of as a series of steps:

- A ``Command`` is invoked.
- If the ``Command`` is an ``UndoableCommand`` an undo operation is registered with SwiftUI
- If the user clicks undo, the undo ``Command`` is posted
- If the ``Command`` that *is* the undo is also ``UndoableCommand``, a redo operation is registered

If your ``Command`` is ``UndoableCommand``, you can undo.
If your ``UndoableCommand`` is ``UndoableCommand``, you can redo.

### Connection

Undo support requires you supply an `UndoManager` to your command processor. This is the same `UndoManager`
from `Foundation` that you would connect to menus, buttons, and the user interface.

Undo is registered after every handler has succeeded. If any handler throws, there is no undo step, so check that a
command can be done before changing any state. Failures are reported by ``CommandProcessor/failures()``.

Undo and redo follow the same rule. If the reversing command throws, nothing moves: the step stays on the undo stack, or
the redo stack, no new redo or undo is offered, and the failure is reported like any other.

If you forget an `UndoManager` - undo will silently fail.

### Saving History

Commands are `Codable`, so undo can outlive the app. Save ``CommandProcessor/history()`` with your document, and pass it
to ``CommandProcessor/restore(_:)`` when the document opens again.

### Sliders

A drag should be one undo step. Show the changing value as a preview while the finger is down, then post a single
command holding the first and last values when it lifts.

### Undoable Commands

Making a command undoable requires that your ``Command`` have enough data within it to fabricate the ``UndoableCommand``. 
This might be a bit more state than you expect - for example an edit changing a color will need the before and after color
so that they can be swapped to undo.

Your ``CommandHandler`` will also need to implement enough state to do, undo, and redo. For Create/Delete/Restore, a great
way to do this is have a *trashcan*, where deleted objects can live to be later restored.
