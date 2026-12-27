#!/bin/sh
# Autorun of the confronta-edizioni skill, called by the hooks in .claude/settings.json.
#   start: remembers how the interface files are when the session begins
#   stop:  if they have changed since, asks Claude to compare the two editions, once per set of changes
# It works on files, not on tool calls, so it also sees what subagents and scripts change. Never blocks on its own errors.

mode=$1
input=$(cat)
cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0
session=$(printf '%s' "$input" | tr -d '\n' | sed -n 's/.*"session_id"[[:space:]]*:[[:space:]]*"\([A-Za-z0-9_-]*\)".*/\1/p')
[ -n "$session" ] || exit 0
folder=$(git rev-parse --git-path confronta-edizioni 2>/dev/null) || exit 0
mkdir -p "$folder" 2>/dev/null || exit 0
known="$folder/$session"

# "hash path" of each interface file. Logic shared with the engine is left out: it is the same code on both systems.
interface_files() {
    paths=$({
        git grep --untracked -lE '^(@preconcurrency )?import (SwiftUI|AppKit|Cocoa|WebKit|SwiftTerm|UserNotifications|QuickLook|QuickLookUI|JavaScriptCore)' -- 'Sources/*.swift'
        echo Sources/Chat/MathText.swift # Mac only, but imports no interface framework
        git ls-files -co --exclude-standard -- 'Windows/App/*.cs' 'Windows/App/Web/*' |
            grep -v -e '^Windows/App/Web/lib/' -e '^Windows/App/Engines/'
    } | sort -u | while IFS= read -r path; do [ -f "$path" ] && printf '%s\n' "$path"; done)
    [ -n "$paths" ] || return 1
    hashes=$(printf '%s\n' "$paths" | git hash-object --stdin-paths) || return 1
    printf '%s\n' "$hashes" > "$known.hashes"
    printf '%s\n' "$paths" | paste -d ' ' "$known.hashes" -
    rm -f "$known.hashes"
}

if [ "$mode" = start ]; then
    find "$folder" -type f -mtime +30 -exec rm -f {} + 2>/dev/null
    # Also called on resume and after a compaction: what is already known stays.
    [ -f "$known" ] && exit 0
fi

# Claude is already going on because of a hook: what changes now is seen at the end of the next turn.
printf '%s' "$input" | grep -q '"stop_hook_active"[[:space:]]*:[[:space:]]*true' && exit 0

now=$(interface_files 2>/dev/null) || exit 0
if [ ! -f "$known" ]; then
    printf '%s\n' "$now" > "$known"
    exit 0
fi
changed=$(printf '%s\n' "$now" | awk '
    { hash = $1; path = substr($0, length($1) + 2) }
    FILENAME != "-" { old[path] = hash; next }
    { if (old[path] != hash) print path; seen[path] = 1 }
    END { for (path in old) if (!(path in seen)) print path " (eliminato)" }
' "$known" - | sort)
[ -n "$changed" ] || exit 0
printf '%s\n' "$now" > "$known"

list=$(printf '%s\n' "$changed" | sed 's/[\\"]/\\&/g' | paste -s -d ',' - | sed 's/,/, /g')
printf '{"decision": "block", "reason": "%s"}\n' "Autorun di confronta-edizioni: file dell'interfaccia cambiati dall'ultimo controllo: $list. Esegui la skill confronta-edizioni solo su ciò che è cambiato, seguendo la sua sezione Autorun."
