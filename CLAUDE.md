# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Imports

@~/.claude/guidelines/style/shared-formatting-claude.md
@~/.claude/guidelines/testing/base_unit_testing_guidelines.md

## Skill Documentation

`Skills/nn-shell-kit/` holds the published API-reference skill. It lives here — not in a separate
skills repo — so the API and its documentation change in the same PR. It previously lived in the
`nelix-swift-tools` marketplace, where nothing tied it to this package's releases.

- **Any PR changing the public API must update `Skills/`.** Nothing enforces this in CI, so
  check it by hand whenever a PR touches `public`/`open`/`package` declarations in `Sources/`.
- **`Skills/nn-shell-kit/.claude-plugin/plugin.json` deliberately has no `version` field.**
  Do not reintroduce one — the installer keys its cache by commit sha, and a hand-maintained
  version number is exactly the stale-number problem this layout removes.
- **SwiftPM ignores `Skills/`** — it is not a target and must not become one.
- `Skills/nn-shell-kit/skills/nn-shell-kit/manifest.json` pins the sha and per-file hashes of the
  `Sources/` state the docs describe. Regenerate it when the docs are updated.

### Releasing

The skill is consumed as `nn-shell-kit@nn-skills-marketplace`, pinned to a **tag** rather than
tracking `main`. **Doc changes therefore reach consumers on release, not on merge** — a correction
merged to `main` is invisible until the next tag. A release is two steps in two repos:

1. Tag this repo (no `v` prefix — matches the `2.2.0` convention) and push the tag.
2. Update the `nn-shell-kit` entry's `ref` in the marketplace's `.claude-plugin/marketplace.json` to
   the release tag and merge that change in the marketplace repo. This repo has no workflow
   to automate the bump.

An unbumped `ref` continues to serve the previous release's docs.

## Project Overview

NnShellKit is a lightweight Swift package that provides a simple interface for executing shell commands from Swift code. It offers both direct program execution and bash command execution with proper error handling, through synchronous and cancellable async interfaces. `Package.swift` requires Swift tools 5.9+ and macOS 13+.

## Core Architecture

The package follows a protocol-oriented design with synchronous and async shell interfaces:

`NnShellTesting` re-exports `NnShellKit`, so `import NnShellTesting` makes the production public API available alongside the mocks. Accessing internal production types still requires `@testable import NnShellKit`.

### Shell Protocol
The synchronous abstraction requires `Sendable` conformance and defines six methods:
- `bash(_ command: String)` - Executes bash commands with full shell features (pipes, redirects, etc.), returns captured output
- `run(_ program: String, args: [String])` - Executes programs directly without shell interpretation, returns captured output
- `bash(_:onLine:)` and `run(_:args:onLine:)` - Same as above, and also pass each line of output to a callback (see **Line Delivery**)
- `runAndPrint(_ program: String, args: [String])` - Executes programs and streams output directly to stdout/stderr (no capture)
- `runAndPrint(bash command: String)` - Executes bash commands and streams output directly to stdout/stderr (no capture)

### AsyncShell Protocol
The async abstraction also requires `Sendable` conformance and defines `bash(_:)`, `run(_:args:)` and their `onLine` versions as `async throws` methods returning captured output. It has no `runAndPrint` methods or timeout parameter.

### Line Delivery
`onLine` is an `@escaping @Sendable (String) -> Void` callback for lines of combined stdout and stderr. On success, the production shells return the same trimmed output as the overloads without a callback. The internal `LineDelivery` does the splitting for both shells and for the default implementations:
- `NnShell` and `AsyncNnShell` deliver complete lines as they arrive on a background reader queue, one at a time for each command. Parallel commands deliver independently, so a shared callback must be thread-safe
- The line ending (`\n` or `\r\n`) is removed and nothing else is trimmed. Blank lines are kept, and an unfinished last line is delivered, including at a timeout or cancellation
- No callback runs after the call returns or throws. `LineDelivery` holds its lock while calling `onLine`, so finishing waits for a running callback, even past a timeout or cancellation. A slow callback also slows reading
- `ProcessRunner` never calls `onLine` while holding its `state` lock, because `cancel()` needs that lock
- The default implementations in the protocol extensions replay the returned output, or a `ShellError.failed`'s output before rethrowing, after the command ends. Both mocks use them. The methods must stay protocol requirements so calls through `any Shell` and `any AsyncShell` dispatch to the live implementations
- Some programs hold back their output when it goes to a pipe, so their lines arrive late. The package doesn't force them to flush

### Implementation Types
- **NnShell** - Production implementation using Foundation's Process API with timeout support
- **AsyncNnShell** - Production async implementation using the internal `ProcessRunner` for process execution and task cancellation
- **MockShell** - `Sendable` struct with flexible result strategies (array-based or command-specific); copies share locked state, and subclassing is unavailable
- **MockAsyncShell** - Async test implementation wrapping `MockShell`; checks task cancellation before recording a command or consuming a result
- **MockCommand** - Defines specific command behaviors for precise test control

### Child Process Shutdown
`ChildProcesses.terminateAll(gracePeriod:)` stops tracked processes from `NnShell` (including streaming commands) and `AsyncNnShell`. It signals the process group when the launched process leads it, otherwise the process itself, sending `SIGTERM` and then `SIGKILL` to remaining targets after the supplied grace period. It blocks until targets have exited or been sent `SIGKILL`; processes that escape their group are outside its signal target.

This is an application-exit operation: the shared `ProcessGroupRegistry` permanently refuses new launches once shutdown begins, with no reset. Shutdown tests use fresh registries through the internal `NnShell(timeout:registry:)` and `AsyncNnShell(registry:)` initializers so they do not shut down the shared registry.

### Error Handling
- **ShellError.failed** - Contains program path, exit code, and combined stdout/stderr output
- Both stdout and stderr are captured to a single stream and trimmed
- Async execution throws `CancellationError` for task cancellation
- After `ChildProcesses.terminateAll(gracePeriod:)` begins, all new production shell launches throw `CancellationError`, including `runAndPrint`

## Development Commands

### Building and Testing
```bash
# Build the package
swift build

# Run all tests
swift test

# Run tests for a specific suite — the filter matches the type name, not the @Test description
swift test --filter "NnShellTests"
swift test --filter "MockShellTests"
swift test --filter "ShellErrorTests"
```

A filter that matches nothing runs 0 tests and still **exits 0**, so a typo reads as a green run.
Check the reported test count.

### Test Structure
Tests use Swift Testing (not XCTest) and follow the `nn-testing:swift-unit-tests` skill conventions:
- `@Test` on its own line above a backtick-escaped, behavior-driven function name — never the
  `@Test("description")` string form. Raw identifiers need Swift 6.2+, which is why CI runs on `macos-26`.
  Names describe observable behavior and avoid method names (`Shutting down child processes…`, not `terminateAll…`)
- Plain structs group the tests (`struct MockShellTests { ... }`) — no `@Suite` attribute is used
- The first behavioral group lives in the struct; further groups are `// MARK:`-labeled extensions
- Exactly one `makeSUT` per file, in a `private extension` labeled `// MARK: - SUT` at the bottom of the file.
  It has no default parameters; when a test also observes a collaborator it returns a tuple
  (e.g. `(sut:, registry:)`), and tests bind only what they use (`makeSUT(timeout: nil).sut`)
- Shell and registry tests get a fresh `ProcessGroupRegistry` from `makeSUT`, never the shared one
- `#expect(x)` / `#expect(!x)` for booleans, never `== true` / `== false`; unwrap optionals with
  `try #require` before comparing
- A value passed in and asserted back is held in one named local, not repeated as a literal
- No comments inside test cases; file-local helpers go in a separate `private extension`, not the SUT one

## Testing Strategy

### MockShell Features (v2.0.0)
The MockShell provides comprehensive testing capabilities:
- **Command Recording** - All executed commands are stored in `executedCommands` array; recording and result consumption happen under one lock so the Nth recorded command receives the Nth FIFO result even with concurrent callers
- **Result Strategies**:
  - Array-based: Predefined results returned in FIFO order via `results` parameter
  - Command-based: Specific results mapped to commands using `MockCommand` instances
- **Error Simulation** - Set `shouldThrowErrorOnFinal: true` to simulate failures when results exhausted
- **runAndPrint Support** - Both `runAndPrint(_:args:)` and `runAndPrint(bash:)` methods record commands and consume results without returning output
- **Line Delivery** - The `onLine` methods record the command once, then deliver the result's lines after the mock's lock is released, so a callback can read the mock
- **Convenience Methods** - `executedCommand(containing:)`, `commandCount(containing:)`, etc.

### Test File Organization
All test files live in `Tests/NnShellKitTests/`:
- `NnShellTests.swift` - Tests for the production NnShell implementation including line delivery, process-group timeouts and shutdown of captured and streaming commands
- `AsyncNnShellTests.swift` - Tests for async execution, line delivery, errors, cancellation, and child-process shutdown
- `LineDeliveryTests.swift` - Tests for splitting chunks into lines, the unfinished last line, and stopping delivery
- `ProcessGroupRegistryTests.swift` - Tests for shutdown escalation, tracking, and launch/shutdown races
- `MockShellTests.swift` - Tests for MockShell testing utility, result strategies, line delivery, and concurrent command/result pairing
- `MockAsyncShellTests.swift` - Tests for async mock results, recording, line delivery, and cancellation before execution
- `ShellErrorTests.swift` - Tests for error handling and ShellError enum
- `ProcessTestHelpers.swift` - Not a test file: shared helpers for observing real processes. `ProcessProbe`
  polls (with sync and async overloads) for pids, files, and process death, throwing `ProcessIDTimeout` when
  no pid appears; `BackgroundRun` runs blocking work on a thread at the caller's QoS;
  `LineRecorder` stores delivered lines and when they arrived, waits for a given line, and can block a callback

`MockShell`, `MockAsyncShell`, and `MockCommand` are **not** test files — they ship to consumers from
`Sources/NnShellTesting/`.

## Code Conventions

### File Headers
All Swift files use "Nikolai Nobadi" in the "Created by" comment header.

### API Design
- Both `run()` and `bash()` methods are marked `@discardableResult`
- Combined stdout/stderr output with automatic trimming
- `Shell` and `AsyncShell` enable dependency injection for testing and require conforming types to be `Sendable`

### MockShell Usage Patterns (v2.0.0)

#### Array-based results:
```swift
let mock = MockShell(results: ["output1", "output2"])
try mock.bash("git status")  // Returns "output1"
assert(mock.executedCommands.first == "git status")
```

#### Command-specific results:
```swift
let mock = MockShell(commands: [
    MockCommand(command: "git status", output: "main branch"),
    MockCommand(command: "git push", error: .failed(program: "/bin/bash", code: 1, output: "error"))
])
try mock.bash("git status")  // Returns "main branch"
```

## Key Implementation Details (v2.0.0)

- `bash()` method delegates to `run("/bin/bash", args: ["-c", command])`
- `runAndPrint(bash:)` method delegates to `runAndPrint("/bin/bash", args: ["-c", command])`
- Captured runs (`NnShell.run`/`bash` and `AsyncNnShell` via `ProcessRunner`) set stdin to `FileHandle.nullDevice`. Each child is in its own process group, so it is a background job to the terminal: an inherited terminal stdin lets job control (`SIGTTIN`/`SIGTTOU`) suspend it, and `run` hangs because stops never fire the termination handler. Do not remove it. `runAndPrint` deliberately still inherits stdin.
- Commands that open `/dev/tty` directly bypass stdin and can still hang. Prefer non-interactive options and set an `NnShell` timeout or cancel the `AsyncNnShell` task if it stalls.
- The stdin tests check `[ /dev/stdin -ef /dev/null ]` and immediate EOF. CI may already inherit null stdin, masking a regression. To exercise terminal inheritance, run `script -q /dev/null swift test` (a pty).
- NnShell supports configurable timeouts to prevent hanging commands (not applicable to `runAndPrint`). A timeout signals the process group when the launched process leads it, otherwise the process itself, with `SIGTERM` and a `SIGKILL` fallback after one second, then throws `ShellError.failed` with code 124
- Output is read asynchronously to prevent truncation issues
- `runAndPrint` methods stream output directly to console using `FileHandle.standardOutput` and `FileHandle.standardError`
- `runAndPrint` methods wait indefinitely for process completion (no timeout support)
- AsyncNnShell cancellation signals the process group when the launched process leads it, otherwise the process itself, with `SIGTERM` and a `SIGKILL` fallback after one second. Processes that escape the group are outside that signal target; cancellation bounds the output-drain wait to one second.
- MockShell uses strategy pattern for flexible result handling; copies share recordings, result consumption, and resets
- MockShell `runAndPrint` methods record commands and consume results from the strategy without returning output
- MockShell handles empty arguments correctly (no trailing space)
- Error tests should expect `NSError` for missing executables, `ShellError` for command failures
- Output expectations should account for shell behavior (e.g., echo stripping outer quotes)

## Public API Expectations

- Clear, well-documented public interfaces
- Semantic versioning for breaking changes
- Comprehensive examples in documentation

## Package Testing

- Behavior-driven unit tests (Swift Testing preferred)
- Use `makeSUT` pattern for test organization
- Type-safe assertions (`#expect`, `#require`)
- Poll with a bounded `ProcessProbe` helper for process state instead of sleeping a fixed time

## CI/CD

- GitHub Actions workflow (`ci.yml`) runs `swift build` and `swift test` on pull requests to `main`
- Runs on `macos-26` with the image's default Xcode — no Xcode or Swift version pin, so Swift 6.2+
  is available for raw-identifier test names
- `.nnci/nnci.json` configures the `NnShellKit-Package` scheme for NNCI on `My Mac` (macOS `arm64`)
