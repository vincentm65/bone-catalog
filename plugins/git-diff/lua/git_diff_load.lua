return [==[
top=$(git rev-parse --show-toplevel) || exit $?
cd "$top" || exit $?
printf 'root %s\n' "$top"
branch=$(git symbolic-ref --short -q HEAD) || branch="detached at $(git rev-parse --short HEAD)"
printf 'branch %s\n' "$branch"
name=${NAME:-$branch} ref=${REF:-HEAD}
main=$(git symbolic-ref --short -q refs/remotes/origin/HEAD)
full() { case $1 in origin/*) echo "refs/remotes/$1" ;; *) echo "refs/heads/$1" ;; esac; }
if [ "$KIND" = since ] || [ "$KIND" = log ]; then
  split= least= base=
  for other in "$main" "${main#origin/}" origin/main main origin/master master; do
    if [ -z "$other" ] || [ "$other" = "$name" ]; then continue; fi
    from=$(git merge-base "$ref" "$(full "$other")" 2>/dev/null) || continue
    count=$(git rev-list --count "$from..$ref") || exit $?
    if [ -z "$split" ] || [ "$count" -lt "$least" ]; then split=$from least=$count base=$other; fi
  done
  if [ -n "$split" ]; then printf 'base %s\ncount %s\n' "$base" "$least"; fi
fi
if [ "$KIND" = log ]; then
  git rev-parse --verify -q "$ref^{commit}" >/dev/null || exit 0
  if [ -z "$REF" ]; then printf 'edits %s\n' "$(git status --porcelain -uall | wc -l)"; fi
  show='%x09%H%x09%h%x09%ct%x09%an%x09%s'
  if [ -n "$split" ]; then git --no-pager log --no-color -n 300 --format="new$show" "$split..$ref" -- || exit $?; fi
  git --no-pager log --no-color -n 200 --format="old$show" "${split:-$ref}" --
  exit $?
fi
if [ "$KIND" = branches ]; then
  base=
  for other in "${main#origin/}" main master "$main" origin/main origin/master; do
    if [ -n "$other" ] && git rev-parse --verify -q "$(full "$other")" >/dev/null; then base=$other; break; fi
  done
  if [ -n "$base" ]; then printf 'base %s\n' "$base"; fi
  git for-each-ref --count=400 --sort=-committerdate --format='ref%09%(refname)%09%(HEAD)%09%(symref)%09%(committerdate:unix)%09%(contents:subject)' refs/heads refs/remotes || exit $?
  if [ -n "$base" ]; then
    git for-each-ref --count=40 --sort=-committerdate --format='%(refname)' refs/heads | while IFS= read -r head; do
      if [ "$head" != "refs/heads/$base" ]; then printf 'count\t%s\t%s\n' "$head" "$(git rev-list --left-right --count "$(full "$base")...$head")"; fi
    done
  fi
  exit 0
fi
if [ "$KIND" = since ] && [ -z "$split" ]; then exit 0; fi
case $KIND in all|unstaged|staged) printf 'staged %s\n' "$(git diff --cached --name-only | wc -l)" ;; esac
if [ "$NEW_FILES" = 1 ]; then
  tmp=$(mktemp -d) || exit $?
  trap 'rm -rf "$tmp"' EXIT
  trap 'exit 1' INT TERM
  index=$(git rev-parse --git-path index)
  objects=$(cd "$(git rev-parse --git-path objects)" && pwd) || exit $?
  if [ -f "$index" ]; then cp -p "$index" "$tmp/index" || exit $?; fi
  mkdir "$tmp/objects"
  export GIT_INDEX_FILE="$tmp/index" GIT_OBJECT_DIRECTORY="$tmp/objects"
  export GIT_ALTERNATE_OBJECT_DIRECTORIES="$objects${GIT_ALTERNATE_OBJECT_DIRECTORIES:+:$GIT_ALTERNATE_OBJECT_DIRECTORIES}"
  git ls-files -z -o --exclude-standard | while IFS= read -r -d '' file; do
    case $file in */) ;; *) printf '%s\0' "$file" ;; esac
  done > "$tmp/new"
  if [ -s "$tmp/new" ]; then
    git --literal-pathspecs add -N --pathspec-from-file="$tmp/new" --pathspec-file-nul 2>/dev/null || echo new-files-failed >&2
  fi
fi
empty=$(git hash-object -t tree /dev/null) || exit $?
set -- --no-color --no-ext-diff --no-textconv --find-renames --src-prefix=a/ --dst-prefix=b/
case $KIND in
  all) from=HEAD
     git rev-parse --verify HEAD >/dev/null 2>&1 || from=$empty
     set -- "$@" "$from" ;;
  staged) set -- "$@" --cached ;;
  since) set -- "$@" "$split" $REF ;;
  commit) from=$(git rev-parse --verify -q "$REF^1") || from=$empty
     set -- "$@" "$from" "$REF" ;;
esac
git --no-pager -c core.quotepath=off diff "$@" --
]==]
