#!/usr/bin/env bash
# checks/workflow.sh — the deterministic steps of the workflow; checks/workflow.mk
# orders them. Each exits non-zero when its step fails, and says how to fix it.
#
#   workflow.sh hooks [<dir>]      the hooks this checkout needs are installed
#                                  in <dir> (default: the repository's hooks
#                                  dir): prek's shims for pre-commit, commit-msg
#                                  and pre-push, and git-issue's pre-push hook as
#                                  pre-push.legacy, which prek runs after its own
#   workflow.sh fetch-config [<repo>]  origin's fetch refspecs bring the evidence
#                                  notes (refs/notes/evidence, the record behind
#                                  each push) to refs/notes/remotes/origin/
#   workflow.sh rows [<row>...]    run each row (default: the rows the branch's
#                                  diff touches, as record-rows chooses them)
#                                  through run.sh with LW_ATTEST=0; prints
#                                  `<row> <exit> <seconds>s` and exits 1 if any is not 0.
#                                  Each row's output is kept as <row>.log in
#                                  $LW_ROW_LOGS (default: a new directory under
#                                  $LW_STATE/rows, else $TMPDIR/rows), a `/` in
#                                  a row id written `_`; the directory, then
#                                  each failing row's log path, go to stderr
#   workflow.sh baseline [<row>...]  the same rows on the diff's base (the
#                                  merge-base of HEAD and $LW_STATE_BASE,
#                                  default origin/main) with this tree's checks/ laid
#                                  over it, in a throwaway worktree: a new
#                                  check must fail there; exits 0 either way;
#                                  its logs go to a sibling directory, -base
#                                  a HEAD behind $LW_STATE_BASE is warned on
#                                  stderr: its base is the older fork point
#   workflow.sh pushed [<remote>]  every local issue note is on <remote>
#                                  (default origin); exits 1 naming the
#                                  unpushed ones
#   workflow.sh pr-ready <title> <body-file>  the title is a Conventional
#                                  Commit subject and the body passes
#                                  comment-lint, before `gh pr create/edit`
#   workflow.sh ci <pr>            the PR's checks, asked once: 0 all passed,
#                                  1 one failed, 3 still running (ask again
#                                  later; never a polling loop)
#   workflow.sh diff-sha [<issue>] sha256 of the branch's diff from its base,
#                                  untracked files included: what Diff-Sha
#                                  entries bind to (checks/frontier.py);
#                                  exit 3 when there is no change, 4 when
#                                  the issue has no tree
#   workflow.sh critic <issue>     that diff, written to
#                                  $LW_STATE/<issue>.critic.diff with its
#                                  sha256: what the un-primed, read-only critic
#                                  reads; its findings become the 40_review entry
#   workflow.sh record-rows <issue>  the affected rows on the base and on the
#                                  tree; records 30_rows (each row's two exits,
#                                  Rev, Diff-Sha) only when every row passes
#                                  on the tree
#   workflow.sh record-gate <issue>  the phase gates of the affected rows,
#                                  attestation off; records 35_gate only when
#                                  every gate passes
#   workflow.sh declare <issue> <entry> [<note>]
#                                  the operator's declaration (20_plan,
#                                  45_review_ok, 50_commit, 60_push), bound to
#                                  the facts or the diff it approves. Run it in
#                                  your own shell; an agent never does.
#   workflow.sh                    self-test
#
# A command given an <issue> works on that issue's tree, not on this checkout:
# $LW_TREE when set, else the 10_issue entry's `Workspace:` header (a worktree
# of this repository), else the worktree of $LW_REPO (default this checkout's
# repository) that has its `Branch:` checked out. With none of them it exits 4.
# Its rows, gates and diff are that tree's; the ledger and the graph are this
# checkout's.
set -uo pipefail
# a relative LW_TREE is the caller's, not this checkout's
case ${LW_TREE:-/} in /*) ;; *) LW_TREE=$(cd "$LW_TREE" 2>/dev/null && pwd -P) || LW_TREE=/nonexistent ;; esac
cd "$(dirname "$0")/.."
tool=$(pwd -P)

hooks() {
  local dir=${1:-$(git rev-parse --git-common-dir)/hooks} h fail=0
  for h in pre-commit commit-msg pre-push; do
    if ! [ -x "$dir/$h" ] || ! grep -q 'generated by prek' "$dir/$h"; then
      echo "hooks: $h is not prek's shim; run: prek install" >&2; fail=1
    fi
  done
  if ! [ -x "$dir/pre-push.legacy" ] || ! grep -q 'Installed by: git issue setup-sync' "$dir/pre-push.legacy"; then
    if grep -qs 'Installed by: git issue setup-sync' "$dir/pre-push.backup"; then
      echo "hooks: git-issue's pre-push hook is missing (prek install -f drops it); run: cp $dir/pre-push.backup $dir/pre-push.legacy" >&2
    else
      echo "hooks: git-issue's pre-push hook is missing; run: git issue setup-sync enable, then prek install" >&2
    fi
    fail=1
  fi
  return $fail
}

# Fetched to a remote-tracking ref, as git-issue's sync takes refs/notes/issue-*
# to refs/issue-remotes, so a fetch never overwrites a local note not yet pushed;
# under refs/notes/ so `git notes --ref=remotes/origin/evidence` reads it.
evidence_refspec='+refs/notes/evidence:refs/notes/remotes/origin/evidence'
fetch_config() {
  local repo=${1:-.}
  [ -n "$(git -C "$repo" config --get remote.origin.url)" ] || return 0   # no origin: nothing to fetch from
  git -C "$repo" config --get-all remote.origin.fetch | grep -qxF "$evidence_refspec" && return 0
  echo "fetch-config: origin does not fetch the evidence notes; run: git config --add remote.origin.fetch '$evidence_refspec'" >&2
  return 1
}

row_logs() {   # <suffix>: the directory a run's row logs go to, made, as an absolute path
  local d=${LW_ROW_LOGS:-${LW_STATE:-${TMPDIR:-/tmp}}/rows/$(date +%Y%m%d-%H%M%S)-$$}
  d=${d%/}$1
  mkdir -p "$d" && (cd "$d" && pwd) || { echo "rows: cannot make the log directory $d" >&2; return 2; }
}

run_rows() {   # <tree> <logs> <row>...: run each row in <tree>, print `<row> <exit> <seconds>s`, keep its output as <logs>/<row>.log; exit 1 if any failed
  local tree=$1 logs=$2 id rc log start fail=0; shift 2
  echo "rows: logs in $logs" >&2
  for id in "$@"; do
    log=$logs/${id//\//_}.log
    start=$SECONDS
    (cd "$tree" && LW_ATTEST=0 checks/run.sh "$id" >"$log" 2>&1); rc=$?
    printf '%s %s %ss\n' "$id" "$rc" "$((SECONDS - start))"
    [ $rc = 0 ] || { fail=1; echo "rows: $id exited $rc; log: $log" >&2; }
  done
  return $fail
}

rows() {
  local ids
  if [ $# = 0 ]; then ids=$(branch_rows) || { echo "rows: the branch's rows cannot be told" >&2; return 2; }; set -- $ids; fi
  [ $# -gt 0 ] || { echo "rows: no row reads a changed file" >&2; return 0; }
  local logs; logs=$(row_logs "") || return 2
  run_rows . "$logs" "$@"
}

baseline() {
  local base wt
  # the diff's own base: where the branch left origin/main
  base=$(diff_base) || return 2
  behind_warning
  local ids
  if [ $# = 0 ]; then ids=$(branch_rows) || { echo "baseline: the branch's rows cannot be told" >&2; return 2; }; set -- $ids; fi
  [ $# -gt 0 ] || { echo "baseline: no row reads a changed file" >&2; return 0; }
  wt=$(mktemp -d) || return 2
  trap "ig worktree remove --force '$wt' 2>/dev/null; rm -rf '$wt'" RETURN
  ig worktree add -q --detach "$wt" "$base" || return 2
  { rm -rf "$wt/checks" && cp -R checks "$wt/checks"; } || return 2
  local logs; logs=$(row_logs -base) || return 2
  run_rows "$wt" "$logs" "$@"
  return 0
}

pushed() {
  local remote=${1:-origin} remote_refs ref sha theirs fail=0
  remote_refs=$(git ls-remote "$remote" 'refs/notes/issue-*') || { echo "pushed: cannot reach $remote" >&2; return 2; }
  while read -r sha ref; do
    theirs=$(awk -v r="$ref" '$2==r{print $1}' <<<"$remote_refs")
    [ "$theirs" = "$sha" ] && continue
    if [ -n "$theirs" ] && git cat-file -e "$theirs" 2>/dev/null && git merge-base --is-ancestor "$sha" "$theirs"; then
      continue   # the remote is ahead: someone else's edit, fetched by the next sync
    fi
    echo "pushed: ${ref#refs/notes/} is not on $remote; run: .git/hooks/pre-push.legacy $remote <url> </dev/null" >&2; fail=1
  done < <(git for-each-ref --format='%(objectname) %(refname)' 'refs/notes/issue-*')
  return $fail
}

pr_ready() {
  local title=${1:?title} body=${2:?body file} fail=0
  checks/subject-lint.py --title "$title" || fail=1
  checks/comment-lint.py "$body" || fail=1
  return $fail
}

ci() {
  local pr=${1:?pr number} rc
  ${GH:-gh} pr checks "$pr"; rc=$?
  case $rc in
    0) return 0 ;;
    8) echo "ci: #$pr still running" >&2; return 3 ;;
    *) return 1 ;;
  esac
}

# git for the branch's diff and the rows chosen from it: without the user's
# global, system and environment config (GIT_CONFIG_*, GIT_DIFF_OPTS,
# GIT_EXTERNAL_DIFF, GIT_INDEX_FILE, GIT_ATTR_*, GIT_DIR and the other
# repository-location variables), replace refs, grafts, or the global ignore and
# attributes files: the repository's .gitignore and this clone's
# .git/info/exclude decide what is untracked, and a setting in the
# repository's own .git/config still applies
ig() {
  env -u GIT_CONFIG_COUNT -u GIT_CONFIG_PARAMETERS -u GIT_DIFF_OPTS -u GIT_EXTERNAL_DIFF \
      -u GIT_INDEX_FILE -u GIT_ATTR_SOURCE -u GIT_DIR -u GIT_WORK_TREE -u GIT_OBJECT_DIRECTORY \
      -u GIT_ALTERNATE_OBJECT_DIRECTORIES -u GIT_REPLACE_REF_BASE -u GIT_COMMON_DIR \
      -u GIT_GRAFT_FILE -u GIT_SHALLOW_FILE \
      GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_ATTR_NOSYSTEM=1 GIT_NO_REPLACE_OBJECTS=1 \
      git -c diff.suppressBlankEmpty=false -c core.excludesFile=/dev/null -c core.attributesFile=/dev/null "$@"
}
# the base of the branch's diff
diff_base() { ig merge-base HEAD "${LW_STATE_BASE:-origin/main}"; }
# a branch behind its base gets its baseline on the fork point, an older tip:
# say so on stderr, with the count; never fails
behind_warning() {
  local tip=${LW_STATE_BASE:-origin/main} n
  n=$(ig rev-list --count "HEAD..$tip" 2>/dev/null) || return 0
  [ "${n:-0}" -gt 0 ] && echo "baseline: HEAD is $n commit(s) behind $tip; the base is the fork point, not $tip's tip" >&2
  return 0
}
# the files the branch's diff touches, NUL-separated: changed since the base,
# and untracked (a nested repository, listed as dir/, is not one)
branch_files() {
  local b t f rc; b=$(diff_base) || return 2
  t=$(mktemp) || return 2
  { ig diff -z --name-only --no-renames "$b" && ig ls-files -z -o --exclude-standard; } > "$t" || { rm -f "$t"; return 2; }
  # NUL all the way: a path may hold any byte but NUL
  while IFS= read -r -d '' f; do
    case $f in ''|*/) ;; *) printf '%s\0' "$f" ;; esac
  done < "$t" | LC_ALL=C sort -zu; rc=$?
  rm -f "$t"; return $rc
}
# the rows the branch's diff touches, or exit 2 when they cannot be told
branch_rows() {
  local t f files=(); t=$(mktemp) || return 2
  branch_files > "$t" || { rm -f "$t"; return 2; }
  while IFS= read -r -d '' f; do files+=("$f"); done < "$t"; rm -f "$t"
  [ ${#files[@]} -gt 0 ] || return 0
  # each row once, in items.tsv order
  local out; out=$(checks/affected.sh -- "${files[@]}") || return 2
  printf '%s\n' "$out" | awk 'NF && !seen[$0]++'
}

# the branch's diff from its base, untracked files included, with binary
# content, full object ids and the diff options spelled out, so two shells
# hash the same tree the same way
branch_diff() {
  local base d top rc=0 g=(ig)
  local opts=(--binary --no-ext-diff --no-textconv --no-color --no-renames --diff-algorithm=myers -U3
              --inter-hunk-context=0 --src-prefix=a/ --dst-prefix=b/ -O/dev/null --full-index)
  top=$(ig rev-parse --show-toplevel) || return 2
  local st; st=$(mkdir -p "${LW_STATE:?}" && cd "$LW_STATE" && pwd -P) || return 2
  case "$st/" in "$(cd "$top" && pwd -P)"/*)
    echo "diff: LW_STATE ($LW_STATE) is inside the tree; its files would change every hash" >&2; return 2 ;; esac
  base=$(diff_base) || return 2
  "${g[@]}" diff "${opts[@]}" "$base" || return 2
  local list; list=$(mktemp) || return 2
  "${g[@]}" ls-files -z -o --exclude-standard > "$list" || { rm -f "$list"; return 2; }
  while IFS= read -r -d '' d; do
    # a nested repository is listed as dir/: it is not this repository's change
    case $d in */) continue ;; esac
    # --no-index exits 1 when the files differ, which they always do here
    "${g[@]}" diff "${opts[@]}" --no-index -- /dev/null "$d"; [ $? -le 1 ] || rc=2
  done < <(LC_ALL=C sort -z "$list")
  rm -f "$list"
  return $rc
}
# the hash of exactly the bytes critic writes
diff_sha() {
  local f h; f=$(mktemp) || return 2
  branch_diff > "$f" || { rm -f "$f"; return 2; }
  # no change from the base: no hash to bind anything to
  [ -s "$f" ] || { rm -f "$f"; echo "diff-sha: no change from the base" >&2; return 3; }
  h=$(shasum -a 256 "$f") || { rm -f "$f"; return 2; }
  rm -f "$f"; echo "${h%% *}"
}
rev() { echo "$(ig rev-parse --short HEAD)$([ -z "$(ig status --porcelain)" ] || echo +edits)"; }

# the worktree of <repo> that has <branch> checked out
tree_of_branch() {
  ig -C "$1" worktree list --porcelain | awk -v b="refs/heads/$2" '$1=="worktree"{w=substr($0, 10)} $1=="branch" && $2==b{print w; exit}'
}
# a header of an entry file: its first value, from the header block only (a
# blank line ends it), without surrounding blanks
entry_header() {
  awk -v k="$2:" '/^$/{exit} $1==k{sub(/^[^:]*:[ \t]*/, ""); sub(/[ \t]+$/, ""); print; exit}' "$1" 2>/dev/null
}
# the tree an issue's commands work on (see the header): exit 2 when the
# ledger cannot be read, 4 when the issue has no tree
issue_tree() {
  local issue=$1 d t b repo=${LW_REPO:-$tool} common
  if [ -n "${LW_TREE:-}" ]; then t=$LW_TREE
  else
    d=$("$tool/checks/state.sh" local "$issue") || { echo "$issue: the local ledger cannot be read" >&2; return 2; }
    t=$(entry_header "$d/10_issue.md" Workspace)
    [ -n "$t" ] || { b=$(entry_header "$d/10_issue.md" Branch); [ -z "$b" ] || t=$(tree_of_branch "$repo" "$b"); }
  fi
  [ -n "$t" ] && [ -d "$t" ] || { echo "$issue: no tree (set Workspace: in its 10_issue, check out its Branch: in a worktree, or set LW_TREE)" >&2; return 4; }
  # a Workspace: or LW_TREE must be the top of a worktree of this repository
  t=$(cd "$t" && pwd -P) || return 4
  common=$(ig -C "$repo" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
  [ -n "$common" ] && [ "$(ig -C "$t" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" = "$common" ] \
    && [ "$(cd "$(ig -C "$t" rev-parse --show-toplevel 2>/dev/null)" 2>/dev/null && pwd -P)" = "$t" ] || {
    echo "$issue: $t is not the top of a worktree of $repo" >&2; return 4; }
  echo "$t"
}
# cd into an issue's tree, in the caller's (sub)shell; LW_STATE is made
# absolute first, so it still names the ledger from the tree
to_tree() {
  local t; t=$(issue_tree "$1") || return
  [ -z "${LW_STATE:-}" ] || LW_STATE=$(mkdir -p "$LW_STATE" && cd "$LW_STATE" && pwd -P) || return 2
  cd "$t"
}
# run <fn> <issue> [args] in the issue's tree
in_tree() { local fn=$1; shift; to_tree "${1:?issue}" || exit; "$fn" "$@"; }

critic() {
  local issue=${1:?issue} f t
  f=$LW_STATE/$issue.critic.diff; mkdir -p "$LW_STATE"; t=$(mktemp) || return 2
  # a failed or empty diff leaves no file for a critic to read stale
  branch_diff > "$t" || { rm -f "$t" "$f"; return 2; }
  [ -s "$t" ] || { rm -f "$t" "$f"; echo "critic: no change from the base" >&2; return 1; }
  mv "$t" "$f" || return 2
  echo "Diff: $f"
  echo "Diff-Sha: $(shasum -a 256 "$f" | cut -d' ' -f1)"
}

record_rows() {
  local issue=${1:?issue} ids base tree pairs h log=$LW_STATE/$1.rows.log
  # the hash first, then the rows the branch's diff touches: both come from
  # that diff, and a change during the run is caught by hashing again after
  h=$(diff_sha) || { echo "record-rows: no diff hash" >&2; return 2; }
  ids=$(branch_rows) || { echo "record-rows: the branch's rows cannot be told" >&2; return 2; }
  [ -n "$ids" ] || { echo "record-rows: no row reads a changed file; nothing shows the change works" >&2; return 1; }
  base=$(baseline $ids) || { echo "record-rows: the base could not be checked out" >&2; return 2; }
  local logs; logs=$(row_logs "") || return 2
  if ! tree=$(run_rows . "$logs" $ids); then
    printf 'base:\n%s\ntree:\n%s\n' "$base" "$tree" > "$log"; echo "record-rows: a row fails on the tree; see $log" >&2; return 1
  fi
  # one line per selected row with both exits; a new row reads base!=0 tree=0
  pairs=$(for r in $ids; do
    printf 'Row: %s base=%s tree=%s\n' "$r" "$(awk -v r="$r" '$1==r{print $2}' <<<"$base")" "$(awk -v r="$r" '$1==r{print $2}' <<<"$tree")"
  done)
  [ "$(diff_sha)" = "$h" ] || { echo "record-rows: the tree changed while the rows ran; nothing recorded" >&2; return 1; }
  if grep -qE 'base=( |$)|tree=( |$)' <<<"$pairs"; then
    printf '%s\n' "$pairs" > "$log"; echo "record-rows: a row has no result on one side; see $log" >&2; return 2
  fi
  printf 'Rev: %s\nDiff-Sha: %s\n%s\n' "$(rev)" "$h" "$pairs" | "$tool/checks/state.sh" put "$issue" 30_rows
}

record_gate() {
  local issue=${1:?issue} ph phases out="" rc=0 r h log=$LW_STATE/$1.gate.log
  h=$(diff_sha) || { echo "record-gate: no diff hash" >&2; return 2; }
  local ids; ids=$(branch_rows) || { echo "record-gate: the branch's rows cannot be told" >&2; return 2; }
  phases=$(for r in $ids; do awk -F'\t' -v id="$r" '$1==id{print $2}' checks/items.tsv; done | sort -un)
  [ -n "$phases" ] || { echo "record-gate: no row reads a changed file; no gate to run" >&2; return 1; }
  : > "$log"
  for ph in $phases; do
    LW_ATTEST=0 checks/gate.sh "$ph" >> "$log" 2>&1; r=$?
    out="${out}Gate: $ph exit $r"$'\n'; [ $r = 0 ] || rc=1
  done
  [ $rc = 0 ] || { printf '%s' "$out" >&2; echo "record-gate: a phase fails; see $log" >&2; return 1; }
  [ "$(diff_sha)" = "$h" ] || { echo "record-gate: the tree changed while the gates ran; nothing recorded" >&2; return 1; }
  printf 'Rev: %s\nDiff-Sha: %s\n%s' "$(rev)" "$h" "$out" | "$tool/checks/state.sh" put "$issue" 35_gate
}

declare_() {
  local issue=${1:?issue} entry=${2:?entry} note=${3:-} bind f h
  case $entry in
    20_plan) f=$("$tool/checks/state.sh" local "$issue") || { echo "declare: the local ledger cannot be read" >&2; return 2; }
             f=$f/$(awk '$1=="#:" && $4=="facts"{print $3}' "$tool/checks/lifecycle.mk").md
             [ -s "$f" ] || { echo "declare: no facts recorded; nothing for the plan to rest on" >&2; return 2; }
             bind="Facts-Sha: $(shasum -a 256 < "$f" | cut -d' ' -f1)" ;;
    45_review_ok|50_commit|60_push) h=$(to_tree "$issue" && diff_sha) || { local rc=$?; echo "declare: no diff hash" >&2; return $rc; }
             bind="Diff-Sha: $h" ;;
    *) echo "declare: $entry is not a declaration (20_plan, 45_review_ok, 50_commit, 60_push)" >&2; return 2 ;;
  esac
  # a blank line ends the header block, so a note cannot override a header.
  # Rev is the issue's tree's; a plan can be declared before the tree exists
  local r rc; r=$(to_tree "$issue" 2>/dev/null && rev); rc=$?
  case $rc in 0) ;; 4) r=none ;; *) echo "declare: the issue's tree cannot be read" >&2; return 2 ;; esac
  printf 'Declared-By: operator\n%s\nRev: %s\n\n%s\n' "$bind" "$r" "$note" | "$tool/checks/state.sh" put "$issue" "$entry"
}

selftest_diff() {  # diff-sha and branch_files, in a throwaway repository
  local t f=0 a b c
  t=$(mktemp -d); mkdir -p "$t/r"
  ( cd "$t/r" && git init -q && echo one > a.txt && git add a.txt && git -c user.name=t -c user.email=t@t commit -q -m one && git update-ref refs/remotes/origin/main HEAD ) || return 1
  ck() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; f=1; fi; }
  ck 'no change from the base has no hash (exit 3)' '(cd "$t/r" && LW_STATE=$t/st diff_sha >/dev/null 2>&1); [ $? = 3 ]'
  ( cd "$t/r" && echo two >> a.txt && git -c user.name=t -c user.email=t@t commit -q -am two )
  a=$(cd "$t/r" && LW_STATE=$t/st diff_sha)
  ck 'a committed change on a clean tree is hashed' '[ -n "$a" ]'
  ck 'and its files are the ones the rows are chosen from' '[ "$(cd "$t/r" && branch_files | tr "\\0" "\\n")" = a.txt ]'
  b=$(cd "$t/r" && GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=diff.srcPrefix GIT_CONFIG_VALUE_0=x/ GIT_CONFIG_KEY_1=core.abbrev GIT_CONFIG_VALUE_1=12 LW_STATE=$t/st diff_sha)
  ck 'environment config does not change the hash' '[ "$a" = "$b" ]'
  ( cd "$t/r" && mkdir nested && cd nested && git init -q && echo x > y && git add y && git -c user.name=t -c user.email=t@t commit -q -m n )
  c=$(cd "$t/r" && LW_STATE=$t/st diff_sha)
  ck 'an untracked nested repository is not part of the diff' '[ "$a" = "$c" ]'
  ck 'and listing files succeeds when it is the only untracked entry' '(cd "$t/r" && branch_files >/dev/null)'
  ( cd "$t/r" && echo z > ./--all )
  ck 'a changed file named like an option is listed as a path' '(cd "$t/r" && branch_files | tr "\\0" "\\n" | grep -qx -- --all)'
  # an issue's commands hash the issue's tree, wherever they are run from
  # (side-x's worktree sorts before side's, so a prefix match would find it)
  ( cd "$t/r" && rm -f ./--all && git branch -q side && git branch -q side-x && git worktree add -q "$t/v" side-x \
      && git worktree add -q "$t/w" side && cd "$t/w" && echo three >> a.txt && git -c user.name=t -c user.email=t@t commit -q -am three )
  local w; w=$(cd "$t/w" && LW_STATE=$t/st diff_sha)
  wf() { (export LW_STATE=$t/st LW_REPO=$t/r; unset LW_TREE; cd "$t/r" && "$tool/checks/workflow.sh" "$@"); }
  put() { LW_STATE=$t/st "$tool/checks/state.sh" put "$1" "$2"; }
  ck 'the worktree on a branch is found, not one on a branch it prefixes' '[ "$(cd "$(tree_of_branch "$t/r" side)" && pwd -P)" = "$(cd "$t/w" && pwd -P)" ]'
  printf 'Issue: x\nWorkspace: %s  \n' "$t/w" | put abc0001 10_issue
  ck 'diff-sha <issue> hashes its Workspace: from another tree' '[ "$(wf diff-sha abc0001)" = "$w" ]'
  ck 'and critic writes that same diff' '[ "$(wf critic abc0001 | sed -n "s/^Diff-Sha: //p")" = "$w" ]'
  printf 'Issue: x\nBranch: side\n' | put abc0002 10_issue
  ck 'an issue with only a Branch: is hashed in the worktree on it' '[ "$(wf diff-sha abc0002)" = "$w" ]'
  printf 'Issue: x\nBranch: side-x\n\nWorkspace: %s\n' "$t/w" | put abc0003 10_issue
  ck 'a Workspace: below the header block is not read: its Branch: decides' '[ "$(wf diff-sha abc0003)" = "$(cd "$t/v" && LW_STATE=$t/st diff_sha)" ] && [ "$(wf diff-sha abc0003)" != "$w" ]'
  ck 'LW_TREE names the tree whatever the ledger says' '[ "$(export LW_TREE=$t/w; cd "$t/r" && LW_STATE=$t/st LW_REPO=$t/r "$tool/checks/workflow.sh" diff-sha abc0003)" = "$w" ]'
  ( mkdir -p "$t/o" && cd "$t/o" && git init -q )
  printf 'Issue: x\nWorkspace: %s\n' "$t/o" | put abc0004 10_issue
  ck 'a Workspace: in another repository is refused (exit 4)' 'wf diff-sha abc0004 >/dev/null 2>&1; [ $? = 4 ]'
  printf 'Issue: y\n' | put abc0005 10_issue
  ck 'an issue with no tree is refused, not hashed here (exit 4)' 'wf diff-sha abc0005 >/dev/null 2>&1; [ $? = 4 ]'
  printf '| ID | Proposition | Status | Evidence | DependsOn |\n|---|---|---|---|---|\n| F1 | p | ESTABLISHED | e | - |\n' | put abc0005 15_facts
  ck 'a plan is declared, quietly, before the issue has a tree' '[ -z "$(wf declare abc0005 20_plan n 2>&1 >/dev/null)" ] && wf declare abc0005 20_plan n >/dev/null 2>&1'
  ck 'and records Rev: none' 'grep -qx "Rev: none" "$(LW_STATE=$t/st "$tool/checks/state.sh" local abc0005)/20_plan.md"'
  ck 'a review is declared against the issue'"'"'s tree, from another one' 'wf declare abc0001 45_review_ok n >/dev/null 2>&1 && grep -qx "Diff-Sha: $w" "$(LW_STATE=$t/st "$tool/checks/state.sh" local abc0001)/45_review_ok.md"'
  ck 'with that tree'"'"'s Rev' 'grep -qx "Rev: $(cd "$t/w" && rev)" "$(LW_STATE=$t/st "$tool/checks/state.sh" local abc0001)/45_review_ok.md"'
  ck 'a review with no tree is refused (exit 4)' 'wf declare abc0005 45_review_ok n >/dev/null 2>&1; [ $? = 4 ]'
  ck 'a subdirectory of a worktree is not a tree' '(mkdir -p "$t/w/sub"; export LW_TREE=$t/w/sub; cd "$t/r" && LW_STATE=$t/st LW_REPO=$t/r "$tool/checks/workflow.sh" diff-sha abc0005 >/dev/null 2>&1); [ $? = 4 ]'
  ck 'a relative LW_TREE is the caller'"'"'s' '[ "$(cd "$t" && LW_TREE=w LW_STATE=$t/st LW_REPO=$t/r "$tool/checks/workflow.sh" diff-sha abc0005)" = "$w" ]'
  # baseline warns when the branch is behind its base: the rows then run on the fork point, an older main
  ( mkdir -p "$t/b" && cd "$t/b" && git init -q && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m one \
      && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m two && git update-ref refs/remotes/origin/main HEAD && git reset -q --hard HEAD~1 )
  ck 'a branch behind its base is warned, with the count' '(cd "$t/b" && behind_warning 2>&1) | grep -q "1 commit(s) behind"'
  ck 'a branch ahead of its base is not' '[ -z "$(cd "$t/r" && behind_warning 2>&1)" ]'
  rm -rf "$t"
  return $f
}

selftest() {
  local t fail=0 out rc
  t=$(mktemp -d) && trap "rm -rf '$t'" EXIT
  check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
  mkdir -p "$t/hooks"
  for h in pre-commit commit-msg pre-push; do printf '#!/bin/sh\n# File generated by prek\n' > "$t/hooks/$h"; done
  printf '#!/bin/sh\n# Installed by: git issue setup-sync\n' > "$t/hooks/pre-push.backup"
  chmod +x "$t"/hooks/*
  out=$(hooks "$t/hooks" 2>&1); rc=$?
  check 'a missing git-issue hook fails and names the backup' '[ $rc = 1 ] && grep -q "cp .*pre-push.backup" <<<"$out"'
  printf '#!/bin/sh\n# some other hook\n' > "$t/hooks/pre-push.legacy"; chmod +x "$t/hooks/pre-push.legacy"
  check 'a legacy hook that is not git-issue'"'"'s fails' '! hooks "$t/hooks" 2>/dev/null'
  cp "$t/hooks/pre-push.backup" "$t/hooks/pre-push.legacy"
  check 'all hooks present passes' 'hooks "$t/hooks" 2>/dev/null'
  printf '#!/bin/sh\n# a hand-written hook\n' > "$t/hooks/commit-msg"
  check 'a hook that is not the shim fails' '! hooks "$t/hooks" 2>/dev/null'

  git init -q --bare "$t/remote.git" && git init -q "$t/repo" && cd "$t/repo" || return 1
  git -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
  git remote add origin "$t/remote.git"
  git -c user.name=t -c user.email=t@t notes --ref=refs/notes/issue-aaaaaaa add -m one HEAD
  check 'an unpushed issue note fails' '! pushed 2>/dev/null'
  git push -q origin refs/notes/issue-aaaaaaa 2>/dev/null
  check 'a pushed issue note passes' 'pushed'
  git -c user.name=t -c user.email=t@t notes --ref=refs/notes/issue-aaaaaaa append -m two HEAD
  out=$(pushed 2>&1); rc=$?
  check 'a local edit not pushed fails and names the issue' '[ $rc = 1 ] && grep -q issue-aaaaaaa <<<"$out"'
  git push -q origin refs/notes/issue-aaaaaaa 2>/dev/null
  git update-ref refs/notes/issue-aaaaaaa "$(git rev-parse refs/notes/issue-aaaaaaa^)"
  check 'a remote ahead of the local copy passes' 'pushed'
  check 'a repo with no origin url passes' 'git init -q "$t/bare-repo" && fetch_config "$t/bare-repo"'
  git config --unset-all remote.origin.fetch
  check 'no fetch refspecs at all fails' '! fetch_config 2>/dev/null'
  git config --add remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'
  out=$(fetch_config 2>&1); rc=$?
  check 'no evidence refspec fails and names the git config line' '[ $rc = 1 ] && grep -qF "$evidence_refspec" <<<"$out"'
  git config --add remote.origin.fetch "$evidence_refspec"
  check 'the evidence refspec passes' 'fetch_config'
  git -c user.name=t -c user.email=t@t notes --ref=refs/notes/evidence add -m ev HEAD
  git push -q origin refs/notes/evidence 2>/dev/null
  git update-ref -d refs/notes/evidence
  git fetch -q origin
  check 'a fetch brings the evidence to its remote-tracking ref' 'git notes --ref=refs/notes/remotes/origin/evidence show HEAD 2>/dev/null | grep -qx ev'
  cd - >/dev/null

  printf '#!/bin/sh\nexit $FAKE_RC\n' > "$t/gh" && chmod +x "$t/gh"
  local gh_rc want
  for c in '0 0' '1 1' '8 3'; do
    read -r gh_rc want <<<"$c"
    FAKE_RC=$gh_rc GH=$t/gh ci 1 >/dev/null 2>&1; rc=$?
    check "ci maps gh's exit $gh_rc to $want" '[ $rc = $want ]'
  done
  mkdir -p "$t/tree/checks"
  printf '#!/bin/sh\necho "ran $1"; [ "$1" = good ]\n' > "$t/tree/checks/run.sh" && chmod +x "$t/tree/checks/run.sh"
  mkdir -p "$t/logs"
  out=$(run_rows "$t/tree" "$t/logs" good bad 2>"$t/rows.err"); rc=$?
  check 'rows prints each row and its exit, and fails on one failure' '[ $rc = 1 ] && [ "$(cut -d" " -f1,2 <<<"$out")" = "$(printf "good 0\nbad 1")" ]'
  check 'rows prints each row'"'"'s seconds' '! grep -vqE "^[^ ]+ [0-9]+ [0-9]+s$" <<<"$out"'
  check 'rows keeps every row'"'"'s output' 'grep -qx "ran good" "$t/logs/good.log" && grep -qx "ran bad" "$t/logs/bad.log"'
  check 'rows names its log directory once on stderr' '[ "$(grep -c "^rows: logs in $t/logs$" "$t/rows.err")" = 1 ]'
  check 'rows names the failing row'"'"'s log on stderr' 'grep -q "bad exited 1; log: $t/logs/bad.log" "$t/rows.err" && ! grep -q "good exited" "$t/rows.err"'
  out=$(run_rows "$t/tree" "$t/logs" good/x 2>/dev/null)
  check 'a row id with / keeps its log' '[ "${out% *}" = "good/x 1" ] && grep -qx "ran good/x" "$t/logs/good_x.log"'
  out=$(cd "$t" && LW_ROW_LOGS=rel/logs/ row_logs -base)
  check 'row_logs makes a relative LW_ROW_LOGS absolute, the suffix on the name' '[ "$out" = "$(cd "$t" && pwd)/rel/logs-base" ] && [ -d "$t/rel/logs-base" ]'
  check 'row_logs fails when it cannot make the directory' '! LW_ROW_LOGS=/dev/null/x row_logs "" 2>/dev/null'
  printf 'Fixed by #58. P6.0 passes on its head.\n' > "$t/body.md"
  check 'pr-ready passes a good title and body' 'pr_ready "fix(driver): read programs in user" "$t/body.md" >/dev/null'
  check 'pr-ready fails a title that is not a Conventional Commit' '! pr_ready "driver: read programs" "$t/body.md" >/dev/null'
  printf 'Fixed by #58.\n\nGenerated with a tool\n' > "$t/bad.md"
  check 'pr-ready fails a body with a footer' '! pr_ready "fix(driver): read programs in user" "$t/bad.md" >/dev/null'
  return $fail
}

case ${1:-} in
  hooks)    shift; hooks "$@" ;;
  fetch-config) shift; fetch_config "$@" ;;
  rows)     shift; . checks/env.sh; rows "$@" ;;
  baseline) shift; . checks/env.sh; baseline "$@" ;;
  pushed)   shift; pushed "$@" ;;
  pr-ready) shift; pr_ready "$@" ;;
  critic)   shift; . checks/env.sh; in_tree critic "$@" ;;
  diff-sha) shift; . checks/env.sh; if [ $# -gt 0 ]; then to_tree "$1" || exit; fi; diff_sha ;;
  record-rows) shift; . checks/env.sh; in_tree record_rows "$@" ;;
  record-gate) shift; . checks/env.sh; in_tree record_gate "$@" ;;
  declare)  shift; . checks/env.sh; declare_ "$@" ;;
  ci)       shift; ci "$@" ;;
  '')       selftest; r1=$?; selftest_diff; r2=$?; [ $r1 = 0 ] && [ $r2 = 0 ] ;;
  *)        echo "usage: workflow.sh hooks|fetch-config|rows|baseline|pushed|pr-ready|ci|critic|diff-sha|record-rows|record-gate|declare" >&2; exit 2 ;;
esac
