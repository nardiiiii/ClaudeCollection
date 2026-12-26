#!/bin/sh
pid="$1"; app="$2"; dmg="$3"; work="$(dirname "$dmg")"; mnt="$work/mnt"
exec >"$work.log" 2>&1
i=0
while kill -0 "$pid" 2>/dev/null; do
  i=$((i + 1))
  if [ "$i" -gt 300 ]; then exit 1; fi
  sleep 0.2
done
mkdir -p "$mnt"
# The device of the disk image, if it is attached. The system may list /var as /private/var.
device() {
  hdiutil info | awk -v dmg="$dmg" '
    /^image-path/ { path = substr($0, index($0, ": ") + 2); found = (path == dmg || path == "/private" dmg) }
    found && /^\/dev\/disk/ { print $1; exit }'
}
# Now and then hdiutil fails with "Resource temporarily unavailable" and leaves the image attached
# but not mounted. Every further attempt then fails too, unless the image is detached first.
attach() {
  for wait in 1 2 3 0; do
    hdiutil attach "$dmg" -nobrowse -readonly -noverify -mountpoint "$mnt" && return 0
    stale="$(device)"
    if [ -n "$stale" ]; then hdiutil detach "$stale" -force; fi
    sleep "$wait"
  done
  return 1
}
if attach; then
  src="$(find "$mnt" -maxdepth 1 -name '*.app' | head -n 1)"
  new="$app.new"; old="$app.old"
  rm -rf "$new" "$old"
  if [ -n "$src" ] && ditto "$src" "$new"; then
    xattr -dr com.apple.quarantine "$new" 2>/dev/null
    if mv "$app" "$old"; then
      if mv "$new" "$app"; then rm -rf "$old"; else mv "$old" "$app"; fi
    fi
  fi
  rm -rf "$new"
  hdiutil detach "$mnt" -quiet || hdiutil detach "$mnt" -force -quiet
fi
rm -rf "$work"
open "$app"
