---
name: "confronta-edizioni"
description: "Confronta il codice dell'app Mac (SwiftUI) e di quella Windows (WinUI 3) e riporta le differenze di funzionalità e di UI/UX, con il Mac come riferimento; poi propone di adeguare Windows. Da usare quando l'utente chiede le differenze tra Mac e Windows, se le due edizioni sono allineate o in parità, o che cosa manca su Windows."
argument-hint: "[area o funzione, es. \"limiti\"; vuoto = tutto]"
user-invocable: true
disable-model-invocation: false
---

# Compare the Mac and Windows editions

Requested scope: `$ARGUMENTS` (empty means every area).

Both interfaces are written by hand, so they drift apart. Find where, report it in the chat in Italian, then offer to bring Windows in line. Until the user chooses what to fix, change no file.

## The Mac decides

- Where the editions diverge, what the Mac does is right and Windows is adapted. Do not ask the user which of the two to follow.
- This covers features, behavior, texts, order and position of controls, and default values. Windows gets the same result with its own native controls: copy what the user can do and understand, not the look of macOS.
- Something that exists **only on Windows** is a divergence too. Propose removing it or reducing it to what the Mac does; never propose adding it to the Mac on your own initiative. Before removing a feature, say what would be lost and wait for a yes.
- Exempt: the wanted differences listed in `README.md`, and what Windows cannot do.
- If the Mac side is plainly a bug, do not copy it to Windows: report it separately and let the user decide.

## Autorun

A hook (`.claude/hooks/confronta-edizioni.sh`) asks for this skill when a turn ends with interface files changed since the last check, and lists them. Then:

- **Skip it**, saying why in one line, if the changes come from a pull, a branch switch or someone else's edits, if they cannot be seen or felt by the user (comments, renames, refactoring), or if they only apply fixes from a report of this conversation.
- **Wait** if the work is not finished, for example because a question to the user or a subagent is pending: run it once, at the end of the work, on everything that changed.
- **Otherwise** compare only what changed with its counterpart in the other edition, not the whole area. Do it yourself, without subagents, unless the changes span more than three areas.
- Report only the differences that the changes introduced or left open, in the format below but without empty sections. If there are none, one line is enough.
- The Mac still decides: a change made only on Windows is a divergence, unless the user asked for it on Windows alone.

## 1. Prepare

1. Read the wanted differences: "Differenze su Windows" in `README.md`, the rules in `CLAUDE.md`, and what the specs exclude or postpone (search `specs/` for `WSL`, `rimandat`, `solo su Mac`, `solo su Windows`).
2. Record the commit (`git log -1 --oneline`), the uncommitted changes (`git status --short`) and whether the branch is behind its upstream as last fetched (`git status -sb`). Warn the user if it is behind.
3. Choose the areas from the map. For a function that spans several, take only the relevant files of each.

## 2. Map of the areas

| Area | Mac (`Sources/`) | Windows (`Windows/App/`) |
|---|---|---|
| Window, projects, menus, shortcuts | `App`, `EmptySpaceMenu` | `Views/`: `MainWindow`, `Sidebar`, `ProjectHeader`, `NewProjectDialog`, `WelcomePage`, `Dialogs`; `Shell/`: `Shortcuts`, `TrayIcon`, `CodeEditor`; `Model/Store` |
| Settings, launching, notifications, updates | `SettingsView`, `Updates`, `Chat/Notifier`, `Launcher` in `App` | `Views/`: `SettingsDialog`, `UpdateNotice`; `Model/Preferences`, `Updates/Updater`, `Shell/Notifications`, `Terminal/ExternalTerminal` |
| Chats: list, open chats, consent, terminal | `Chat/`: `ChatView`, `ChatListPanel`, `OpenChatsPanel`, `ChatCommands`, `RequestViews`, `EmbeddedTerminal` | `Views/`: `ChatPage`, `ChatList`, `OpenChatsPanel`, `RequestPanel`, `TerminalView`; `Terminal/PseudoConsole`, `Web/terminal.*` |
| Message box, attachments, Clawd | `Chat/`: `Composer`, `SlashCommands`, `Attachments`, `ClawdView`, `ClawdWardrobeView`, `ClawdScript` | `Views/`: `Composer`, `Attachments`, `ClawdWardrobe`; `Web/clawd.js` |
| Conversation, agents, background commands | `Chat/`: `MessageViews`, `Markdown`, `MathText`, `Highlighter`, `ToolResultViews`, `WebRenderer`, `AgentViews`, `ShellViews`, `AnsiText`, `ChatLinks` | `Views/`: `ConversationView`, `MessagePage`, `MarkdownBlock`, `DiagramRenderer`, `RemotePictures`, `AgentDetail`, `ShellDetail`, `AnsiText`; `Web/conversation.*`, `Web/rich.js`, `Web/diagram.*` |
| Files | `Files` | `Views/`: `FilesPage`, `FileIcons`; `Model/RecycleBin` |
| Git and diffs | `Git/GitView`, `Chat/DiffView` | `Views/`: `GitPage`, `DiffList`; `Model/GitState`; `Web/conversation.js` for diffs in chats |
| Limits | `Limits/LimitsView` | `Views/`: `LimitsPanel`, `LimitsDetail`, `ActiveHours` |

- The map ages. List the real files with Glob and assign each interface file missing from it to an area. If the map is out of date, say so at the end.
- Files compiled into the engine (the lists in `Package.swift`) are the same code on both systems, so do not compare them. Read them only to learn what a view receives, and look for `#if` branches, which can differ.
- `Sources/Engine/` shows what Windows can receive. An engine method or field that no Windows file uses hints at a missing feature.

## 3. Compare

With one area, or a narrower scope, compare it yourself. With more, launch one subagent per area, all in the same message, with `subagent_type: "Explore"` and `model: "sonnet"`. The user has approved these subagents for this skill.

Subagents start without context. Give each one:

- its files on both sides, with the instruction to read them whole, not in excerpts;
- the rule that the Mac is the reference, the wanted differences, and "What is not a difference" below;
- the checklist and the format of the findings;
- the limits: read only, no builds, no tests, no changes.

**Checklist**, checked in both directions, Mac to Windows and Windows to Mac:

- *Features*: actions, items of every menu and context menu, shortcuts, drag and drop, multiple selection, settings and their default values, numeric limits, what is remembered between launches, what updates on its own and when.
- *UI/UX*: position and order of controls, texts, icons, confirmations, empty, loading and error states, focus and keyboard, tooltips, accessibility labels, light and dark theme.

**Each finding**: what the user sees on the Mac, what they see on Windows, `file:line` on both sides, features or UI/UX. If one side lacks something, also the searches that support it.

**What is not a difference**: equivalent native controls; ⌘ against Ctrl; Finder against Esplora file; the menu bar against the notification area; code organized differently. It is one if it changes what the user can do, find or understand.

## 4. Verify

Subagents make mistakes, so check every finding yourself before reporting it:

1. Open the cited lines on both sides.
2. Before writing that something is missing, search the whole other edition: it may be in another area, in the engine, in `Web/`, or under another name or Italian text.
3. Drop what does not hold and merge duplicates.
4. Mark "da provare nell'app" what the code alone cannot settle, such as sizes, animations and focus.

## 5. Report

In the chat only, in Italian, understandable by someone who does not program: describe what the user sees, and keep code names in the references.

1. **Riassunto**: how many differences, the most important ones, commit and areas analyzed, uncommitted changes if any.
2. **Funzionalità**: table, numbered `F1`, `F2`…
3. **UI/UX**: table, numbered `U1`, `U2`…
4. **Possibili errori del Mac**: only if there are any.
5. **Differenze volute da rivedere**: only entries of `README.md` that no longer match the code, and differences that look deliberate but are not listed there.
6. **Limiti dell'analisi**: areas skipped, what to try by hand and how. State that the code was read and the apps were not opened.

Columns: number, area, Mac, Windows, importance, what to change on Windows, references. Write "solo su Windows" in the row where it applies. Sort by importance:

- **alta**: something cannot be done, or data is at risk;
- **media**: it can be done, but in a worse or different way;
- **bassa**: a detail.

Leave out empty sections. If there are no differences, say so and stop: do not fill the report with trifles.

## 6. Propose the fixes

Ask which numbers to fix, recommending where to start, and wait for the answer. For each one the user may instead declare the difference wanted: then add it to "Differenze su Windows" in `README.md`.

- Adapt Windows to the Mac. Do not touch the Mac interface unless the user explicitly asks.
- Follow `CLAUDE.md` for the implementation, the tests, the branches and the warnings. If a rule is missing from the shared Swift code, put it there, not in C#.
- If a fix is really a new feature or touches many files, say so and propose a spec first.
- Say what could not be verified on this system: the Windows interface builds only on a PC, the Mac one only on a Mac.
