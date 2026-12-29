# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

"ClaudeCollection" is a native macOS SwiftUI app that finds the projects nested at any depth under one or more chosen root folders, shows their past Claude Code chats, and starts or resumes chats inside the app, in Terminal or in iTerm. It requires Apple Silicon, macOS 26+, and Xcode or the Command Line Tools.

It is a Swift package (`Package.swift`) with one dependency, SwiftTerm, pinned to an exact version. There is no Xcode project or linter.

## Commands

```sh
swift build     # fastest check, no side effects
swift test      # only at the end of a feature, see Testing; never runs Claude; one suite: swift test --filter LiveChatTests
CLAUDE_LIVE_TESTS=1 swift test --filter LiveClaudeTests   # talks to the real Claude: uses the subscription

./scripts/dev.sh        # watch loop: rebuilds and relaunches on every save, until Ctrl+C
./scripts/build.sh      # release build, installed in /Applications
./scripts/make_dmg.sh   # creates dist/ClaudeCollection-<version>-arm64.dmg (version comes from Info.plist)
```

- `build.sh` quits the running app and replaces the installed copy. Use `swift build` or `dev.sh` to verify a change without touching it.
- `dev.sh` never exits on its own, so run it in the background. It builds a separate app in `.dev/` with bundle ID `local.claudeprojects.dev`, so its settings are separate from the installed app's. It also defines `DEBUG`.
- `scripts/make_icon.swift` only writes `AppIcon.iconset/`; converting it to `AppIcon.icns` is a separate `iconutil` step. Run it from the repo root.
- `.github/workflows/release.yml` builds the DMG on pull requests and pushes to `main`; each push to `main` also publishes a release tagged `v<version>-build.<run number>`. It also runs `windows.yml` and adds the Windows files to the same release, only if the repository variable `WINDOWS_RELEASE` is `true`; no Mac job may depend on a Windows one. Installed apps are offered it only if `CFBundleShortVersionString` in `Info.plist` went up; keep it `X.Y.Z`.

## Architecture

`Sources/App.swift` holds everything except the models and the scan of projects and chats (`Sources/Projects/`), the settings (`Sources/SettingsView.swift`), the file browser (`Sources/Files.swift`), the chats inside the app (`Sources/Chat/`), the subscription limits (`Sources/Limits/`), the Git view (`Sources/Git/`) and the updater (`Sources/Updates.swift`).

- **Two editions**: the logic is shared with the Windows edition, see `specs/003-windows-port`. Keep the two editions equal in features and look, each in the design language of its system: a visible change to one goes to the other too, and wanted differences are listed in `README.md`. Where they diverge otherwise, the Mac is the reference; the `confronta-edizioni` skill finds the differences. A hook in `.claude/settings.json` asks for it when a turn ends with interface files changed. Projects and chats inside WSL are postponed. `Package.swift` describes either the Mac app or, with `COLLECTION_ENGINE=1` or outside macOS, the *engine*: the same logic without interface, driven by JSON lines (`contracts/engine.md`). Files listed there must not import SwiftUI, AppKit or Combine: put views in a separate file. What differs between systems goes in `Sources/Platform/`, what only the engine needs in `Sources/Engine/`. Check both with `swift build` and `COLLECTION_ENGINE=1 swift build --scratch-path .build-engine`.
- **Windows app** (`Windows/App/`): C# and WinUI 3, without XAML files. It shows the state it receives and sends back choices; rules stay in Swift. `ProjectHeader` stays above the three views (`ChatPage` or `ChatList`, `FilesPage`, `GitPage`), as on the Mac. Icons come from Segoe Fluent Icons through `Icons` in `Ui.cs`; `Icons.For` translates the SF Symbols named by the engine. Messages are drawn by one web page (`Web/`) that has no network and cannot approve anything: consent is given only on native controls (`RequestPanel`). Every page is opened with `WebPages.Open`, which blocks network and navigation; Mermaid runs in a hidden page of its own (`DiagramRenderer`) and its SVG is shown only as a picture. Pictures on the internet are downloaded by the app (`RemotePictures`), never by the page, after a native question that shows the whole address. `MessagePage` hosts that page for chats and for agents (`AgentDetail`); HTML written by Claude runs in a sandboxed frame at `https://preview.local`, an origin of its own (`HtmlPreview`). What the limits show is computed in `LimitRow` and `WeekLines`, shared with the Mac. The embedded terminal is `PseudoConsole` (ConPTY) plus `TerminalView` (xterm.js in `Web/lib`); the environment it receives may hold secrets, never log it. Closing the window only hides it: the app goes on in the notification area (`Shell/TrayIcon`) until `MainWindow.Quit`. Web pages cannot let the Mica backdrop through: what is beside the sidebar is the solid `Ui.Surface`, repeated in `conversation.css` and in `terminal.css` and `terminal.js`; what floats over content needs a solid colour too. Colours taken by name go through `Ui.Themed`, or they stay those of the old theme. `.github/workflows/windows.yml` builds it, and `Windows/SmokeTest/run.ps1` opens it there with a fake Claude and saves screenshots.
- **State**: `Store` is a single `@MainActor` `ObservableObject`, created in `ClaudeCollectionApp` and shared through `environmentObject` by the main window, Settings and the menu bar extra. Preferences are persisted with `@AppStorage`; lists of paths (favorites, collapsed folders, root folders) are newline-separated strings. The roots are stored under the key `rootPath`, which used to hold a single path.
- **Refresh**: there is no file watching. `Store.reload()` rescans the root folders and lists the chat files, without reading them, in a detached task (cancelling the previous one), on launch, whenever the app becomes active, and on ⌘R. `FileBrowser` reloads itself on activation too.
- **Finding projects**: `ProjectScanner` descends from each root and stops at each folder containing a marker (`CLAUDE.md`, `AGENTS.md`, `README.md`, `.git`, `.claude` or a build manifest; the full list is in `markers`). A root's own markers don't stop it. Every folder above a project, root included, is a `Project` too, with `isContainer` set, so chats can be opened on it for work across projects. A folder with only existing chats is listed, but the search continues inside it. Other folders are not shown, which is why `Store.createProject` writes a `CLAUDE.md`. Keep the definition in `README.md` in sync with `markers`.
- **Sidebar**: `SidebarNode.tree` rebuilds the levels from each project's `root` and `location`, and `SidebarNode.visible` flattens them into indented rows. Favorites are a flat list above the tree and are left out of it; a favorite container stays in the tree only as a level. With `flatSidebar` there is no tree, and containers without chats are hidden (`showsInFlatLists`, also used by the menu bar).
- **Reading chats**: `SessionScanner` reads Claude Code's own files at `~/.claude/projects/<encoded-path>/<session-id>.jsonl`, where every character of the project path other than ASCII letters and digits becomes `-`. These files can be huge, so it reads only the last 512 KB for title and last prompt, then falls back to the first 256 KB for the first real user message. Files that yield neither are skipped. Reading every chat takes seconds, so `Store.loadChats()` reads only those of the selected project, when it is selected and after each reload. `Project.chats` holds the listed files (date, count), `Store.sessions` the chats read so far. `chatMeta` remembers in memory what was read until a file's date or size changes. Until a project is opened its count may include files that are not chats, and the menu bar shows its chats by date instead of title.
- **Launching chats**: every chat action (window, menus, menu bar, new project sheet) goes through `Store.launch`, which asks for the destination the first time (`terminal` preference empty), then calls `openInApp` or `Launcher.open`. The latter builds a shell command and runs it in Terminal or iTerm via AppleScript. Values are quoted for the shell with `shellQuote`, then the whole command for AppleScript with `asQuote`. The user's "Opzioni extra" flags are deliberately appended unquoted there; for chats in the app `ExtraOptions` splits them and rejects those that would break the chat. Resume by id, never with `--continue`: it skips chats started inside the app.
- **Chats in the app** (`Sources/Chat/`): `ChatManager` owns the open chats, at most one per session id, because Claude Code accepts two processes on the same conversation without complaint. `LiveChat` is the state of one chat and drives either a `claude -p` process with stream-json on stdin and stdout (`ClaudeProcess`) or Claude Code's own interface in SwiftTerm (`ClaudeTerminal`), never both: it waits for one to exit before starting the other. Only `ClaudeProtocol.swift` knows the message format, which is partly undocumented; see `specs/001-in-app-chat/contracts/claude-stream.md`. `ChatBackend` is what the tests replace. Idle hidden chats lose their process after 30 minutes and get it back with the next message (`idleMinutes` in the defaults of a debug build shortens it).
- **Message queue**: a message written while Claude works goes to Claude Code at once, with an id, and stays in `LiveChat.queue` until `messageTaken` says it was read, often in the middle of the answer. If the version does not report it (`takesQueue`), messages leave one per turn. "Invia subito" is `ClaudeCommand.sendNow`. After an interruption they wait for the user: interrupt and close with `.stop`, never `.interrupt`, or Claude Code starts answering the next one.
- **Default consent mode**: `ConfiguredMode.read` is nil if the user configured none, and the chat then starts with `--permission-mode auto`. If Claude starts in another mode, that one is kept without a warning.
- **Diffs**: `FileDiff` computes the proposed change from the file on disk before consent, and reads the applied one from the patch Claude Code attaches to the result, also in saved chats. It never uses git. Above 5,000 lines it aligns on unique lines instead of a full comparison.
- **Composer**: `Composer` shares ↑/↓, Enter, Tab and Esc between the "/" list (`SlashCommands`) and the sent messages (`PromptHistory`); arrows move the cursor unless it is on the first or last visible row. The command list comes from Claude Code for each chat, never hardcode it.
- **Suggested message**: the placeholder of the empty composer is `LiveChat.suggestion`, sent by Claude Code after some turns because `initialize` asks for `promptSuggestions`; Tab or → inserts it. Claude Code decides when to skip it and respects the user's `promptSuggestionEnabled`: never generate one in the app.
- **Model picker**: the list comes from Claude Code (`models` in the answer to `initialize`), never hardcode it; the last one is kept in the defaults for chats whose process has not started. The model in use is the one reported with the context.
- **Agents**: `AgentStrip` shows the agents above the composer; a chip, or the action in the conversation, opens `AgentDetail`. The action that launches an agent in the background succeeds at once, so use `ToolCall.shownOutcome`, which follows the `task_*` messages. The agent's conversation is read from `<session-id>/subagents/`, both live and in saved chats. Running agents keep a chat busy, because they die with its process.
- **Commands in the background**: they follow the same path as agents (`AgentRun`, `LiveChat.backgroundTasks`, the strip, a busy chat). What marks them is `details.backgroundTaskID` in the result, not `task_started`, which commands in the foreground send too. `ShellDetail` reads the output from Claude Code's temporary file and stops the command with `stop_task`, which is undocumented.
- **Attachments**: a file is linked, not uploaded: `MessageAttachments` appends `@"/path"` references to the message text and splits them off again wherever a message or title is shown, so saved chats need no extra data. Only pasted images are copied, to `Application Support/<bundle id>/Allegati`, and never deleted.
- **Rich content**: `ToolDetails` holds what a result carries besides its text (pictures, shared files, sources, answers, code read); `ClaudeProtocol.toolDetails` fills it, live and in saved chats. Pictures arrive as base64: `ImageStore` writes them to the caches folder, emptied at launch, and the items keep only the URL. `MathText` takes formulas out before Markdown is parsed and leaves private-use characters in their place.
- **Long text**: show it with `TextPanel` (`DetailText`, `NumberedCodeView`): 12 lines, then all on request, so that nothing traps the scrolling of the conversation. Consent requests pass `maxHeight` instead, to hide nothing. Only the latest list of things to do is open (`latestChecklistID`).
- **Drawing with web libraries**: `WebRenderer` draws formulas, Mermaid and SVG in one hidden web view and returns PDF images; never put web views in the conversation for them. `Resources/web` is copied into the bundle by `dev.sh`, `build.sh` and `make_dmg.sh`, not by SwiftPM. `HTMLPreview` runs HTML written by Claude, so it must stay without network and file access (CSP plus blocked navigation). Remote images in answers load only after a click, because their address can carry data out.
- **Clawd** (`specs/005-clawd`): the figure over the message box. `ClawdDirector` (shared) turns the state of a chat into what he acts out; `Resources/web/clawd/clawd.js` draws it as coloured rectangles, in JavaScriptCore on the Mac and in the page of the messages on Windows. That file is generated by `scripts/make_clawd.sh` from a fixed commit of busy-clawd: change `scripts/clawd/`, never the output. It gets the kind of activity, never what the user or Claude write. Outfits are opaque JSON text that only it reads.
- **Limits**: `LimitStore` takes readings from running chats and from `get_usage`, sent to a ready chat or to a short `claude` process in an empty folder, only in the foreground and at most every 5 minutes (longer after a refusal). `Forecast` is pure calculation. `get_usage` and `get_context_usage` are undocumented: see `specs/002-chat-parity/contracts/claude-stream.md`.
- **Trust**: `claude -p` skips Claude Code's folder trust question, so the app asks it itself (`FolderTrust`). It reads `~/.claude.json` but never writes it.
- **Finding `claude`**: `ClaudeLocator` runs the login shell once to get the user's `PATH` and environment, for chats in the app. It runs in the background at each launch; until it answers, chats use the previous answer, kept by `InstallationCache` in `Application Support/<bundle id>/shell-environment.json` (mode 600: it may hold secrets). `Launcher.claudeBinary`, for external terminals, checks a fixed list of paths before falling back to `claude`.
- **File browser**: `FileNode` loads and caches children the first time a folder is expanded, so mutations must be followed by `reload()`, which rebuilds the tree. Disk operations live in `FileOps`, which picks a free name instead of overwriting on copy and move, and deletes to the Trash.
- **Git view** (`Sources/Git/`): it only reads, except for `GitCommand.transfer`, the push and fast-forward pull started by a click on the bar, which run as in the user's terminal. Only `GitCommand` runs Git and only `GitParser` knows its formats; see `specs/004-git-view/contracts/git-commands.md`. A repository can name programs that Git starts even during `status` or `diff` (filters, `fsmonitor`, external diffs), so every other command goes through `GitCommand.open`, which empties the filters defined by the repository and forbids the network and optional locks: never run Git any other way. `GitStore` belongs to `Store`, which refreshes it with `reload()` and at the end of a chat's turn. The changes not in a commit yet are the first step of the graph (`GitStore.uncommitted`), not a separate screen. Its list may hold 10,000 rows: each row must be one stack, with any `if` inside it, or SwiftUI builds them all and the app stops for seconds. The history is read in pages from fixed commit ids, not branch names, and `GraphState` continues the graph from one page to the next. Diffs reuse `FileDiff` and `DiffView`.
- **Updates**: `Updater` checks the latest GitHub release at launch and every 15 minutes, without authentication, so it finds nothing while the repository is private. These checks fail silently; `checkNow()` (app menu and Settings) always reports the outcome. Installing downloads the `-arm64.dmg` asset, then runs a temporary copy of the bundled `scripts/update-mac.sh`, which waits for the app to quit, swaps the bundle and reopens it. Debug builds only open the releases page. The system is ported from `mtg-proxy-builder`.
- **Updates on Windows** (`Windows/App/Updates/`): `Updater` uses Velopack; `scripts/pack-windows.ps1` makes the installer, and its `vpk` must have the same version as the `Velopack` package. The package id `ClaudeCollectionApp` must never change, nor become `ClaudeCollection`: uninstalling empties `%LocalAppData%\<id>`, and `ClaudeCollection` there holds the app's data. `VelopackApp.Run` stays the first thing in `Main`, without updating at startup. `Windows/SmokeTest/install.ps1` tries install, update and removal on GitHub.

## Implementation

Carry out implementations by orchestrating Haiku subagents (`Agent` tool with `model: "haiku"`). This is a standing request from the user: do not ask for confirmation before spawning them.

- Decide yourself how many to use, based on complexity, number of tasks, dependencies and files involved. A change of a few lines needs none.
- The main session plans, splits the work, reviews every diff and integrates it. Keep design decisions and the delicate parts (protocol, concurrency, saved data) there.
- Subagents start without context: give each one the goal, the files to touch, the relevant rules from this file and how to tell it is done.
- Run independent tasks in parallel, but never two agents on the same file; dependent tasks go in sequence.
- Subagents do not run builds or tests. The main session runs `swift build` after integrating, and the tests as described in Testing.
- If a subagent gets a task wrong twice, finish it in the main session.

## Testing

Tests exist to catch regressions, not to drive the implementation. These rules override the test-first and per-phase validation steps of the `speckit-*` skills and templates, and any task in a `tasks.md` that asks for them.

**What to test**

- One test checks one behavior, and its name states the rule it protects. Several `#expect` are fine if they describe the same rule.
- Write a test only if you can name a plausible bug it would catch. Good candidates break silently: protocol, state transitions, concurrency, saved data, quoting, the user's files.
- Check each rule once, at the lowest level where it exists. A test at a higher level does not check it again.
- Do not test SwiftUI layout, fixed texts, constants or system functions.
- Before adding a test, look for one that already covers the rule and update that instead.
- A fixed bug gets a test only if no existing test should have caught it.

**When to run them**

- During the implementation, check only that the code compiles (`swift build`). Exception: a single targeted test (`swift test --filter <name>`) for logic that is hard to verify by reading, such as parsers or concurrency.
- Write the other tests and run the full suite once at the end of the whole feature, not after each task, phase or user story.
- If something fails, fix it and rerun only the failed tests, then run the full suite one last time.
- Fix or remove an unstable test; never rerun it until it passes.
- `LiveClaudeTests` uses the user's Claude subscription: run it only when the user asks.
- CI runs `swift test` on every pull request and push to `main`.

## Conventions

- UI text, README, script output and specs are in Italian. UI strings are hardcoded, with no localization files.
- Define every new feature for Mac and Windows together: one spec, plan and task list covering both, with the rules in the shared Swift code and the interface built in each app. It is done only when both editions have it. If one system cannot support it, or the user wants it on one only, say so before starting and list the difference in `README.md`.
- Never invent or draw icons. Use SF Symbols, or existing human-made icons found online.
- Never create, switch, rename or delete a branch unless the user explicitly asks for it: work on the branch that is checked out. This also applies to subagents, to the `speckit-*` skills and to worktrees. If a task seems to need another branch, say so and wait.
- Contributions go through a branch and a pull request, but the user decides when to open them.
- Always raise `CFBundleShortVersionString` in `Info.plist` before pushing, or installed apps are not offered the update: last number for fixes and small changes, middle one for new features. Once per push, not per commit; if the version is already higher than the latest release on GitHub, leave it.

## Warnings for non-programmers

Some people working on this project do not program. When one of the situations below comes up, say so in the chat, even if it seems obvious: one to three plain sentences, in the user's language, with what is happening, what it means in practice and what to do. Explain any technical term you cannot avoid. Warn before the action when it is risky, and only when it is relevant: no generic reminders, and do not repeat a warning already given in the same chat unless the risk is new.

- **Not saved or not shared**: changes that are not committed exist only on this Mac; commits that are not pushed are not visible to the others.
- **Wrong or stale starting point**: the current branch is not the one the request seems to be about, or it is behind GitHub, so the work would start from an old version.
- **Effects on others**: a push to `main` reaches everyone and, if the build succeeds, publishes a release. Installed apps are offered it only if the version in `Info.plist` went up.
- **Cannot be undone**: deleting files, discarding changes, force pushing or rewriting history. Say exactly what would be lost and wait for a yes.
- **Not really verified**: "it compiles" does not mean "it works". Say what was checked, what was not, and what to try by hand in the app, step by step.
- **Red checks**: a failed build or test on GitHub is a problem to solve, not a detail. Say whether this change caused it or it was there before, and advise against merging until it is clear.
- **Old app still running**: a change to the code does not show up in the installed app until it is rebuilt and reopened. Say which command to run.
- **Secrets**: passwords, tokens and keys must not go in the code, in commits or in the chat. One that was pushed must be replaced, because deleting it leaves it in the history.
- **Costs**: an action uses the Claude subscription or a paid service, such as `LiveClaudeTests`.
- **Request bigger than it looks**: a "small change" that touches saved data, many files or existing behavior. Say so before starting and propose a smaller first step.

## Specs

Features are specified with Spec Kit (`speckit-*` skills in `.claude/skills/`). `.specify/feature.json` points to the active feature directory under `specs/`. `specs/001-in-app-chat` covers chatting with Claude inside the app instead of in an external terminal; read its `spec.md` before changing how chats are launched or listed. `specs/002-chat-parity` covers diffs, limits, context, code colours, the "/" list and message recall; dictation is postponed (Claude Code refuses it to other apps) and remote control is not built yet. `specs/004-git-view` covers the Git view. `.specify/memory/constitution.md` is still the unfilled template, so it defines no project rules yet.
