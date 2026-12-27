#!/usr/bin/env bash
#
# review-scan.sh: find lines worth a second look in a change.
#
# Usage:
#   review-scan.sh                    lines added since the merge base with the main
#                                     branch, including uncommitted and untracked files
#   review-scan.sh BASE               same, against BASE
#   review-scan.sh BASE HEAD          lines added between two commits
#   review-scan.sh --staged           staged lines only
#   review-scan.sh --paths GLOB...    every line of the matching tracked files
#   review-scan.sh --whole-files      with any diff mode: scan changed files completely
#   review-scan.sh --list-patterns    print every pattern and what it looks for
#
# Output: LANG | PATTERN | file:line:text
# Exit:   0 no hits, 1 hits, 2 the scan could not run.
#
# Hits are leads, not findings. A clean scan does not mean the code is correct.
# Works with bash 3.2 and with BSD or GNU grep.

set -uo pipefail

die() { echo "review-scan: $*" >&2; exit 2; }

MODE=diff
WHOLE_FILES=0
LIST=0
BASE=""
HEAD_REF=""
PATHS=()

while [ $# -gt 0 ]; do
  case "$1" in
    --staged) MODE=staged; shift ;;
    --whole-files) WHOLE_FILES=1; shift ;;
    --list-patterns) LIST=1; shift ;;
    --paths)
      MODE=paths; shift
      while [ $# -gt 0 ]; do PATHS+=("$1"); shift; done
      [ ${#PATHS[@]} -gt 0 ] || die "--paths needs at least one path"
      ;;
    -h|--help) sed -n '3,19p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) die "unknown option: $1" ;;
    *)
      if [ -z "$BASE" ]; then BASE="$1"
      elif [ -z "$HEAD_REF" ]; then HEAD_REF="$1"
      else die "too many arguments: $1"
      fi
      shift ;;
  esac
done

TMP=""
cleanup() { [ -n "$TMP" ] && rm -rf "$TMP"; }
trap cleanup EXIT

HITS=0
FILE_COUNT=0

# ---------------------------------------------------------------------------
# Collect files and added lines
# ---------------------------------------------------------------------------

# Reads a zero-context diff and prints "path:line" for every added line.
added_lines() {
  awk '
    /^\+\+\+ / { path = substr($0, 5); sub(/\t$/, "", path); sub(/^b\//, "", path); next }
    /^@@ / {
      split($3, range, ","); start = substr(range[1], 2) + 0
      count = (range[2] == "") ? 1 : range[2] + 0
      for (i = 0; i < count; i++) print path ":" (start + i)
    }'
}

gitdiff() {
  git -c core.quotepath=off diff --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ \
    --diff-filter=AMR "$@"
}

# Copies files as they exist at a revision (or in the index) so that the scanned
# text and the line numbers always belong to the same version.
materialize() {
  local rev="$1" path
  mkdir -p "$TMP/tree"
  while IFS= read -r path; do
    mkdir -p "$TMP/tree/$(dirname "$path")"
    git show "$rev:$path" > "$TMP/tree/$path" 2>/dev/null || die "cannot read $path at ${rev:-index}"
  done < "$TMP/files"
  SCAN_ROOT="$TMP/tree"
}

prepare() {
  local root
  root=$(git rev-parse --show-toplevel 2>/dev/null) || die "not inside a git repository"
  TMP=$(mktemp -d) || die "cannot create a temporary directory"
  : > "$TMP/added"

  if [ "$MODE" = paths ]; then
    # Resolve from the caller's directory, print from the repository root.
    git -c core.quotepath=off ls-files --full-name -- "${PATHS[@]}" > "$TMP/files" || die "cannot list files"
    [ -s "$TMP/files" ] || die "no tracked files match: ${PATHS[*]}"
    WHOLE_FILES=1
    cd "$root" || die "cannot enter $root"
    SCAN_ROOT="$root"
    return
  fi

  cd "$root" || die "cannot enter $root"
  SCAN_ROOT="$root"

  if [ "$MODE" = staged ]; then
    gitdiff --cached --name-only > "$TMP/files" || die "git diff failed"
    gitdiff --cached -U0 | added_lines > "$TMP/added" || die "git diff failed"
    materialize ""
    return
  fi

  if [ -z "$BASE" ]; then
    local candidate
    for candidate in origin/HEAD origin/main origin/master main master; do
      if git rev-parse --verify --quiet "$candidate^{commit}" >/dev/null; then BASE="$candidate"; break; fi
    done
    [ -n "$BASE" ] || die "no main branch found; pass a base revision"
  fi
  git rev-parse --verify --quiet "$BASE^{commit}" >/dev/null || die "unknown revision: $BASE"

  local merge_base
  if [ -n "$HEAD_REF" ]; then
    git rev-parse --verify --quiet "$HEAD_REF^{commit}" >/dev/null || die "unknown revision: $HEAD_REF"
    merge_base=$(git merge-base "$BASE" "$HEAD_REF") || die "$BASE and $HEAD_REF share no history"
    gitdiff --name-only "$merge_base" "$HEAD_REF" > "$TMP/files" || die "git diff failed"
    gitdiff -U0 "$merge_base" "$HEAD_REF" | added_lines > "$TMP/added" || die "git diff failed"
    materialize "$HEAD_REF"
  else
    merge_base=$(git merge-base "$BASE" HEAD) || die "$BASE and HEAD share no history"
    gitdiff --name-only "$merge_base" > "$TMP/files" || die "git diff failed"
    gitdiff -U0 "$merge_base" | added_lines > "$TMP/added" || die "git diff failed"
    git -c core.quotepath=off ls-files --others --exclude-standard > "$TMP/untracked" || die "cannot list untracked files"
    local path
    while IFS= read -r path; do
      [ -f "$path" ] || continue
      echo "$path" >> "$TMP/files"
      awk -v p="$path" '{ print p ":" FNR }' "$path" >> "$TMP/added"
    done < "$TMP/untracked"
  fi
}

TEST_RE='(^|/)(tests?|__tests__|testdata)/|(^|/)test_[^/]*\.py$|_test\.(py|go)$|\.(test|spec)\.[cm]?[jt]sx?$|(^|/)conftest\.py$'
CONFIG_RE='(^|/)(config|settings|env)[^/]*(/|\.(py|go|[cm]?[jt]s)$)|\.config\.[cm]?[jt]s$'
TOOL_RE='(^|/)(scripts|cli|bin|cmd|tools)/|(^|/)(cli|main|__main__)\.(py|go|[cm]?[jt]s)$'

# Writes one file list per language and scope.
split_files() {
  local lang ext
  for lang in py ts go sql; do
    case "$lang" in
      py) ext='\.pyi?$' ;;
      ts) ext='\.[cm]?[jt]sx?$' ;;
      go) ext='\.go$' ;;
      sql) ext='\.sql$' ;;
    esac
    grep -E "$ext" "$TMP/files" > "$TMP/$lang.all"
    grep -vE "$TEST_RE" "$TMP/$lang.all" > "$TMP/$lang.src"
    grep -E "$TEST_RE" "$TMP/$lang.all" > "$TMP/$lang.test"
    grep -vE "$CONFIG_RE|$TOOL_RE" "$TMP/$lang.src" > "$TMP/$lang.app"
    FILE_COUNT=$((FILE_COUNT + $(wc -l < "$TMP/$lang.all")))
  done
}

# ---------------------------------------------------------------------------
# rule LANG TAG SCOPE PATTERN EXCLUDE DESCRIPTION
#   SCOPE:   all | src (not tests) | test | app (not tests, config or command-line tools)
#   EXCLUDE: ERE on the line's text that marks it as fine; empty for none
# Each rule is defined once, and used for both scanning and --list-patterns.
# ---------------------------------------------------------------------------
rule() {
  local lang="$1" tag="$2" scope="$3" pattern="$4" exclude="$5" description="$6"
  if [ "$LIST" -eq 1 ]; then
    printf '%-4s %-26s %-5s %s\n' "$lang" "$tag" "$scope" "$description"
    return
  fi
  local files="$TMP/$lang.$scope"
  [ -s "$files" ] || return 0

  local status
  (cd "$SCAN_ROOT" && tr '\n' '\0' < "$files" | xargs -0 grep -nHE -e "$pattern" /dev/null) > "$TMP/hits" 2> "$TMP/err"
  status=$?
  # 1 (grep) and 123 (GNU xargs) both mean "no match somewhere"; stderr shows real errors.
  if [ "$status" -ne 0 ] && [ -s "$TMP/err" ]; then
    die "pattern $lang/$tag failed: $(head -n 1 "$TMP/err")"
  fi
  [ -s "$TMP/hits" ] || return 0

  if [ "$WHOLE_FILES" -eq 0 ]; then
    awk 'NR == FNR { added[$0] = 1; next }
         match($0, /:[0-9]+:/) { if (substr($0, 1, RSTART + RLENGTH - 2) in added) print }' \
      "$TMP/added" "$TMP/hits" > "$TMP/kept"
    mv "$TMP/kept" "$TMP/hits"
  fi

  local line text
  while IFS= read -r line; do
    text="${line#*:}"; text="${text#*:}"
    if [ -n "$exclude" ] && printf '%s\n' "$text" | grep -qE -e "$exclude"; then continue; fi
    printf '%s | %s | %s\n' "$lang" "$tag" "$line"
    HITS=$((HITS + 1))
  done < "$TMP/hits"
}

if [ "$LIST" -eq 1 ]; then
  printf '%-4s %-26s %-5s %s\n' LANG PATTERN SCOPE "LOOKS FOR"
else
  prepare
  split_files
  if [ "$FILE_COUNT" -eq 0 ]; then
    echo "review-scan: no Python, Go, TypeScript, JavaScript or SQL files in scope; nothing was scanned"
    exit 0
  fi
fi

Q="[\"']"
SECRETISH='(token|secret|signature|hmac|api_?key|digest|password)'
ISSUE='#[0-9]+|[A-Z][A-Z0-9]+-[0-9]+|https?://'

# --- Python ----------------------------------------------------------------
rule py swallowed-exception   src  '^[[:space:]]*except([[:space:]]+(Exception|BaseException))?([[:space:]]+as[[:space:]]+[a-z_]+)?[[:space:]]*:[[:space:]]*(pass|\.\.\.)?[[:space:]]*$' '' 'Bare or broad except; check that it logs and re-raises'
rule py suppression-no-reason all  '#[[:space:]]*(noqa|type:[[:space:]]*ignore)[[:space:]]*$' '' 'noqa or type: ignore without a rule'
rule py mutable-default       all  'def[[:space:]].*=[[:space:]]*(\[\]|\{\}|set\(\)|dict\(\)|list\(\))[[:space:]]*[,)]' '' 'Mutable default argument shared between calls'
rule py weak-random           src  '\brandom\.(random|choice|choices|randint|randrange|sample|getrandbits)\(' '' 'Not suitable for tokens or ids; use secrets'
rule py secret-equality       src  "[a-zA-Z_]*${SECRETISH}[a-zA-Z_]*[[:space:]]*(==|!=)" '(==|!=)[[:space:]]*(None|""|'"''"')' 'Secret compared with ==; use hmac.compare_digest'
rule py http-no-timeout       src  '\brequests\.(get|post|put|delete|patch|head|request)\(' 'timeout' 'requests has no default timeout'
rule py timeout-disabled      src  'timeout[[:space:]]*=[[:space:]]*None' '' 'Timeout switched off'
rule py tls-verify-off        all  'verify[[:space:]]*=[[:space:]]*False|_create_unverified_context|CERT_NONE' '' 'Certificate verification disabled'
rule py sql-string-build      all  "(execute|executemany|fetch|fetchrow|fetchval|fetchall|text|raw)\([[:space:]]*(f${Q}|${Q}.*${Q}[[:space:]]*(%|\+|\.format))" '' 'SQL built from strings'
rule py shell-true            all  'shell[[:space:]]*=[[:space:]]*True|\bos\.(system|popen)\(' '' 'Shell execution'
rule py unsafe-deserialize    all  '\b(pickle|marshal|dill|cloudpickle)\.loads?\(|\byaml\.(load|unsafe_load|full_load)\(|\btorch\.load\(' 'SafeLoader|weights_only[[:space:]]*=[[:space:]]*True' 'Deserializer that can execute code'
rule py eval-exec             src  '(^|[^.a-zA-Z_])(eval|exec)\(' '' 'Dynamic code execution'
rule py blocking-sleep        src  '\btime\.sleep\(' '' 'Blocks the event loop in async code; may hide a missing signal'
rule py unbounded-gather      src  'gather\([[:space:]]*\*' '' 'One task per element with no limit'
rule py dropped-task          src  '^[[:space:]]*(asyncio\.)?(create_task|ensure_future)\(' '' 'Task result discarded; exceptions vanish'
rule py unbounded-cache       src  'lru_cache\([[:space:]]*(maxsize[[:space:]]*=[[:space:]]*)?None|@(functools\.)?cache[[:space:]]*$' '' 'Cache with no size limit'
rule py unbounded-queue       src  '\b(Queue|SimpleQueue|deque)\([[:space:]]*\)' '' 'Queue or deque with no size limit'
rule py read-everything       src  '\.(fetchall|readlines)\(\)|\.read\(\)' '' 'Reads the whole input into memory'
rule py naive-datetime        src  'datetime\.(now\([[:space:]]*\)|utcnow\()' '' 'Datetime without a time zone'
rule py env-outside-config    app  'os\.(environ|getenv)' '' 'Environment read outside configuration'
rule py assert-in-source      src  '^[[:space:]]*assert[[:space:](]' '' 'assert is removed under -O'
rule py print-in-source       app  '^[[:space:]]*print\(' '' 'print instead of structured logging'
rule py dynamic-getattr       src  '\bgetattr\([[:space:]]*[a-zA-Z0-9_.]+[[:space:]]*,[[:space:]]*[a-zA-Z_][a-zA-Z0-9_.]*[[:space:]]*[,)]' "getattr\([^,]*,[^,]*,[[:space:]]*${Q}" 'Attribute name chosen at run time; prefer a lookup table, and never use untrusted names'
rule py untyped-body          src  'def[[:space:]]+[a-zA-Z0-9_]+\(([^)]*[^a-zA-Z0-9_)])?(body|payload|data|req|request_body)[[:space:]]*:[[:space:]]*(dict|Dict|Any|object)\b' '' 'Untyped input; if this is a request handler, validate it with a schema'
rule py todo-no-issue         all  '#[[:space:]]*(TODO|FIXME|HACK|XXX)' "$ISSUE" 'TODO without an issue reference'

# --- TypeScript and JavaScript ---------------------------------------------
rule ts any-type              src  '(:|<|\bas)[[:space:]]*any\b' '' 'any switches off type checking'
rule ts double-cast           src  'as[[:space:]]+unknown[[:space:]]+as\b' '' 'Cast that bypasses type checking'
rule ts non-null-assertion    src  '[])a-zA-Z0-9_]!(\.|\[|;|,|\))' '' 'Non-null assertion'
rule ts suppression-no-reason all  '@ts-(ignore|nocheck|expect-error)[[:space:]]*(\*/)?[[:space:]]*$|eslint-disable(-next-line|-line)?[[:space:]]*(\*/)?[[:space:]]*$' '' 'Suppression without rule or reason'
rule ts loose-equality        src  '[^=!<>](==|!=)([^=]|$)' '(==|!=)[[:space:]]*null' '== or != instead of === or !=='
rule ts weak-random           src  '\bMath\.random\(' '' 'Not suitable for tokens or ids; use crypto'
rule ts secret-equality       src  "[a-zA-Z_]*([Tt]oken|[Ss]ecret|[Ss]ignature|[Hh]mac|[Aa]piKey|[Dd]igest|[Pp]assword)[a-zA-Z_]*[[:space:]]*[!=]==?" '[!=]==?[[:space:]]*(null|undefined|""|'"''"')|typeof' 'Secret compared with ===; use crypto.timingSafeEqual'
rule ts fetch-no-signal       src  '\bfetch\(' 'signal' 'fetch without a timeout signal on this line'
rule ts unvalidated-json      src  '\bJSON\.parse\(' '\.(safeParse|parse)\([[:space:]]*JSON\.parse' 'Parsed JSON; check that a schema validates it'
rule ts empty-catch           src  'catch[[:space:]]*(\([^)]*\))?[[:space:]]*\{[[:space:]]*\}|\.catch\([[:space:]]*\([^)]*\)[[:space:]]*=>[[:space:]]*(\{[[:space:]]*\}|null|undefined)[[:space:]]*\)' '' 'Error swallowed'
rule ts dynamic-code          all  "\beval\(|new[[:space:]]+Function\(|setTimeout\([[:space:]]*${Q}" '' 'Dynamic code execution'
rule ts html-injection        src  'dangerouslySetInnerHTML|\.(innerHTML|outerHTML)[[:space:]]*=[^=]|document\.write\(' '' 'Raw HTML inserted'
rule ts sql-string-build      all  '\.(query|execute|raw|unsafe)\([[:space:]]*`[^`]*\$\{' '' 'SQL built with a plain template string'
rule ts shell-exec            all  '\b(exec|execSync)\([[:space:]]*(`|.*\+)|shell:[[:space:]]*true' '' 'Shell execution'
rule ts tls-verify-off        all  'rejectUnauthorized:[[:space:]]*false|NODE_TLS_REJECT_UNAUTHORIZED' '' 'Certificate verification disabled'
rule ts token-in-storage      src  '(local|session)Storage\.setItem\(.*([Tt]oken|[Ss]ecret|[Pp]assword|jwt|JWT)' '' 'Credential readable by any script on the page'
rule ts unbounded-promise-all src  'Promise\.(all|allSettled)\([^)]*\.map\(' 'limit' 'One promise per element with no limit'
rule ts async-foreach         src  '\.forEach\([[:space:]]*async\b' '' 'forEach does not await; errors are lost'
rule ts quadratic-spread      src  '\.reduce\(.*(\.\.\.acc|\.\.\.prev)' '' 'Copies the accumulator for every element'
rule ts json-clone            src  'JSON\.parse\([[:space:]]*JSON\.stringify' '' 'Deep copy through JSON'
rule ts xml-http-request      src  '\bnew[[:space:]]+XMLHttpRequest\b' '' 'Legacy request API; use fetch with an abort signal'
rule ts env-outside-config    app  '\bprocess\.env\b' '' 'Environment read outside configuration'
rule ts console-in-source     app  '^[[:space:]]*console\.(log|debug|info)\(' '' 'console instead of structured logging'
rule ts todo-no-issue         all  '(//|\*)[[:space:]]*(TODO|FIXME|HACK|XXX)' "$ISSUE" 'TODO without an issue reference'

# --- Go --------------------------------------------------------------------
rule go ignored-error         src  '(^[[:space:]]*|,[[:space:]]*)_[[:space:]]*:?=[[:space:]]*[a-zA-Z_][a-zA-Z0-9_.]*\(' '' 'Return value discarded; check whether it is an error'
rule go default-http-client   src  '\bhttp\.(DefaultClient|Get|Post|PostForm|Head)\b' '' 'Default client has no timeout'
rule go server-no-timeout     src  '\bhttp\.ListenAndServe(TLS)?\(' '' 'Server without read and write timeouts'
rule go weak-random           src  "\"math/rand(/v2)?\"" '' 'Not suitable for tokens; use crypto/rand'
rule go secret-equality       src  '[a-zA-Z_]*([Tt]oken|[Ss]ecret|[Ss]ignature|[Hh][Mm][Aa][Cc]|[Aa][Pp][Ii][Kk]ey|[Dd]igest|[Pp]assword)[a-zA-Z_]*[[:space:]]*(==|!=)' '(==|!=)[[:space:]]*(nil|"")' 'Secret compared with ==; use subtle.ConstantTimeCompare'
rule go sql-string-build      all  '(Sprintf\([[:space:]]*["`]|["`])[[:space:]]*(SELECT|INSERT|UPDATE|DELETE)\b.*(%[svdq]|["`][[:space:]]*\+)' '' 'SQL built from strings'
rule go tls-verify-off        all  'InsecureSkipVerify:[[:space:]]*true' '' 'Certificate verification disabled'
rule go error-not-wrapped     src  'fmt\.Errorf\(.*(%[vs].*\berr\b|\berr\.Error\(\))' '%w' 'Error chain lost; use %w'
rule go read-everything       src  '\b(io|ioutil)\.ReadAll\(' 'LimitReader|MaxBytesReader' 'Reads the whole input into memory'
rule go fire-and-forget       src  '^[[:space:]]*go[[:space:]]+(func\(|[a-zA-Z_])' '' 'Goroutine; check its owner, exit and error path'
rule go detached-context      app  '\bcontext\.(Background|TODO)\(\)' '' 'Request context not propagated'
rule go regex-in-function     src  '^[[:space:]]+.*regexp\.(MustCompile|Compile)\(' '^[[:space:]]*[a-zA-Z_][a-zA-Z0-9_]*[[:space:]]+=[[:space:]]' 'Regex possibly compiled per call'
rule go time-after            src  '\btime\.(After|Tick)\(' '' 'In a loop, creates a timer per iteration'
rule go sleep-in-source       src  '\btime\.Sleep\(' '' 'Ignores cancellation'
rule go panic-in-source       app  '^[[:space:]]*panic\(' '' 'panic outside startup code'
rule go nolint-no-reason      all  '//[[:space:]]*nolint[[:space:]]*$' '' 'nolint without a linter name'
rule go setenv-in-test        test '\bos\.Setenv\(' '' 'Leaks between tests; use t.Setenv'
rule go time-now-in-test      test '\btime\.Now\(\)' '' 'Result depends on the wall clock; inject a clock'
rule go sleep-in-test         test '\btime\.Sleep\(' '' 'Slow or flaky test; use a signal or a fake clock'
rule go todo-no-issue         all  '//[[:space:]]*(TODO|FIXME|HACK|XXX)' "$ISSUE" 'TODO without an issue reference'

# --- SQL files -------------------------------------------------------------
rule sql index-blocks-writes  all  '[Cc][Rr][Ee][Aa][Tt][Ee][[:space:]]+([Uu][Nn][Ii][Qq][Uu][Ee][[:space:]]+)?[Ii][Nn][Dd][Ee][Xx]\b' '[Cc][Oo][Nn][Cc][Uu][Rr][Rr][Ee][Nn][Tt][Ll][Yy]' 'Index build that blocks writes in Postgres'
rule sql destructive-ddl      all  '[Dd][Rr][Oo][Pp][[:space:]]+([Tt][Aa][Bb][Ll][Ee]|[Cc][Oo][Ll][Uu][Mm][Nn])|[Tt][Rr][Uu][Nn][Cc][Aa][Tt][Ee][[:space:]]' '' 'Data removed; check that no running code uses it'
rule sql rename               all  '[Rr][Ee][Nn][Aa][Mm][Ee][[:space:]]+([Cc][Oo][Ll][Uu][Mm][Nn]|[Tt][Oo])\b' '' 'Rename breaks code that is still running'
rule sql type-change          all  '[Aa][Ll][Tt][Ee][Rr][[:space:]]+[Cc][Oo][Ll][Uu][Mm][Nn].*[Tt][Yy][Pp][Ee]\b' '' 'May rewrite the table under an exclusive lock'
rule sql set-not-null         all  '[Ss][Ee][Tt][[:space:]]+[Nn][Oo][Tt][[:space:]]+[Nn][Uu][Ll][Ll]' '' 'Scans the table under an exclusive lock unless a check is validated first'
rule sql constraint-scan      all  '[Aa][Dd][Dd][[:space:]]+[Cc][Oo][Nn][Ss][Tt][Rr][Aa][Ii][Nn][Tt].*([Ff][Oo][Rr][Ee][Ii][Gg][Nn]|[Cc][Hh][Ee][Cc][Kk])' '[Nn][Oo][Tt][[:space:]]+[Vv][Aa][Ll][Ii][Dd]' 'Add NOT VALID, then validate separately'
rule sql select-star          all  '[Ss][Ee][Ll][Ee][Cc][Tt][[:space:]]+\*' '' 'Fetches every column'
rule sql offset-pagination    all  '\b[Oo][Ff][Ff][Ss][Ee][Tt][[:space:]]+[0-9$:?]' '' 'Cost grows with page depth'

[ "$LIST" -eq 1 ] && exit 0

echo
if [ "$HITS" -eq 0 ]; then
  echo "review-scan: 0 hits in $FILE_COUNT file(s). This does not show that the change is correct."
  exit 0
fi
echo "review-scan: $HITS hit(s) in $FILE_COUNT file(s). Triage each: finding, justified, or false positive."
exit 1
