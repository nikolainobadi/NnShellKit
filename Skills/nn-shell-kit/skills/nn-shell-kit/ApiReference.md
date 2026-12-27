# NnShellKit API Reference

Shell command execution from Swift with protocol-based design, timeout support, and proper error handling.

---

<!-- type:Shell -->
## Protocol: Shell

The central abstraction for shell command execution. Depend on this protocol for synchronous execution and testability. Conforming types must satisfy `Sendable`; these methods still block the caller. Use `AsyncShell` for cancellable async execution.

```swift
public protocol Shell: Sendable {
    @discardableResult func bash(_ command: String) throws -> String
    @discardableResult func run(_ program: String, args: [String]) throws -> String
    @discardableResult func bash(_ command: String, onLine: @escaping @Sendable (String) -> Void) throws -> String
    @discardableResult func run(_ program: String, args: [String], onLine: @escaping @Sendable (String) -> Void) throws -> String
    func runAndPrint(_ program: String, args: [String]) throws
    func runAndPrint(bash command: String) throws
}
```

### Methods

| Method | Returns | Description |
|--------|---------|-------------|
| `bash(_ command: String)` | `String` | Executes a bash command with full shell features (pipes, redirects, env vars) |
| `run(_ program: String, args: [String])` | `String` | Executes a program directly without shell interpretation |
| `bash(_ command: String, onLine:)` | `String` | Like `bash(_:)`, and passes each line of output to `onLine` |
| `run(_ program: String, args: [String], onLine:)` | `String` | Like `run(_:args:)`, and passes each line of output to `onLine` |
| `runAndPrint(_ program: String, args: [String])` | `Void` | Executes a program and streams output directly to stdout/stderr |
| `runAndPrint(bash command: String)` | `Void` | Executes a bash command and streams output directly to stdout/stderr |

### Usage Example

```swift
func deploy(using shell: Shell) throws {
    let status = try shell.bash("git status --porcelain")
    if status.isEmpty {
        try shell.runAndPrint(bash: "swift build -c release")
    }
}
```

### Shell Implementations

| Implementation | Key Difference |
|---------------|----------------|
| `NnShell` | Production — executes real processes via Foundation, supports timeout, delivers lines as they arrive |
| `MockShell` | Testing — records commands, returns preconfigured results, and replays their lines one at a time |

### Method Selection Guide

| Need | Use |
|:-----|:----|
| Shell features with captured output | `bash()` |
| Shell features with streamed output | `runAndPrint(bash:)` |
| Direct execution with captured output | `run()` |
| Direct execution with streamed output | `runAndPrint(_:args:)` |
| Captured output, plus each line as it arrives | `run(_:args:onLine:)` / `bash(_:onLine:)` |
| Capture output as a String | `run()` / `bash()` |
| Time-sensitive command with timeout | `run()` / `bash()` with `NnShell(timeout:)` |

### Delegation

- `bash(cmd)` delegates to `run("/bin/bash", args: ["-c", cmd])`
- `runAndPrint(bash: cmd)` delegates to `runAndPrint("/bin/bash", args: ["-c", cmd])`
<!-- /type:Shell -->

---

## Line Delivery

`bash(_:onLine:)` and `run(_:args:onLine:)` are available in NnShellKit 2.6.0 on both `Shell` and `AsyncShell`. Use them with `NnShell` or `AsyncNnShell` to show progress or react to output while a command runs. Both implementations still accumulate the combined output in memory and return it trimmed on success, even if the caller discards the result.

```swift
let output = try shell.bash("swift build", onLine: { line in
    print("build: \(line)")
})

let asyncOutput = try await asyncShell.run("/usr/bin/git", args: ["fetch", "--verbose"], onLine: { line in
    print(line)
})
```

### What the Callback Receives

- Lines from stdout and stderr together, in output order, one at a time for each command.
- Each line without its line ending (`\n` or `\r\n`). Nothing else is trimmed, and blank lines are kept.
- An unfinished last line if one is buffered when delivery ends. On timeout or cancellation, the callback may receive only part of the command's output. Empty output makes no calls.

### Threads and Timing

- `NnShell` and `AsyncNnShell` call `onLine` on a background thread. The callback is `@Sendable`. Synchronize access to shared mutable state, and hop to the main actor for UI updates. Commands running in parallel deliver independently.
- No callback runs after the call returns or throws. To keep that promise, the call waits for a callback that is still running, even past a timeout or cancellation.
- A slow callback also slows reading of the command's output.
- Some programs hold back their output when it goes to a pipe, so their lines arrive late, often all at once when the program exits. NnShellKit doesn't force them to flush. Use the program's own unbuffered or line-buffered option when it has one, such as `grep --line-buffered` or `python3 -u`.

The returned output, errors, null-device stdin, timeout, cancellation and shutdown tracking work as they do without `onLine`. A failing command delivers its lines and then throws `ShellError.failed` with the same output.

### Default Implementations

Protocol extensions implement both methods, so existing `Shell` and `AsyncShell` conformers compile unchanged. A default calls the method without `onLine` and delivers the lines only after the command ends:

- On success, it delivers the lines of the returned string, then returns it. Any trimming performed by the conformer's capturing method also affects the replayed lines.
- On `ShellError.failed`, it delivers the lines of the error's output, then rethrows the error.
- Any other error, such as `CancellationError`, is rethrown with no lines delivered.

`MockShell` and `MockAsyncShell` use these defaults. A custom type that runs real processes should implement both methods itself if its callers need lines while the command runs.

---

<!-- type:NnShell -->
## Struct: NnShell

Production implementation of the Shell protocol using Foundation's Process API.

```swift
public struct NnShell: Shell
```

### Initialization

| Initializer | Description |
|-------------|-------------|
| `init(timeout: TimeInterval? = nil)` | Creates a shell with optional timeout for `run()`/`bash()` calls |

### Properties

| Property | Type | Description |
|----------|------|-------------|
| `timeout` | `TimeInterval?` | Optional timeout for capturing methods; `nil` means wait indefinitely |

### Usage Example

```swift
let shell = NnShell()
let output = try shell.bash("echo Hello, World!")
// output == "Hello, World!"

let timedShell = NnShell(timeout: 30)
let result = try timedShell.run("/usr/bin/git", args: ["status"])
try timedShell.runAndPrint(bash: "swift test")
```

### Output Capture

- `run()` and `bash()` merge stdout and stderr into a single `Pipe`
- Output is read asynchronously on a background `DispatchQueue` to prevent truncation
- Returned output is trimmed with `trimmingCharacters(in: .whitespacesAndNewlines)`
- Error payloads carry raw, untrimmed output
- `bash(_:onLine:)` and `run(_:args:onLine:)` also deliver each line as it arrives; see [Line Delivery](#line-delivery)

### Timeout Support

- Only `run()` and `bash()` support timeouts — `runAndPrint` variants wait indefinitely
- On timeout: sends SIGTERM to the command’s process group when the command leads it, otherwise to the command itself. After a one-second grace period, sends SIGKILL to anything still alive in that target, then throws `ShellError.failed` with exit code `124`.
- Descendants that leave the process group can survive the timeout. The grace period and remaining-output wait can extend the call beyond the configured timeout.
- Timeout output may be partial (only data read before the kill sequence)
- With `onLine`, a timeout delivers any buffered unfinished line before throwing and waits for a callback that is still running

### Standard Input

- `run()` and `bash()` connect the command's stdin to the null device, so any read gets end of input immediately. Captured runs never receive input.
- Each command runs in its own process group, so it is a background job to the terminal. A null stdin keeps commands that read from or configure the terminal through stdin, such as the `claude` CLI, from being suspended by `SIGTTIN`/`SIGTTOU`.
- A command that opens `/dev/tty` directly (ssh or git credential prompts) can still be suspended. Use its non-interactive options and set a timeout.
- `runAndPrint` variants inherit stdin and write to the terminal, so terminal-aware tools can be suspended and never return. Use `run()`/`bash()` for them.

### Error Behavior

| Scenario | Error Type | Details |
|----------|-----------|---------|
| Non-existent executable via `run()`/`bash()` | `NSError` | Foundation error propagated directly — not wrapped in ShellError |
| Non-existent executable via `runAndPrint()` | `ShellError.failed` | Wrapped with code `127`, output `"Could not execute"` |
| Non-zero exit | `ShellError.failed` | Contains program path, exit code, captured output |
| Timeout | `ShellError.failed` | Exit code `124`, partial output captured |
| Launch after `ChildProcesses.terminateAll(gracePeriod:)` begins | `CancellationError` | No process launched; applies to capturing and streaming methods |
<!-- /type:NnShell -->

---

<!-- type:AsyncShell -->
## Protocol: AsyncShell

Import `NnShellKit`. Use this separate protocol for async captured output and task cancellation; use `Shell` for synchronous execution and `runAndPrint`. Both protocols require `Sendable` conformers.

```swift
public protocol AsyncShell: Sendable {
    @discardableResult func bash(_ command: String) async throws -> String
    @discardableResult func run(_ program: String, args: [String]) async throws -> String
    @discardableResult func bash(_ command: String, onLine: @escaping @Sendable (String) -> Void) async throws -> String
    @discardableResult func run(_ program: String, args: [String], onLine: @escaping @Sendable (String) -> Void) async throws -> String
}
```

`AsyncNnShell` is the production implementation; `MockAsyncShell` in `NnShellTesting` supplies configured results for tests. Neither async type provides `runAndPrint`; use the `onLine` methods to receive output while a command runs. See [Line Delivery](#line-delivery).
<!-- /type:AsyncShell -->

---

<!-- type:AsyncNnShell -->
## Struct: AsyncNnShell

```swift
public struct AsyncNnShell: AsyncShell
```

Initialize with `AsyncNnShell()`. There is no timeout parameter. `bash(_:)` delegates to `run("/bin/bash", args: ["-c", command])`; direct execution requires an absolute program path.

```swift
import NnShellKit

func currentBranch(using shell: any AsyncShell) async throws -> String {
    try await shell.run("/usr/bin/git", args: ["branch", "--show-current"])
}
```

### Output and Errors

- Captures stdout and stderr together, trimming whitespace and newlines on success.
- `bash(_:onLine:)` and `run(_:args:onLine:)` also deliver each line as it arrives; see [Line Delivery](#line-delivery).
- Non-zero exit or abnormal termination throws `ShellError.failed` with the program path, termination status, and raw, untrimmed output.
- Launch errors propagate directly from Foundation rather than being wrapped in `ShellError`.
- Stdin is the null device, as with `NnShell.run()`/`bash()`. A command that opens `/dev/tty` directly can still be suspended; cancel the task if it stalls.
- Cancellation throws `CancellationError`, without a captured-output payload. Handle it separately from command failure.
- Once `ChildProcesses.terminateAll(gracePeriod:)` begins, new launches throw `CancellationError`, even from a task that has not been cancelled.

### Cancellation

Cancel the task awaiting the command. A task already cancelled before launch does not spawn a process. For a running command, cancellation sends SIGTERM to its process group when the process leads that group, otherwise to the process itself. Anything still alive in that target receives SIGKILL after a one-second grace period.

Descendants that leave the process group can survive cancellation. Cancellation bounds the wait for remaining output, so an escaped descendant holding the output pipe open does not indefinitely delay the cancellation error. Do not treat the error as proof that every descendant has exited.

With `onLine`, a cancelled command delivers any buffered unfinished line before throwing and waits for a callback that is still running.
<!-- /type:AsyncNnShell -->

---

<!-- type:ChildProcesses -->
## Enum: ChildProcesses

Import `NnShellKit`. Use this API when your application is about to exit to stop commands launched by `NnShell` and `AsyncNnShell`, including `runAndPrint` commands. Arrange the call in your application's shutdown or interrupt handling; creating a shell does not install an interrupt handler.

```swift
public enum ChildProcesses {
    public static func terminateAll(gracePeriod: TimeInterval)
}
```

`gracePeriod` is required and measured in seconds. The call is synchronous and does not throw.

### Shutdown Behavior

- Immediately refuses new launches across all production shell instances, including instances created afterward. They throw `CancellationError`. There is no reset; use this only for application shutdown.
- Sends SIGTERM to each tracked command's process group when the command leads it, otherwise to the command itself. Targets still alive after the grace period receive SIGKILL.
- Blocks until targets have exited or been sent SIGKILL; returning does not guarantee that every descendant has exited. Processes that move to another process group or session are outside the signal target.
- Capturing calls remain tracked while their output drains, so a descendant holding the output pipe open can still be reached after the command itself exits. Commands already finished and unregistered are no longer tracked.
- Signalling an already-running command does not cancel its Swift task. Its result follows the command's termination status (`ShellError.failed` for non-zero or abnormal termination); do not assume shutdown always produces `CancellationError`. An escaped descendant holding the pipe open can still delay output completion.

For cancelling one async operation while keeping the application able to launch commands, cancel its awaiting task instead.
<!-- /type:ChildProcesses -->

---

<!-- type:ShellError -->
## Enum: ShellError

Error type thrown when a shell command fails.

```swift
public enum ShellError: Error, Sendable {
    case failed(program: String, code: Int32, output: String)
}
```

### Cases

| Case | Associated Values | Description |
|------|-------------------|-------------|
| `failed` | `program: String, code: Int32, output: String` | Command failure with the program path, exit code, and combined stdout/stderr output |

### Usage Example

```swift
do {
    try shell.bash("ls /nonexistent")
} catch let error as ShellError {
    if case .failed(let program, let code, let output) = error {
        print("'\(program)' failed with code \(code): \(output)")
        // program == "/bin/bash", code != 0
    }
}
```

### Key Details

- The `program` field for `bash()` failures is always `"/bin/bash"`, not the command string
- Exit code `124` indicates a timeout (Unix `timeout` command convention)
- Exit code `127` indicates executable not found (from `runAndPrint` only)
- `runAndPrint` failures always have `output: ""` since output is streamed, not captured
<!-- /type:ShellError -->

---

## Best Practices

- **Depend on `Shell`, not `NnShell`** — Accept the `Shell` protocol in your types for testability. Instantiate `NnShell` only at the composition root.
- **Use `bash()` for shell features, `run()` for direct execution** — `bash()` supports pipes, redirects, and globbing. `run()` avoids shell interpretation overhead and injection risks.
- **Set timeouts for untrusted commands** — `NnShell(timeout: 30)` prevents hanging. Only `run()`/`bash()` respect the timeout; `runAndPrint` waits indefinitely.
- **Captured runs get no input** — `run()`/`bash()` on both shells use a null stdin. Run terminal-aware tools such as the `claude` CLI through them, not `runAndPrint`.
- **Use `onLine` for progress, `runAndPrint` for plain console output** — `onLine` captures the output, works on both shells and respects timeouts and cancellation. Keep the callback quick, because a slow one slows reading.
- **Stdout and stderr are merged** — Both `run()` and `bash()` combine stdout and stderr into a single output string, and `onLine` receives lines from both. You cannot distinguish between them.
- **Output is auto-trimmed on success** — Trailing newlines and whitespace are stripped from successful output. Error payloads carry raw, untrimmed output.
- **Handle both `NSError` and `ShellError`** — Missing executables throw `NSError` from `run()`/`bash()` but `ShellError` from `runAndPrint()`. Catch broadly or handle both.
- **Exit code 124 = timeout** — This follows the Unix `timeout` command convention. Timeout output may be partial.
- **`@discardableResult`** — Both `run()` and `bash()` are marked `@discardableResult`. Ignore the return value when you only care about success/failure.
- **Unmatched MockShell commands log to stdout** — In command-map mode, unmatched commands print `[MockShell] No result mapped for command: '...'` and return empty string. This appears in test runner output.
