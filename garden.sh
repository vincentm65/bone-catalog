#!/usr/bin/env bash
# Weed signals for a catalog garden pass (GARDEN.md): candidates to check, not verdicts.
set -uo pipefail
cd "$(dirname "$0")"

limit=${GARDEN_LIMIT:-30}
bone3=${BONE3_DIR:-$HOME/projects/bone3}
home_checkout=$HOME/projects/bone-catalog
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

git ls-files 'plugins/*.lua' 'tuis/*.lua' > "$tmp/lua"
git ls-files '*.lua' '*.py' '*.md' '*.json' '*.sh' | grep -vx catalog.json > "$tmp/text"
ls plugins tuis > "$tmp/names"
{
  find "$bone3/runtime" "$bone3/crates" "$bone3/docs" -type f \( -name '*.lua' -o -name '*.rs' -o -name '*.md' \) -not -path '*/target/*'
  find "$HOME/.bone" -maxdepth 1 -type f -name '*.lua'
  for d in "$HOME/.bone/plugins"/* "$HOME/.bone/libraries"/*; do
    grep -qxF "$(basename "$d")" "$tmp/names" || find "$d" -type f \( -name '*.lua' -o -name '*.json' \)
  done
  find "$HOME/projects/bone-android-2/app/src/main/assets" "$HOME/projects/bone-android-2/scripts" -type f \( -name '*.lua' -o -name '*.py' \) 2>/dev/null
} > "$tmp/outside"

section() { printf '\n== %s\n' "$1"; }
cap() {
  awk -v n="$limit" 'NR <= n { print "  " $0 }
    END { if (NR > n) printf "  ... %d more (GARDEN_LIMIT=%d shows all)\n", NR - n, NR; if (NR == 0) print "  none" }'
}
members() { xargs -d '\n' cat 2>/dev/null | tr "\"'" '..' | grep -oE '[.:][A-Za-z_][A-Za-z0-9_]*' | cut -c2-; }
{ members < "$tmp/text"; members < "$tmp/outside"; } | sort | uniq -c | awk '{ print $2, $1 }' > "$tmp/members"
once() { awk 'NR == FNR { c[$1] = $2; next } c[$1] <= 1 { $1 = $1; print }' "$tmp/members" -; }

section "Uncommitted work in $home_checkout: hands off these packages"
git -C "$home_checkout" status --porcelain 2>/dev/null | cap

section "Active branches (local and remote, not merged into main): hands off the files they change"
git for-each-ref --format='%(refname:short)' refs/heads refs/remotes | grep -vE '(^|/)(main|HEAD)$|^origin$|^garden-' | while read -r b; do
  git merge-base --is-ancestor "$b" main && continue
  echo "$b ($(git log -1 --format=%cr "$b")): $(git diff --name-only "main...$b" | tr '\n' ' ')"
done | cap

section "Branches merged into main (cleanup is an Ask)"
git for-each-ref --format='%(refname:short)' refs/heads refs/remotes | grep -vE '(^|/)(main|HEAD)$|^origin$|^garden-' | while read -r b; do
  git merge-base --is-ancestor "$b" main && echo "$b ($(git log -1 --format=%cr "$b"))"
done | cap

section "Lua exports never read as .name, :name or a string, in the catalog, bone3, ~/.bone or the phone (name file:line)"
xargs -d '\n' grep -nE '^\s*(function\s+[A-Za-z_][A-Za-z0-9_.]*[.:][A-Za-z_][A-Za-z0-9_]*\s*\(|[A-Za-z_][A-Za-z0-9_]*\.[A-Za-z_][A-Za-z0-9_]*\s*=[^=])' < "$tmp/lua" \
  | sed -E 's/^([^:]+:[0-9]+):\s*(function\s+)?[A-Za-z_][A-Za-z0-9_.]*[.:]([A-Za-z_][A-Za-z0-9_]*).*/\3 \1/' \
  | once | cap

section "Lua locals (functions and values) never used in their own file"
while read -r f; do
  grep -oE '^\s*local\s+(function\s+)?[A-Za-z_][A-Za-z0-9_]*\s*(=|\()' "$f" \
    | sed -E 's/^\s*local\s+(function\s+)?([A-Za-z_][A-Za-z0-9_]*).*/\2/' | sort -u \
    | while read -r name; do
        [ "$name" = _ ] && continue
        [ "$(grep -cw "$name" "$f")" -le 1 ] && echo "$f $name"
      done
done < "$tmp/lua" | cap

section "Package Lua modules nothing requires (plugins/<p>/lua/<module>.lua)"
git ls-files 'plugins/*/lua/*.lua' | while read -r f; do
  m=${f#plugins/*/lua/}; m=${m%.lua}; m=${m%/init}; m=${m//\//.}
  n=$({ xargs -d '\n' grep -lE "[\"'(]$m[\"')]" < "$tmp/text"; xargs -d '\n' grep -lE "[\"'(]$m[\"')]" < "$tmp/outside"; } 2>/dev/null | grep -cvxF "$f")
  [ "$n" -eq 0 ] && echo "$f ($m)"
done | cap

section "TUI library files identical to bone3's built-in of the same path (copy weeds: Ask)"
git ls-files 'tuis/*' | grep -vE '/(manifest\.json|README\.md)$' | while read -r f; do
  rel=${f#tuis/*/}
  [ -f "$bone3/runtime/$rel" ] && cmp -s "$f" "$bone3/runtime/$rel" && echo "$f"
done | cap

section "TUI library files with no built-in of the same path in bone3 (overrides of a module bone dropped, or the library's own)"
git ls-files 'tuis/*' | grep -vE '/(manifest\.json|README\.md)$' | while read -r f; do
  rel=${f#tuis/*/}
  [ -f "$bone3/runtime/$rel" ] || echo "$f"
done | cap

section "Manifest settings whose key no Lua of the catalog names (package key)"
for m in plugins/*/manifest.json; do
  p=$(basename "$(dirname "$m")")
  python3 -c 'import json,sys; [print(s["key"]) for s in json.load(open(sys.argv[1])).get("settings", [])]' "$m" 2>/dev/null \
    | while read -r k; do
        grep -rqE "[\"'.]$k([\"'])" --include='*.lua' plugins tuis || echo "$p $k"
      done
done | cap

section "Package files no other file of the catalog names (assets, data; entry points and docs left out)"
git ls-files 'plugins/*' 'tuis/*' | grep -vE '/(manifest\.json|README\.md|core\.lua|ui\.lua|tui\.lua|gui\.lua)$|\.lua$' | while read -r f; do
  b=$(basename "$f"); stem=${b%.*}
  [ -z "$(xargs -d '\n' grep -lF "$stem" < "$tmp/text" 2>/dev/null | grep -vxF "$f")" ] && echo "$f"
done | cap

section "Debug leftovers and markers"
xargs -d '\n' grep -nE '^\s*print\(|io\.stderr:write|\b(TODO|FIXME|XXX|HACK)\b' < "$tmp/lua" | cap

section "READMEs naming package paths that no longer exist (doc: missing)"
git ls-files 'README.md' 'plugins/*/README.md' 'tuis/*/README.md' | while read -r f; do
  dir=$(dirname "$f")
  miss=$(grep -oE '`[A-Za-z0-9_./-]+\.(lua|py|json|md|sh)`' "$f" | tr -d '`' | sort -u \
    | while read -r p; do [ -e "$dir/$p" ] || [ -e "$p" ] || compgen -G "$dir/*/$p" > /dev/null || compgen -G "$dir/lua/*/$p" > /dev/null || echo "$p"; done)
  [ -n "$miss" ] && echo "$f: $(echo "$miss" | tr '\n' ' ')"
done | cap

section "Tests naming packages the catalog no longer has, and packages no test names"
for t in $(git ls-files 'tests/*'); do
  grep -oE '(plugins|tuis)/[a-z_-]+' "$t" | sort -u | while read -r p; do [ -d "$p" ] || echo "$t: $p"; done
done | cap
for p in $(git ls-files 'plugins/*' 'tuis/*' | cut -d/ -f1-2 | sort -u); do
  n=${p#*/}
  grep -rqE "[\"'/]$n[\"'/]|^$n(_|\$)" tests 2>/dev/null || ls tests | grep -q "^${n//-/_}_" || echo "no test: $p"
done | cap

section "Tests the README does not list"
for t in $(git ls-files 'tests/*'); do grep -qF "$t" README.md || echo "$t"; done | cap

section "Largest files (over 1200 lines)"
xargs -d '\n' wc -l < "$tmp/lua" | awk '$2 != "total" && $1 > 1200' | sort -rn | cap

section "Root entries git does not track"
for e in $(ls -A); do
  case "$e" in .git) continue ;; esac
  [ -n "$(git ls-files -- "$e" | head -1)" ] && continue
  if [ -d "$e" ] && [ -z "$(ls -A "$e")" ]; then echo "$e (empty)";
  elif git check-ignore -q "$e"; then echo "$e (ignored)"; else echo "$e (untracked)"; fi
done | cap
