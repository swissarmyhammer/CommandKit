# ``CommandKit``

Structure your application with the Command Processor pattern. 
This allows you to separate *what to do* from *how to do it*.

Commands and a CommandProcessor provide a structured method for multiuser
applications. Commands run by one user on their device can be stored, forwared,
and replayed on another user's device to synchronize state with a ``CommandProcessor/Connection``.

## Overview

CommandKit has three main concepts:
- ``Command``: what to do
- ``CommandHandler``: how to do it
- ``CommandProcessor``: where it gets done

As an analogy, think of the command line interface at the terminal.

The command you type at the *command line* -- is the ``Command`` -- data-not-code that includes:
- the name of a program to run
- the arguments to the program

The *program* that runs is the ``CommandHandler``.

The *shell* takes this string data command, and executes it. The shell is a ``CommandProcessor``.

CommandKit supplies these three concepts and implements them with Swift Concurrency, providing high parallelism and asyncronicity.

## Notes
A ``Command`` is not required to have logic to 'handle itself' as in the classic command pattern, it is just the data that is needed to execute the command.

Use a ``CommandHandler/HandlerClosure`` to provide the actual logic.

## Topics

### Devices together

- ``CommandProcessor/Connection``
- <doc:NearbyDevices>
- ``CommandProcessor/NearbyConnection``
- ``CommandProcessor/GroupSessionConnection``
- ``CommandProcessor/Relay``
