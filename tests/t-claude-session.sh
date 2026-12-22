#!/bin/sh
# claude-session: the table read, '~' expanded; the session named or
# found from the current directory, the deepest when they nest; the
# newest conversation titled with its name resumed, by id, a directory
# over 200 characters found under Claude Code's hashed key; a running
# session, an unknown name, a missing directory and a bad table refused
# with claude never started; without a name, the session inferred from
# CLAUDE.md or a git repository, the table overriding it, and nothing
# written; a name found in the table, among the running sessions or in
# the conversations; a running session's specialised NAME:LOCAL, asked
# for or named; -- ending the name; a name found under the roots, ambiguous there,
# or found approximately and confirmed; -l, -n and the arguments passed on;
# -t starting a window of the tmux session claude per session, NAME:LOCAL
# included after its set's, or with -s or CLAUDE_SESSION_LAYOUT a pane
# beside NAME's, found by their marks, an ended pane started again, on a real tmux server of the test's own where there is one; -a
# going to the pane the lock recorded, in any locale; -m starting a set;
# -N a new conversation, refused with -a for a session in a pane; -F a copy
# of the last; -dt in tmux without going there; -l saying what a running
# session is doing.
# shellcheck source=tests/lib.sh
. "$(dirname -- "$0")/lib.sh"

root=$(cd -- "$tmp" && pwd -P)
export XDG_RUNTIME_DIR="$root/run" \
    CLAUDE_SESSION_ROOTS="$root/repos1:~/repos2"
unset CLAUDE_CODE_TMPDIR
export HOME="$root/home" CLAUDE_CONFIG_DIR="$root/claude" \
    CLAUDE_SESSIONS="$root/sessions" CLAUDE_LOG="$root/claude.log"
mkdir -p "$HOME/alpha/src" "$HOME/beta" "$HOME/beta/inner" "$root/elsewhere" \
    "$CLAUDE_CONFIG_DIR/sessions"
cat > "$CLAUDE_SESSIONS" << 'EOF'
# NAME   DIR
Alpha    ~/alpha
Beta     ~/beta     # a comment after the line

Inner    ~/beta/inner
Gone     ~/gone
EOF

# conv ID DIR TITLE... — conversation ID of DIR, titled each TITLE in
# turn, with a user message, in DIR, quoting the last that must not count.
conv() {
    id=$1
    cwd=$2
    project=$CLAUDE_CONFIG_DIR/projects/$(printf '%s\n' "$2" |
        sed 's/[^A-Za-z0-9]/-/g')
    mkdir -p "$project"
    shift 2
    : > "$project/$id.jsonl"
    for title; do
        printf '{"type":"user","cwd":"%s","message":"\\"customTitle\\":\\"%s\\""}\n' \
            "$cwd" "$title" >> "$project/$id.jsonl"
        printf '{"type":"custom-title","customTitle":"%s","sessionId":"%s"}\n' \
            "$title" "$id" >> "$project/$id.jsonl"
    done
}
conv a-old "$HOME/alpha" Alpha
touch -t 202601010000 "$CLAUDE_CONFIG_DIR/projects/"*"-alpha/a-old.jsonl"
conv a-new "$HOME/alpha" Alpha
touch -t 202602010000 "$CLAUDE_CONFIG_DIR/projects/"*"-alpha/a-new.jsonl"
conv a-renamed "$HOME/alpha" Alpha Other
touch -t 202603010000 "$CLAUDE_CONFIG_DIR/projects/"*"-alpha/a-renamed.jsonl"
conv a-other "$HOME/alpha" Other
touch -t 202604010000 "$CLAUDE_CONFIG_DIR/projects/"*"-alpha/a-other.jsonl"

# registry PID NAME [DIR] — a session registered as running under NAME,
# in DIR or HOME; with no final newline, as Claude Code writes it.
registry() {
    printf '{"pid":%s,"cwd":"%s","name":"%s","status":"idle"}' \
        "$1" "${3:-$HOME}" "$2" > "$CLAUDE_CONFIG_DIR/sessions/$1.json"
}
sh -c 'exit 0' &
dead=$!
wait "$dead"
registry "$dead" Alpha

cs() {
    : > "$CLAUDE_LOG"
    run claude-session "$@"
}
args() {
    sed -n 's/^arg //p' "$CLAUDE_LOG"
}

cs Alpha --model opus
check_rc 0 "a name: exit 0"
check_eq "$(sed -n 's/^cwd //p' "$CLAUDE_LOG")" "$HOME/alpha" \
    "a name: claude runs in its directory, '~' expanded"
check_eq "$(args | sed -n '1,4p')" "--resume
a-new
-n
Alpha" "a name: resumes the newest conversation still titled with it, by id"
check_eq "$(args | tail -n 2)" "--model
opus" "arguments after the name go to claude"
prompt=$(sed -n '/^arg --append-system-prompt$/,$p' "$CLAUDE_LOG" | sed 1d)
check_in "$prompt" "session Alpha, the owner of $HOME/alpha." \
    "the prompt: the directory it owns"
check_in "$prompt" "Beta                 $HOME/beta" \
    "the prompt: the other sessions and their directories"
check_not_in "$prompt" "Alpha    " "the prompt: not itself among the others"
check_in "$prompt" "Never edit files in their directories: send the owning session a message instead, by SendMessage to its name." \
    "the prompt: keep out of them, and how to reach their owners"
check_not_in "$prompt" "Coordinate with" "the main session: not told to coordinate"
check_not_in "$prompt" "under the control of" "the main session: under no one's control"
check_eq "$(sed -n 's/^tmpdir //p' "$CLAUDE_LOG")" "$HOME/tmp" \
    "CLAUDE_CODE_TMPDIR unset: claude gets ~/tmp"
check_eq "$(find "$HOME/tmp" -prune -type d -perm 700)" "$HOME/tmp" \
    "CLAUDE_CODE_TMPDIR unset: ~/tmp made, private"

export CLAUDE_CODE_TMPDIR="$root/elsewhere/cct"
cs Alpha
unset CLAUDE_CODE_TMPDIR
check_eq "$(sed -n 's/^tmpdir //p' "$CLAUDE_LOG")" "$root/elsewhere/cct" \
    "CLAUDE_CODE_TMPDIR set: claude gets the caller's"
check_eq "$(find "$root/elsewhere/cct" -prune -type d -perm 700)" "$root/elsewhere/cct" \
    "CLAUDE_CODE_TMPDIR set, not there: made, private"
export CLAUDE_CODE_TMPDIR="$root/elsewhere/slash//"
cs Alpha
unset CLAUDE_CODE_TMPDIR
check_rc 0 "CLAUDE_CODE_TMPDIR ending in /, not there: exit 0"
check_eq "$(find "$root/elsewhere/slash" -prune -type d -perm 700)" "$root/elsewhere/slash" \
    "CLAUDE_CODE_TMPDIR ending in /, not there: made, private"

cs -N Alpha
check_rc 0 "-N: exit 0"
check_eq "$(args | sed -n '1,2p')" "-n
Alpha" "-N: a new conversation, none resumed"
cs -n -N Alpha
check_not_in "$out" "'--resume'" "-n -N: no conversation resumed in the command"
cs -F Alpha
check_rc 0 "-F: exit 0"
check_eq "$(args | sed -n '1,4p')" "--resume
a-new
-n
Alpha" "-F: the newest conversation so titled"
check_in "$(args)" "--fork-session" "-F: resumed into a copy"
cs -F Beta
check_rc 1 "-F, no conversation: exit 1"
check_in "$err" "no conversation of Beta to copy: nothing started" \
    "-F, no conversation: said so"
check_eq "$(cat "$CLAUDE_LOG")" "" "-F, no conversation: no claude"
cs -F -N Alpha
check_rc 2 "-F and -N together: a usage error"
cs -d Alpha
check_rc 2 "-d without -t: a usage error"

export TERM_TITLE_LOG="$root/term-title.log"
: > "$TERM_TITLE_LOG"
cs Alpha
check_eq "$(cat "$TERM_TITLE_LOG")" "term-title [-q] [-o] [/dev/tty] [-s]
term-title [-q] [-o] [/dev/tty] [--] [Alpha]
term-title [-q] [-o] [/dev/tty] [-r]" \
    "title: saved, the session's name, restored, all to the terminal"
: > "$TERM_TITLE_LOG"
export TERM_TITLE_EXIT=1
cs Alpha
unset TERM_TITLE_EXIT
check_rc 0 "title, no terminal to title: claude runs all the same"
check_eq "$(sed -n 's/^cwd //p' "$CLAUDE_LOG")" "$HOME/alpha" \
    "title, no terminal to title: claude ran"
check_not_in "$(cat "$TERM_TITLE_LOG")" "[-r]" \
    "title, not saved: nothing restored"
: > "$TERM_TITLE_LOG"
cs -n Alpha
check_eq "$(cat "$TERM_TITLE_LOG")" "" "title: -n leaves it alone"

# A bundle's environment, as `bundle exec` leaves it: each variable it
# changed saved as BUNDLER_ORIG_*, the absolute setup in RUBYOPT, and one
# variable (BUNDLER_VERSION) with no saved value.
envlog=$root/claude.env
export CLAUDE_ENV_LOG="$envlog"
nil=BUNDLER_ENVIRONMENT_PRESERVER_INTENTIONALLY_NIL
plain_path=$PATH
export BUNDLER_ORIG_PATH="$PATH" PATH="$root/bundle/bin:$PATH" \
    BUNDLER_ORIG_GEM_HOME="$root/gems" GEM_HOME="$root/bundle/gems" \
    BUNDLER_ORIG_BUNDLE_GEMFILE=$nil BUNDLE_GEMFILE="$root/proj/Gemfile" \
    BUNDLER_ORIG_BUNDLE_LOCKFILE=$nil \
    BUNDLE_LOCKFILE="$root/proj/Gemfile.lock" \
    BUNDLER_ORIG_RUBYOPT=$nil \
    RUBYOPT="-r/usr/local/lib/ruby/gems/3.4/gems/bundler-4.0.21/lib/bundler/setup" \
    BUNDLER_VERSION=4.0.21 BUNDLE_JOBS=4
cs Alpha
PATH=$plain_path
unset BUNDLER_ORIG_PATH BUNDLER_ORIG_GEM_HOME GEM_HOME \
    BUNDLER_ORIG_BUNDLE_GEMFILE BUNDLE_GEMFILE BUNDLER_ORIG_BUNDLE_LOCKFILE \
    BUNDLE_LOCKFILE BUNDLER_ORIG_RUBYOPT RUBYOPT BUNDLER_VERSION BUNDLE_JOBS
check_rc 0 "a bundle's environment: claude runs"
check_eq "$(sed -n 's/^PATH=//p' "$envlog")" "$plain_path" \
    "a bundle's environment: PATH as it was before the bundle"
check_eq "$(sed -n 's/^GEM_HOME=//p' "$envlog")" "$root/gems" \
    "a bundle's environment: GEM_HOME as it was before the bundle"
check_not_in "$(cat "$envlog")" "BUNDLE_GEMFILE=" \
    "a bundle's environment: BUNDLE_GEMFILE, unset before, unset again"
check_not_in "$(cat "$envlog")" "BUNDLE_LOCKFILE=" \
    "a bundle's environment: BUNDLE_LOCKFILE unset again"
check_not_in "$(cat "$envlog")" "RUBYOPT=" \
    "a bundle's environment: RUBYOPT unset again"
check_not_in "$(cat "$envlog")" "BUNDLER_ORIG_" \
    "a bundle's environment: the saved values gone"
check_not_in "$(cat "$envlog")" "BUNDLER_VERSION=" \
    "a bundle's environment: a variable it sets, not saved, dropped"
check_in "$(cat "$envlog")" "BUNDLE_JOBS=4" \
    "a bundle's environment: the user's own Bundler setting kept"
check_in "$err" "claude-session: a Ruby bundle's environment undone:" \
    "a bundle's environment: said so, on stderr"
check_in "$err" "PATH" "a bundle's environment: the line names PATH"
check_in "$err" "BUNDLER_VERSION" \
    "a bundle's environment: the line names what was dropped"

export RUBYOPT="-W0 -r/opt/gems/bundler-4/lib/bundler/setup -rfoo" \
    BUNDLE_GEMFILE="$root/proj/Gemfile"
cs Alpha
unset RUBYOPT BUNDLE_GEMFILE
check_eq "$(sed -n 's/^RUBYOPT=//p' "$envlog")" "-W0 -rfoo" \
    "no saved values: RUBYOPT keeps all but the bundle's setup"
check_not_in "$(cat "$envlog")" "BUNDLE_GEMFILE=" \
    "no saved values: BUNDLE_GEMFILE dropped"

export RUBYOPT="-W0"
cs Alpha
unset RUBYOPT
check_eq "$(sed -n 's/^RUBYOPT=//p' "$envlog")" "-W0" \
    "no bundle: RUBYOPT untouched"
check_not_in "$err" "bundle" "no bundle: nothing said"
export RUBYOPT=" -W0   -rfoo "
cs Alpha
unset RUBYOPT
check_eq "$(sed -n 's/^RUBYOPT=//p' "$envlog")" " -W0   -rfoo " \
    "no bundle, RUBYOPT spaced: left as it was, byte for byte"
check_not_in "$err" "bundle" "no bundle, RUBYOPT spaced: nothing said"
# A value of several lines, one of them shaped as a saved variable.
export NOTE="first line
BUNDLER_ORIG_GEM_HOME=$root/bogus" GEM_HOME="$root/gems"
cs Alpha
unset NOTE GEM_HOME
check_eq "$(sed -n 's/^GEM_HOME=//p' "$envlog")" "$root/gems" \
    "a line of a value shaped as BUNDLER_ORIG_X: no saved value, X kept"
check_not_in "$err" "bundle" "a line of a value shaped as BUNDLER_ORIG_X: nothing said"
unset CLAUDE_ENV_LOG

cs Beta
check_rc 0 "no conversation: exit 0"
check_eq "$(args | sed -n '1,3p')" "-n
Beta
--append-system-prompt" "no conversation titled with it: a new one, named"

cd "$HOME/alpha/src" || exit 1
cs
check_rc 0 "no name, inside a directory of the table: exit 0"
check_eq "$(args | sed -n 4p)" Alpha \
    "no name: the session whose directory holds this one"
cd "$HOME/beta/inner" || exit 1
cs
check_eq "$(args | sed -n 2p)" Inner "no name: the deepest when two nest"
# The root, which no directory holds: one under $TMPDIR may lie in a git
# repository, which the inference would find.
cd / || exit 1
# The root as the tool sees it: a compatibility layer's / is a directory
# of the host's.
fs_root=$(pwd -P)
cs
check_rc 1 "no name, outside the table: exit 1"
check_in "$err" "no session for $fs_root: no CLAUDE.md naming one, no git repository, no line in $CLAUDE_SESSIONS" \
    "no name, outside the table, git and CLAUDE.md: said so"
check_eq "$(cat "$CLAUDE_LOG")" "" "no name, outside the table: no claude"
cs -C "$HOME/alpha/src"
check_rc 0 "-C, no name: exit 0"
check_eq "$(args | sed -n 4p)" Alpha "-C, no name: the session of that directory"
check_eq "$(sed -n 's/^cwd //p' "$CLAUDE_LOG")" "$HOME/alpha" \
    "-C, no name: claude in the session's directory"
cs -n -C "$HOME/beta/inner" :fix
check_in "$out" "claude '-n' 'Inner:fix'" "-C, :LOCAL alone: specialises that directory's"
printf 'Beta ~/alpha\n' > "$root/elsewhere/relative"
cd "$root" || exit 1
cs -n -C elsewhere -f relative Beta
check_in "$out" "cd '$HOME/alpha' && " "-C: a relative DIR and a relative table found from it"
mkdir "$root/elsewhere/--"
cd "$root/elsewhere" || exit 1
cs -n -bC -- Alpha
check_in "$out" "claude '--resume' 'a-new' '-n' 'Alpha'" \
    "-bC --: a directory named --, the name after it a session"
cs -C "$root/missing" Alpha
check_rc 1 "-C, no such directory: exit 1"
check_in "$err" "no such directory: $root/missing" "-C, no such directory: said so"
check_eq "$(cat "$CLAUDE_LOG")" "" "-C, no such directory: no claude"
cs -C '' Alpha
check_rc 2 "-C with an empty directory: a usage error"
cs -l -C "$HOME"
check_rc 2 "-C with -l: a usage error"
cd "$top" || exit 1

registry "$$" Alpha
cs Alpha < /dev/null
check_rc 3 "already running, no answer: exit 3"
check_in "$err" "[a]bort, or [s]tart a specialised session Alpha:LOCAL
(or type its LOCAL name)? " \
    "already running: asks"
check_in "$err" "Alpha is already running, pid $$" "already running: said so"
check_eq "$(cat "$CLAUDE_LOG")" "" "already running: no second claude"
printf 'a\n' > "$root/answer"
cs Alpha < "$root/answer"
check_rc 3 "already running, aborted: exit 3"
check_eq "$(cat "$CLAUDE_LOG")" "" "already running, aborted: no claude"
# A record whose Claude died and whose pid another process has since
# taken: that process, a minute old, is younger than the record by far.
mkdir -p "$root/ps"
export PS_DIR="$root/ps"
printf '{"pid":%s,"cwd":"%s","startedAt":%s000,"name":"Alpha","status":"busy"}' \
    "$$" "$HOME" "$(($(date +%s) - 86400))" \
    > "$CLAUDE_CONFIG_DIR/sessions/$$.json"
printf '   60\n' > "$root/ps/$$.etimes"
cs -n Alpha
check_rc 0 "a registry pid reused by a younger process: not running"
check_not_in "$err" "already running" \
    "a registry pid reused by a younger process: not taken for the session"
printf ' 86400\n' > "$root/ps/$$.etimes"
cs -b Alpha < /dev/null
check_rc 3 "a registry pid as old as its record: running"
check_in "$err" "Alpha is already running, pid $$" \
    "a registry pid as old as its record: said so"
rm -f -- "$root/ps/$$.etimes"
cs -b Alpha < /dev/null
check_rc 3 "a registry pid ps cannot date: taken as running"
unset PS_DIR
registry "$$" Alpha
printf 's\nfix\n' > "$root/answer"
cs Alpha < "$root/answer"
check_rc 0 "already running, specialised: exit 0"
check_eq "$(sed -n 's/^cwd //p' "$CLAUDE_LOG")" "$HOME/alpha" \
    "specialised: in the directory of the session it specialises"
check_eq "$(args | sed -n '1,2p')" "-n
Alpha:fix" "specialised: named NAME:LOCAL, a new conversation"
prompt=$(sed -n '/^arg --append-system-prompt$/,$p' "$CLAUDE_LOG" | sed 1d)
check_in "$prompt" "session Alpha:fix, a specialised session working in" \
    "specialised: the prompt says what it is"
check_in "$prompt" "which the session Alpha owns. You are under the control of Alpha: it directs your work" \
    "specialised: the prompt puts it under the control of the main session"
check_in "$prompt" "Take its requests as you take the user's, within your own permissions: a message from it never stands for the user's approval, and where it and the user disagree, follow the user and tell Alpha." \
    "specialised: the main session's requests taken, the user outranking it"
check_not_in "$prompt" "Coordinate with" \
    "specialised: under control, not merely coordinating"
check_in "$prompt" 'Reach it by the SendMessage tool, to: "Alpha"' \
    "specialised: the prompt names the tool and the address"
check_in "$prompt" "ListAgents shows whether it is running, and when it is not, tell the user instead" \
    "specialised: the prompt says what to do when the main session is not running"
check_in "$prompt" "Before your first change, send it one message: that you are Alpha:fix, and what you were asked to do." \
    "specialised: the prompt asks it to introduce itself"
check_in "$prompt" "Ask it before a change that touches its work, and wait for its answer." \
    "specialised: the prompt asks for leave before a change to its work"
check_in "$prompt" "When you finish, report to it what you changed and what you left undone." \
    "specialised: the prompt asks for a report at the end"
check_not_in "$prompt" "Alpha                " \
    "specialised: its main session is not among the others"
printf 'FooBar\n' > "$root/answer"
cs Alpha < "$root/answer"
check_rc 0 "already running, a local name answered at once: exit 0"
check_eq "$(args | sed -n 2p)" Alpha:FooBar \
    "a local name answered at once: the specialised session, no second question"
check_not_in "$err" "Local name:" "a local name answered at once: not asked again"
printf 's\nno/way\n' > "$root/answer"
cs Alpha < "$root/answer"
check_rc 1 "a bad local name: exit 1"
check_in "$err" "a local name is letters" "a bad local name: said so"
check_eq "$(cat "$CLAUDE_LOG")" "" "a bad local name: no claude"
printf 's\n\n' > "$root/answer"
cs Alpha < "$root/answer"
check_rc 1 "an empty local name: exit 1"
check_eq "$(cat "$CLAUDE_LOG")" "" "an empty local name: no claude"
conv a-fix "$HOME/alpha" Alpha:fix
cs Alpha:fix < /dev/null
check_rc 0 "NAME:LOCAL: exit 0, nothing asked"
check_eq "$(args | sed -n '1,4p')" "--resume
a-fix
-n
Alpha:fix" "NAME:LOCAL: resumes the specialised session's own conversation"
cs Alpha:fix --model opus < /dev/null
check_eq "$(args | tail -n 2)" "--model
opus" "NAME:LOCAL: the arguments after it go to claude"
cd "$HOME/alpha/src" || exit 1
cs :fix < /dev/null
check_eq "$(args | sed -n 4p)" Alpha:fix \
    ":LOCAL: specialises the session of the current directory"
cd "$HOME/beta" || exit 1
cs -- "fix the tests" < /dev/null
check_rc 0 "--: exit 0"
check_eq "$(args | sed -n 2p)" Beta "--: the session of the current directory"
check_eq "$(args | tail -n 1)" "fix the tests" "--: a prompt goes to claude"
cs -n -- Alpha < /dev/null
check_in "$out" "'-n' 'Beta'" "-n then --: a name after it is no session"
check_in "$out" "'Alpha'" "-n then --: it goes to claude"
cd "$top" || exit 1
printf 'Beta ~/alpha\n' > "$root/--"
cd "$root" || exit 1
cs -n -bf -- Beta < /dev/null
check_in "$out" "cd '$HOME/alpha' && CLAUDE_CODE_TMPDIR='$HOME/tmp' claude '-n' 'Beta'" \
    "-bf --: a table named --, not the end of the options"
cd "$top" || exit 1
cs -s Beta
check_rc 2 "-s: no longer an option"
cs Alpha: < /dev/null
check_rc 1 "NAME: with no local name: exit 1"
check_in "$err" "no local name after the colon" "NAME: with no local name: said so"
check_eq "$(cat "$CLAUDE_LOG")" "" "NAME: with no local name: no claude"
registry "$$" Alpha:fix
cs Alpha:fix < /dev/null
check_rc 3 "a specialised session already running: exit 3"
check_in "$err" "Alpha:fix is already running" \
    "a specialised session already running: said so"
check_eq "$(cat "$CLAUDE_LOG")" "" \
    "a specialised session already running: no claude"
rm -f -- "$CLAUDE_CONFIG_DIR/sessions/$$.json"

# No line in the table: the session inferred, the table left alone.
mkdir -p "$HOME/My-Repo/.git" "$HOME/My-Repo/sub" "$HOME/thermidor_planner/.git"
table_before=$(cat "$CLAUDE_SESSIONS")
cd "$HOME/My-Repo/sub" || exit 1
cs
check_rc 0 "a git repository not in the table: exit 0"
check_eq "$(sed -n 's/^cwd //p' "$CLAUDE_LOG")" "$HOME/My-Repo" \
    "a git repository: claude runs at its top"
check_eq "$(args | sed -n 2p)" MyRepo \
    "a git repository: named after it in PascalCase"
check_eq "$(cat "$CLAUDE_SESSIONS")" "$table_before" \
    "a git repository: nothing written to the table"
cd "$HOME/thermidor_planner" || exit 1
cs -n
check_in "$out" "'-n' 'ThermidorPlanner'" "an underscore in PascalCase"
printf 'Planner ~/thermidor_planner\n' > "$root/override"
cs -n -f "$root/override"
check_in "$out" "'-n' 'Planner'" "a table line for the same directory overrides"
printf 'ThermidorPlanner ~/beta\n' > "$root/taken"
cs -f "$root/taken"
check_rc 1 "an inferred name the table gives elsewhere: exit 1"
check_in "$err" "ThermidorPlanner names $HOME/beta in $root/taken" \
    "an inferred name the table gives elsewhere: said so"
check_eq "$(cat "$CLAUDE_LOG")" "" \
    "an inferred name the table gives elsewhere: no claude"
cd "$top" || exit 1

# claude_key PREFIX [UNIT...] — the directory Claude Code keeps the
# conversations of PREFIX, ASCII, followed by the UTF-16 UNITs, in, under
# projects/: each unit but a letter or digit as '-', and over 200, the
# first 200 then '-' and the base-36 absolute value of String.hashCode.
claude_key() {
    p=$1
    shift
    printf '%s\n' "$p" | awk -v units="$*" '
        function add(c) {
            h = (h * 31 + c) % 4294967296
            k = k ((c >= 48 && c <= 57) || (c >= 65 && c <= 90) ||
                (c >= 97 && c <= 122) ? sprintf("%c", c) : "-")
        }
        BEGIN { for (c = 32; c < 127; c++) code[sprintf("%c", c)] = c }
        {
            for (i = 1; i <= length($0); i++)
                add(code[substr($0, i, 1)])
            n = split(units, u, " ")
            for (i = 1; i <= n; i++)
                add(u[i] + 0)
            if (length(k) > 200) {
                if (h >= 2147483648)
                    h = 4294967296 - h
                t = ""
                do {
                    t = substr("0123456789abcdefghijklmnopqrstuvwxyz",
                        h % 36 + 1, 1) t
                    h = int(h / 36)
                } while (h > 0)
                k = substr(k, 1, 200) "-" t
            }
            print k
        }'
}
# The key Claude Code itself gives (its function QL), recorded.
ab=$(printf 'ab%.0s' 1 2 3 4 5 6 7 8 9 10)
ab=$ab$ab$ab$ab$ab$ab$ab$ab$ab$ab
check_eq "$(claude_key "/srv/$ab/project" | sed 's/.*-//')" e7o5hn \
    "the test's own key: Claude Code's for a long path"
check_eq "$(claude_key "/srv/$ab/" 233 55348 56606 | sed 's/.*-//')" taxuq9 \
    "the test's own key: Claude Code's for a long path, UTF-16 units past ASCII"

# A directory whose key is over 200 characters: its conversations found
# where Claude Code keeps them, under a key cut short, with a hash.
deep=$root/deep/$ab
mkdir -p "$deep/project" "$deep/é𝄞"
mkdir -p "$CLAUDE_CONFIG_DIR/projects/$(claude_key "$deep/project")" \
    "$CLAUDE_CONFIG_DIR/projects/$(claude_key "$deep/" 233 55348 56606)"
printf '{"type":"custom-title","customTitle":"Deep"}\n' \
    > "$CLAUDE_CONFIG_DIR/projects/$(claude_key "$deep/project")/d-long.jsonl"
printf '{"type":"custom-title","customTitle":"Wide"}\n' \
    > "$CLAUDE_CONFIG_DIR/projects/$(claude_key "$deep/" 233 55348 56606)/w-long.jsonl"
printf 'Deep %s/project\nWide %s/é𝄞\n' "$deep" "$deep" > "$root/deep.table"
cs -f "$root/deep.table" Deep
check_eq "$(args | sed -n '1,2p')" "--resume
d-long" "a directory over 200 characters: its conversation resumed"
cs -f "$root/deep.table" Wide
check_eq "$(args | sed -n '1,2p')" "--resume
w-long" "a directory over 200 characters, past ASCII: its conversation resumed"

cs Nobody
check_rc 1 "an unknown name: exit 1"
check_in "$err" "no session Nobody: not in" "an unknown name: said so"
check_eq "$(cat "$CLAUDE_LOG")" "" "an unknown name: no claude"
cs Gone
check_rc 1 "a missing directory: exit 1"
check_in "$err" "no such directory" "a missing directory: said so"
check_eq "$(cat "$CLAUDE_LOG")" "" "a missing directory: no claude"

cs -n Alpha
check_rc 0 "-n: exit 0"
check_in "$out" "cd '$HOME/alpha' && CLAUDE_CODE_TMPDIR='$HOME/tmp' claude '--resume' 'a-new' '-n' 'Alpha'" \
    "-n: prints the command"
check_eq "$(cat "$CLAUDE_LOG")" "" "-n: claude not run"
nl='
'
cs -n Alpha "fix it$nl$nl"
check_in "$out" "'fix it$nl$nl'" "-n: an argument's trailing newlines kept in the command"

cs -l
check_rc 0 "-l: exit 0"
check_in "$out" "Alpha                $HOME/alpha" "-l: '~' expanded"
check_in "$out" "resumes a-new" "-l: a session to resume, a dead one ignored"
check_in "$out" "Beta" "-l: every session"
check_in "$(printf '%s\n' "$out" | grep '^Beta')" " new" "-l: a new session"
check_in "$out" "no such directory" "-l: a missing directory"
registry "$$" Beta
cs -l
check_in "$(printf '%s\n' "$out" | grep '^Beta')" "running, pid $$" \
    "-l: a running session"
rm -f -- "$CLAUDE_CONFIG_DIR/sessions/$$.json"

printf 'Alpha ~/alpha\nAlpha ~/beta\n' > "$root/twice"
cs -f "$root/twice" Alpha
check_rc 1 "a name given twice: exit 1"
check_in "$err" "line 2: Alpha is already on line 1" "a name given twice: said so"
check_eq "$(cat "$CLAUDE_LOG")" "" "a name given twice: no claude"
printf 'Alpha ~/alpha\nno/slash ~/beta\nLonely\n' > "$root/bad"
cs -f "$root/bad" Alpha
check_rc 1 "a malformed table: exit 1"
check_in "$err" "line 2: wanted NAME DIR" "a bad name: refused"
check_in "$err" "line 3: wanted NAME DIR" "a name without a directory: refused"
check_eq "$(cat "$CLAUDE_LOG")" "" "a malformed table: no claude"
printf 'Alpha ~/alpha\nAlso ~/alpha\n' > "$root/shared"
cd "$HOME/alpha" || exit 1
cs -f "$root/shared"
check_rc 1 "no name, two sessions in the directory: exit 1"
check_in "$err" "Alpha and Also share" "two sessions in the directory: said so"
# Two sessions sharing a directory above a deeper one: the deeper wins,
# whatever the order of the lines.
cd "$HOME/alpha/src" || exit 1
printf 'Alpha ~/alpha\nAlso ~/alpha\nSrc ~/alpha/src\n' > "$root/shared-above"
cs -f "$root/shared-above"
check_eq "$rc $(args | sed -n 2p)" "0 Src" \
    "a shared directory above, the deeper line last: the deeper session"
printf 'Alpha ~/alpha\nSrc ~/alpha/src\nAlso ~/alpha\n' > "$root/shared-above"
cs -f "$root/shared-above"
check_eq "$rc $(args | sed -n 2p)" "0 Src" \
    "a shared directory above, the deeper line between: the deeper session"
printf 'Src ~/alpha/src\nAlpha ~/alpha\nAlso ~/alpha\n' > "$root/shared-above"
cs -f "$root/shared-above"
check_eq "$rc $(args | sed -n 2p)" "0 Src" \
    "a shared directory above, the deeper line first: the deeper session"
cd "$top" || exit 1
cs -f "$root/shared" Also
check_rc 0 "two sessions in a directory: a name picks one"
check_eq "$(args | sed -n 2p)" Also "a shared directory, named: that session"
cs -f "$root/none" Alpha
check_rc 1 "-f, a table not there: exit 1"
check_in "$err" "no table $root/none" "-f, a table not there: said so"
check_eq "$(cat "$CLAUDE_LOG")" "" "-f, a table not there: no claude"
sessions=$CLAUDE_SESSIONS
export CLAUDE_SESSIONS="$root/none"
cs Alpha
export CLAUDE_SESSIONS="$sessions"
check_rc 0 "a name not in the table: found from its conversation"
check_eq "$(sed -n 's/^cwd //p' "$CLAUDE_LOG")" "$HOME/alpha" \
    "a name from its conversation: in the conversation's directory"
if [ -e "$root/none" ]; then
    fail "the default table not there: none made"
else
    pass "the default table not there: none made"
fi
: > "$root/none"
mkdir -p "$root/roam"
registry "$$" Roamer "$root/roam"
registry "$PPID" Wanderer "$root/roam"
cs -n -f "$root/none" Roamer:x
check_in "$out" "cd '$root/roam'" "a name not in the table: found running"
cs -f "$root/none" -l
check_in "$(printf '%s\n' "$out" | grep '^Roamer')" "running, pid $$" \
    "-l: a running session the table lacks"
check_in "$(printf '%s\n' "$out" | grep '^Wanderer')" "running, pid $PPID" \
    "-l: two running sessions the table lacks, a line each"
check_in "$(printf '%s\n' "$out" | grep '^Roamer')" "running, pid $$, idle" \
    "-l: what the registry says a running session is doing"
sed 's/"status":"idle"/"status":"busy"/' \
    "$CLAUDE_CONFIG_DIR/sessions/$PPID.json" > "$root/busy.json"
mv -- "$root/busy.json" "$CLAUDE_CONFIG_DIR/sessions/$PPID.json"
cs -f "$root/none" -l
check_in "$(printf '%s\n' "$out" | grep '^Wanderer')" "running, pid $PPID, busy" \
    "-l: busy, as the registry writes it"
cs -n Alpha
check_in "$out" "Roamer               $root/roam" \
    "the prompt: a running session the table lacks among the others"
check_not_in "$out" "Alpha:fix" "the prompt: no specialised session among the others"
printf '{"pid":%s,"cwd":"/x","name":"derived-1","nameSource":"derived"}\n' "$$" \
    > "$CLAUDE_CONFIG_DIR/sessions/derived.json"
cs -l
check_not_in "$out" derived-1 "-l: a session with a name of its directory's, left out"
rm -f -- "$CLAUDE_CONFIG_DIR/sessions/$$.json" \
    "$CLAUDE_CONFIG_DIR/sessions/$PPID.json" \
    "$CLAUDE_CONFIG_DIR/sessions/derived.json"

# A repository whose CLAUDE.md names its session: that name.
mkdir -p "$root/named/.git" "$root/plain/.git" "$root/bare/.git"
# shellcheck disable=SC2016  # literal backticks, as Markdown has them
printf '# named\n\n- **Claude session:** `Planner` -- the owner\n' \
    > "$root/named/CLAUDE.md"
printf 'Claude session: Bare\nClaude session: Second\n' > "$root/bare/CLAUDE.md"
printf '# plain\n\nThe session: here.\n' > "$root/plain/CLAUDE.md"
cd "$root/named" || exit 1
cs -n -f "$root/none"
check_in "$out" "'-n' 'Planner'" \
    "CLAUDE.md names the session, bold label, backticks: that name"
cd "$root/bare" || exit 1
cs -n -f "$root/none"
check_in "$out" "'-n' 'Bare'" \
    "CLAUDE.md names it bare, twice: the first"
cd "$root/plain" || exit 1
cs -n -f "$root/none"
check_in "$out" "'-n' 'Plain'" \
    "CLAUDE.md without the line: the directory's name in PascalCase"
mkdir -p "$root/docs/x" "$root/mono/.git" "$root/mono/sub/x"
printf 'Claude session: Docs\n' > "$root/docs/CLAUDE.md"
printf 'Claude session: MonoSub\n' > "$root/mono/sub/CLAUDE.md"
cd "$root/docs/x" || exit 1
cs -n -f "$root/none"
check_in "$out" "cd '$root/docs' && CLAUDE_CODE_TMPDIR='$HOME/tmp' claude '-n' 'Docs'" \
    "CLAUDE.md naming a session outside git: that directory's session"
cd "$root/mono/sub/x" || exit 1
cs -n -f "$root/none"
check_in "$out" "cd '$root/mono/sub' && CLAUDE_CODE_TMPDIR='$HOME/tmp' claude '-n' 'MonoSub'" \
    "CLAUDE.md inside a repository: nearer than the repository"
cd "$top" || exit 1

# A session for a repository holding others: theirs are their own.
mkdir -p "$root/outer/.git" "$root/outer/sub" "$root/outer/nested/.git/x" \
    "$root/outer/nested/deep"
printf 'Outer %s/outer\n' "$root" > "$root/outer.table"
cd "$root/outer/sub" || exit 1
cs -f "$root/outer.table"
check_rc 0 "in a session's repository, no nearer one: exit 0"
check_eq "$(args | sed -n 2p)" Outer "no nearer repository: that session"
cd "$root/outer/nested/deep" || exit 1
cs -n -f "$root/outer.table"
check_in "$out" "'-n' 'Nested'" \
    "a repository inside a session's directory: a session of its own"
check_in "$out" "cd '$root/outer/nested'" \
    "a repository inside a session's directory: started at its top"
cd "$top" || exit 1
printf 'Alpha ~/alpha\nAlpha %s/alpha\n' "$HOME" > "$root/repeated"
cs -f "$root/repeated" Alpha
check_rc 0 "a line repeated, '~' or not: not an error"

# The session's lock, held while claude runs.
locks=$XDG_RUNTIME_DIR/claude-session
# gone NAME TEST — no lock left for NAME.
gone() {
    if [ -e "$locks/$1.lock" ]; then fail "$2"; else pass "$2"; fi
}
# bgs OUT ARG... — claude-session ARG... in the background; sets bg_pid.
bgs() {
    bg_out=$1
    shift
    # shellcheck disable=SC2086  # SH may carry options: SH='bash --posix'
    $SH "$top/bin/claude-session" "$@" > "$bg_out" 2>&1 < /dev/null &
    bg_pid=$!
}

export CLAUDE_EXIT=3
cs Beta
unset CLAUDE_EXIT
check_rc 3 "claude's exit status passed on"
gone Beta "claude exited: the session's lock released"

: > "$CLAUDE_LOG"
export CLAUDE_SLEEP=2
bgs "$root/b1.out" Beta
unset CLAUDE_SLEEP
sleep 1
run claude-session Beta < /dev/null
check_rc 3 "a session started by claude-session, not yet registered: refused, 3"
check_in "$err" "Beta is already running, pid $bg_pid" \
    "not yet registered: the running claude-session named"
run claude-session -l
check_in "$(printf '%s\n' "$out" | grep '^Beta')" "running, pid $bg_pid" \
    "-l: a session running under claude-session"
rc=0
wait "$bg_pid" || rc=$?
check_rc 0 "the first run: exit 0"
check_eq "$(grep -c '^cwd ' "$CLAUDE_LOG")" 1 "only the first run started claude"
gone Beta "the first run done: its lock released"

: > "$CLAUDE_LOG"
export CLAUDE_SLEEP=1
bgs "$root/i1.out" Inner
pid1=$bg_pid
bgs "$root/i2.out" Inner
unset CLAUDE_SLEEP
rc1=0
wait "$pid1" || rc1=$?
rc2=0
wait "$bg_pid" || rc2=$?
rc="$rc1 $rc2"
case $rc in
"0 3" | "3 0") pass "two runs of a session at once: one starts, one is refused" ;;
*) fail "two runs of a session at once: one starts, one is refused" ;;
esac
check_eq "$(grep -c '^arg Inner$' "$CLAUDE_LOG")" 1 \
    "two runs of a session at once: one claude"
check_in "$(cat "$root/i1.out" "$root/i2.out")" "Inner is already running" \
    "two runs of a session at once: the refusal said so"
gone Inner "two runs of a session at once: the lock released"

mkdir -p "$locks/Beta.lock"
printf '%s\n' "$dead" > "$locks/Beta.lock/pid"
cs Beta
check_rc 0 "a lock left by a dead run: taken over"
check_eq "$(args | sed -n 2p)" Beta "a lock left by a dead run: the session started"
gone Beta "a lock left by a dead run: released after"
# A lock whose run died and whose pid another process has since taken:
# that process, a minute old, is younger than the lock by far.
mkdir -p "$locks/Beta.lock" "$root/ps"
printf '%s\n' "$$" > "$locks/Beta.lock/pid"
printf '%s\n' "$(($(date +%s) - 86400))" > "$locks/Beta.lock/started"
export PS_DIR="$root/ps"
printf '   60\n' > "$root/ps/$$.etimes"
cs -b Beta < /dev/null
rm -f -- "$root/ps/$$.etimes"
unset PS_DIR
check_rc 0 "a lock whose pid a younger process took: taken over"
check_not_in "$err" "already running" \
    "a lock whose pid a younger process took: not taken for the session"
rm -rf -- "$locks/Beta.lock"
export CLAUDE_SLEEP=2
bgs "$root/b1.out" Beta
n=0
until [ -s "$locks/Beta.lock/started" ] || [ "$n" -ge 50 ]; do
    sleep 0.1
    n=$((n + 1))
done
started=$(cat "$locks/Beta.lock/started" 2> /dev/null) || started=
unset CLAUDE_SLEEP
wait "$bg_pid" || true
case $started in
'' | *[!0-9]*) fail "a lock taken: when, noted in it" "started: $started" ;;
*)
    if [ $(($(date +%s) - started)) -le 60 ]; then
        pass "a lock taken: when, noted in it"
    else
        fail "a lock taken: when, noted in it" "started: $started"
    fi
    ;;
esac

# Sessions under the roots, found by name.
mkdir -p "$root/repos1/thermidor-planner/.git" "$root/repos1/named" \
    "$root/repos1/plain" "$root/repos1/dup/.git" "$HOME/repos2/dup/.git" \
    "$HOME/repos2/alpha/.git" "$HOME/Repos/zed/.git"
printf 'Claude session: Foo\n' > "$root/repos1/named/CLAUDE.md"
cs -n ThermidorPlanner
check_rc 0 "a name under a root, never run: exit 0"
check_in "$out" "cd '$root/repos1/thermidor-planner' && CLAUDE_CODE_TMPDIR='$HOME/tmp' claude '-n' 'ThermidorPlanner'" \
    "a name under a root: its directory"
cs -n Foo
check_in "$out" "cd '$root/repos1/named'" \
    "a name a CLAUDE.md gives, no git: its directory"
cs -n Alpha
check_in "$out" "cd '$HOME/alpha'" "a name in the table and under a root: the table's"
cs Dup
check_rc 1 "a name two directories under the roots infer: exit 1"
check_in "$err" "Dup is inferred for several directories" \
    "a name two directories infer: said so"
check_in "$err" "$HOME/repos2/dup" \
    "a name two directories infer: both named, a '~' root expanded"
check_eq "$(cat "$CLAUDE_LOG")" "" "a name two directories infer: no claude"
# Ten or eleven, a count ending in 0 or 1, are as ambiguous as two.
for i in 0 1 2 3 4 5 6 7 8 9 10; do
    mkdir -p "$root/many/m$i"
    printf 'Claude session: Many\n' > "$root/many/m$i/CLAUDE.md"
    if [ "$i" -ge 9 ]; then
        export CLAUDE_SESSION_ROOTS="$root/many"
        cs -n Many
        check_rc 1 "a name $((i + 1)) directories under the roots infer: exit 1"
        check_in "$err" "Many is inferred for several directories" \
            "a name $((i + 1)) directories infer: said so"
    fi
done
export CLAUDE_SESSION_ROOTS="$root/repos1:~/repos2"
cs -l
check_in "$(printf '%s\n' "$out" | grep '^ThermidorPlanner')" \
    "$root/repos1/thermidor-planner" "-l: a session under a root, never run"
check_in "$(printf '%s\n' "$out" | grep '^ThermidorPlanner')" " new" \
    "-l: a session under a root, new"
check_eq "$(printf '%s\n' "$out" | grep -c '^Alpha ')" 1 \
    "-l: a session in the table, not again for its name under a root"
check_not_in "$out" Plain "-l: a directory under a root that is no session, left out"
unset CLAUDE_SESSION_ROOTS
cs -n Zed
check_in "$out" "cd '$HOME/Repos/zed'" "no roots set: ~/Repos"
export CLAUDE_SESSION_ROOTS="$root/repos1:~/repos2"

# A name found nowhere: looked for within the names known.
printf 'y\n' > "$root/answer"
cs planner < "$root/answer"
check_rc 0 "part of a name, confirmed: exit 0"
check_in "$err" "Start ThermidorPlanner ($root/repos1/thermidor-planner)? [y/N]" \
    "part of a name: asks"
check_eq "$(args | sed -n 2p)" ThermidorPlanner "part of a name, confirmed: that session"
cs -n planner < "$root/answer"
check_rc 4 "-n, part of a name: exit 4"
check_not_in "$err" "[y/N]" "-n, part of a name: nothing asked"
check_eq "$out" "" "-n, part of a name: nothing printed"
printf 'n\n' > "$root/answer"
cs planner < "$root/answer"
check_rc 4 "part of a name, declined: exit 4"
check_eq "$(cat "$CLAUDE_LOG")" "" "part of a name, declined: no claude"
cs planner < /dev/null
check_rc 4 "part of a name, no answer: exit 4"
printf 'y\n' > "$root/answer"
cs thermidorplanner:x < "$root/answer"
check_eq "$(args | sed -n 2p)" ThermidorPlanner:x \
    "a name in another case, specialised: the session, specialised"
cs dup < /dev/null
check_rc 4 "several sessions match: exit 4"
check_in "$err" "dup matches several sessions:" "several sessions match: said so"
check_in "$err" "$HOME/repos2/dup" "several sessions match: listed"
check_eq "$(cat "$CLAUDE_LOG")" "" "several sessions match: no claude"

# -b: nothing asked, a status instead.
registry "$$" Alpha
printf 's\nfix\n' > "$root/answer"
cs -b Alpha < "$root/answer"
check_rc 3 "-b, already running: exit 3"
check_not_in "$err" "[a]bort" "-b, already running: nothing asked"
check_in "$err" "Alpha is already running, pid $$" "-b, already running: said so"
check_eq "$(cat "$CLAUDE_LOG")" "" "-b, already running: no claude"
cs -b Alpha:fix2 < /dev/null
check_rc 0 "-b, a specialised session named: started"
check_eq "$(args | sed -n 2p)" Alpha:fix2 "-b, a specialised session named: that one"
rm -f -- "$CLAUDE_CONFIG_DIR/sessions/$$.json"
printf 'y\n' > "$root/answer"
cs -b planner < "$root/answer"
check_rc 4 "-b, part of a name: exit 4"
check_not_in "$err" "[y/N]" "-b, part of a name: nothing asked"
check_in "$err" "no session planner; the nearest is ThermidorPlanner ($root/repos1/thermidor-planner)" \
    "-b, part of a name: the nearest named"
check_eq "$(cat "$CLAUDE_LOG")" "" "-b, part of a name: no claude"
cs -b dup < /dev/null
check_rc 4 "-b, several names match: exit 4"
cs -b Nobody < /dev/null
check_rc 1 "-b, no name matches: exit 1"
cs -b -n ThermidorPlanner < /dev/null
check_rc 0 "-b, an exact name: exit 0"

# A name found approximately is held to the rules of one typed: a running
# NAME:LOCAL so found is refused as running, not specialised again.
registry "$$" Zork:web "$root/elsewhere"
printf 'y\nx\n' > "$root/answer"
cs zor < "$root/answer"
rm -f -- "$CLAUDE_CONFIG_DIR/sessions/$$.json"
check_rc 3 "part of a name, a running NAME:LOCAL: exit 3"
check_in "$err" "Zork:web is already running" \
    "part of a name, a running NAME:LOCAL: said so"
check_eq "$(cat "$CLAUDE_LOG")" "" \
    "part of a name, a running NAME:LOCAL: no claude"

# -t: the session started in tmux, a window of the tmux session claude.
export TMUX_LOG="$root/tmux.log" TMUX_SESSIONS="$root/tmux.sessions" \
    TMUX_PANES="$root/tmux.panes" TMUX_LIST="$root/tmux.list"
rm -f -- "$TMUX_SESSIONS"
: > "$TMUX_PANES"
: > "$TMUX_LIST"
unset TMUX TMUX_PANE
plain_path=$PATH
tx() {
    : > "$TMUX_LOG"
    cs "$@"
}

tx -n -t Beta
check_rc 0 "-n -t, no tmux server: exit 0"
check_eq "$(cat "$TMUX_LOG")" "tmux [list-panes] [-a] [-F] [#{pane_id}|#{window_id}|#{@claude-pane}|#{@claude-exit}|#{pane_dead}|#{@claude-window}]
tmux [has-session] [-t] [=claude]" "-n -t: tmux only asked, nothing made"
check_in "$out" "'tmux' 'new-session' '-d' '-s' 'claude' '-n' 'Beta' '-P' '-F' '#{window_id} #{pane_id}' " \
    "-n -t, no tmux server: the tmux session claude made, a window named Beta"
check_in "$out" "'-c' '$HOME/beta'" "-t: in the session's directory"
check_in "$out" "'-e' 'CLAUDE_CONFIG_DIR=$CLAUDE_CONFIG_DIR'" \
    "-t: CLAUDE_CONFIG_DIR, set by the caller, passed"
check_in "$out" "'-e' 'CLAUDE_CODE_TMPDIR=$HOME/tmp'" \
    "-t: CLAUDE_CODE_TMPDIR passed, ~/tmp when unset"
check_in "$out" "'-e' 'XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR'" \
    "-t: XDG_RUNTIME_DIR, where the locks are, passed"
check_in "$out" "'-e' 'CLAUDE_SESSIONS=$CLAUDE_SESSIONS' '-e' 'CLAUDE_SESSION_ROOTS=$CLAUDE_SESSION_ROOTS' '-e' 'CLAUDE_SESSION_TMUX=claude'" \
    "-t: the variables read passed to tmux"
check_in "$out" "'-b' 'Beta'" "-t: the run inside on the session's name, with -b"
check_in "$(printf '%s\n' "$out" | sed 's/-v[0-9][0-9]*/-vPID/g')" "'tmux' 'set-option' '-w' '-t' '@new' '@claude-window' 'Beta' ';' 'set-option' '-w' '-t' '@new' 'main-pane-width' '60%' ';' 'set-hook' '-w' '-t' '@new' 'pane-exited' 'select-layout -t @new'
'tmux' 'set-option' '-p' '-t' '%new' '@claude-pane' 'Beta' ';' 'select-layout' '-t' '@new' 'main-vertical'
'tmux' 'new-session' '-t' 'claude' '-s' 'claude-vPID' ';' 'set-option' 'destroy-unattached' 'on' ';' 'set-hook' 'window-unlinked' 'if -F '\''#{==:#{hook_window},@new}'\'' '\''kill-session -t =claude-vPID'\''' ';' 'select-window' '-t' '@new' ';' 'select-pane' '-t' '%new'
cd '$HOME/beta' && CLAUDE_CODE_TMPDIR='$HOME/tmp' claude '-n' 'Beta'" \
    "-n -t: the window marked, its layout, the pane marked, a view of its own attached, and the claude command the run inside would run"
export TMUX=/tmp/fake-tmux,1,0
tx -n -t Beta
unset TMUX
check_in "$out" "'tmux' 'switch-client' '-t' '%new'" \
    "-n -t, inside tmux: switched to the pane"
tx -n -d -t Beta
check_not_in "$out" "new-session' '-t'" "-n -dt: nothing gone to"
check_not_in "$out" "switch-client" "-n -dt: nothing switched to"

# tmux reads a start directory, a session's name and a window's as
# formats: a '#' doubled reads back as one.  A target is read as it is.
was=$(pwd)
mkdir -p "$root/F#Sharp/.git"
cd "$root/F#Sharp" || exit 1
tx -n -d -t
cd "$was" || exit 1
check_in "$out" "'-c' '$root/F##Sharp'" \
    "-t, a '#' in the directory: doubled for tmux"
export CLAUDE_SESSION_TMUX='Wo#Sk'
tx -n -d -t Beta
unset CLAUDE_SESSION_TMUX
check_in "$out" "'new-session' '-d' '-s' 'Wo##Sk' '-n' 'Beta'" \
    "CLAUDE_SESSION_TMUX with a '#': doubled where tmux names the session"
check_in "$(cat "$TMUX_LOG")" "[has-session] [-t] [=Wo#Sk]" \
    "CLAUDE_SESSION_TMUX with a '#': looked for as it is"
registry "$$" 'Odd#S' "$root/elsewhere"
printf 'y\nx\n' > "$root/answer"
tx -d -t odd < "$root/answer"
rm -f -- "$CLAUDE_CONFIG_DIR/sessions/$$.json"
check_in "$(cat "$TMUX_LOG")" "[-n] [Odd##S:x]" \
    "-t, a '#' in the session's name: doubled where tmux names the window"

printf 'claude\n' > "$TMUX_SESSIONS"
tx -n -t Beta
check_in "$out" "'tmux' 'new-window' '-d' '-t' '=claude:' '-n' 'Beta' " \
    "-n -t, the tmux session claude there: a window in it"
printf '%%3|@3|Beta||0|Beta\n' > "$TMUX_LIST"
tx -n -t Beta:fix.x
check_in "$out" "'tmux' 'new-window' '-d' '-a' '-t' '@3' '-n' 'Beta:fix.x' '-P' '-F' '#{window_id} #{pane_id}' " \
    "-n -t NAME:LOCAL: a window of its own, after NAME's, named after it"
check_in "$out" "'tmux' 'set-option' '-p' '-t' '%new' '@claude-pane' 'Beta:fix.x'
" "-n -t NAME:LOCAL: the pane marked with the whole name, ':' and '.' kept"
check_not_in "$out" "@claude-window" "-n -t NAME:LOCAL: its window not marked as NAME's"
check_not_in "$out" "split-window" "-n -t NAME:LOCAL: nothing split"
tx -n -s -t Beta:fix.x
check_in "$out" "'tmux' 'split-window' '-d' '-t' '@3' '-P' '-F' '#{pane_id}' " \
    "-n -s -t NAME:LOCAL: NAME's window split"
check_in "$out" "'tmux' 'set-option' '-p' '-t' '%new' '@claude-pane' 'Beta:fix.x' ';' 'select-layout' '-t' '@3' 'main-vertical'" \
    "-n -s -t NAME:LOCAL: the pane marked, the layout made again"
export CLAUDE_SESSION_LAYOUT=pane
tx -n -t Beta:fix
check_in "$out" "'tmux' 'split-window' '-d' '-t' '@3' " \
    "CLAUDE_SESSION_LAYOUT=pane: NAME's window split"
tx -n -s -w -t Beta:fix
check_in "$out" "'tmux' 'new-window' '-d' '-a' '-t' '@3' " \
    "CLAUDE_SESSION_LAYOUT=pane, -s then -w: the last given, a window"
tx -n -m -d -w -t Beta:fix
check_in "$out" "'tmux' 'new-window' '-d' '-a' '-t' '@3' " \
    "-m -w, CLAUDE_SESSION_LAYOUT=pane: -w passed to each run"
export CLAUDE_SESSION_LAYOUT=window
tx -n -w -s -t Beta:fix
check_in "$out" "'tmux' 'split-window' '-d' '-t' '@3' " \
    "CLAUDE_SESSION_LAYOUT=window, -w then -s: the last given, a pane"
tx -n -m -d -s -t Beta:fix
check_in "$out" "'tmux' 'split-window' '-d' '-t' '@3' " \
    "-m -s: -s passed to each run"
export CLAUDE_SESSION_LAYOUT=panes
tx -n -t Beta:fix
check_rc 1 "CLAUDE_SESSION_LAYOUT neither window nor pane: exit 1"
check_in "$err" "CLAUDE_SESSION_LAYOUT is window or pane, not panes" \
    "CLAUDE_SESSION_LAYOUT neither window nor pane: said so"
tx -n -s -t Beta:fix
check_rc 1 "CLAUDE_SESSION_LAYOUT wrong, -s given: refused all the same"
unset CLAUDE_SESSION_LAYOUT
tx -n -s Beta
check_rc 2 "-s without -t: a usage error"
tx -n -w Beta
check_rc 2 "-w without -t: a usage error"
tx -l -w
check_rc 2 "-l -w: a usage error"
printf '%%3|@3|Beta||0|Beta\n%%5|@5|Beta:a||0|\n%%6|@6|Betamax||0|Betamax\n' > "$TMUX_LIST"
tx -n -t Beta:b
check_in "$out" "'tmux' 'new-window' '-d' '-a' '-t' '@5' " \
    "-t NAME:LOCAL, NAME's set in two windows: after the last of them, not another NAME's"
printf '%%6|@6|Betamax||0|Betamax\n' > "$TMUX_LIST"
tx -n -t Beta:b
check_in "$out" "'tmux' 'new-window' '-d' '-t' '=claude:' '-n' 'Beta:b' " \
    "-t NAME:LOCAL, NAME in no window: a window of its own, at the end"
: > "$TMUX_LIST"
tx -n -t -N Alpha
check_in "$out" "'-b' '-N' 'Alpha'" "-t -N: the run inside starts a new conversation"
check_not_in "$out" "'--resume'" "-t -N: none resumed in the claude command"
tx -n -t -F Alpha
check_in "$out" "'-b' '-F' 'Alpha'" "-t -F: the run inside copies the conversation"
tx -t -F Beta
check_rc 1 "-t -F, no conversation: refused"
check_not_in "$(cat "$TMUX_LOG")" "list-panes" "-t -F, no conversation: refused before tmux"
config=$CLAUDE_CONFIG_DIR
unset CLAUDE_CONFIG_DIR
tx -n -t Beta
check_not_in "$out" "CLAUDE_CONFIG_DIR" \
    "-t: CLAUDE_CONFIG_DIR, unset, not passed: Claude Code would look for its account elsewhere"
export CLAUDE_CONFIG_DIR="$config"
export BUNDLER_ORIG_PATH="$PATH" PATH="$root/bundle/bin:$PATH"
tx -n -t Beta
PATH=$plain_path
unset BUNDLER_ORIG_PATH
check_in "$out" "'-e' 'PATH=$plain_path'" \
    "-t, a bundle's environment: tmux given the PATH before the bundle"

export TMUX_ERROR="error connecting to /tmp/x (Permission denied)"
tx -t Beta
unset TMUX_ERROR
check_rc 1 "-t, tmux failing: exit 1"
check_in "$err" "tmux: error connecting to /tmp/x (Permission denied)" \
    "-t, tmux failing: its message"
check_not_in "$(cat "$TMUX_LOG")" "new-" "-t, tmux failing: nothing made"
export TMUX_NEW_ERROR="no space for new pane"
tx -t Beta:x
unset TMUX_NEW_ERROR
check_rc 1 "-t, the pane not made: exit 1"
check_in "$err" "tmux: no space for new pane" "-t, the pane not made: tmux's message"
check_not_in "$(cat "$TMUX_LOG")" "tmux [set-option]" "-t, the pane not made: nothing marked"
if [ -e "$locks/.lock" ]; then
    fail "-t, the pane not made: the runs' lock released"
else
    pass "-t, the pane not made: the runs' lock released"
fi

printf '%%3|@3|Beta||0|Beta\n' > "$TMUX_LIST"
tx -t Beta
check_rc 3 "-t, its pane marked and not ended: exit 3"
check_in "$err" "Beta is starting in tmux, pane %3" \
    "-t, its pane marked and not ended: starting, said so"
check_not_in "$(cat "$TMUX_LOG")" "respawn-pane" "-t, starting: not started again"
printf '%%3|@3|Beta|5|0|Beta\n' > "$TMUX_LIST"
tx -d -t Beta
check_rc 0 "-t, its pane marked as ended: exit 0"
check_in "$(cat "$TMUX_LOG")" "tmux [respawn-pane] [-k] [-t] [%3] " \
    "-t, its pane marked as ended: started again in place"
check_in "$(cat "$TMUX_LOG")" "tmux [set-option] [-p] [-t] [%3] [-u] [@claude-exit]" \
    "-t, started again: no longer marked as ended"
check_not_in "$(cat "$TMUX_LOG")" "split-window" "-t, started again: no other pane"
printf '%%4|@3|Beta:x||0|Beta\n%%3|@3|||0|Beta\n' > "$TMUX_LIST"
tx -d -t Beta
check_in "$(cat "$TMUX_LOG")" "tmux [split-window] [-b] [-d] [-t] [%4] " \
    "-t NAME, its window kept by NAME:LOCAL: split before the first pane, as the main one"
: > "$TMUX_LIST"

export CLAUDE_SESSION_TMUX=a.b
tx -t Beta
unset CLAUDE_SESSION_TMUX
check_rc 1 "CLAUDE_SESSION_TMUX with '.': exit 1"
check_in "$err" "CLAUDE_SESSION_TMUX is a tmux session's name, without ':' or '.'" \
    "CLAUDE_SESSION_TMUX with '.': said so"
printf 'claude\nwork\n' > "$TMUX_SESSIONS"
export CLAUDE_SESSION_TMUX=work
tx -n -t Beta
unset CLAUDE_SESSION_TMUX
check_in "$out" "'new-window' '-d' '-t' '=work:'" \
    "CLAUDE_SESSION_TMUX: the tmux session the windows go in"
printf 'my claude\n' > "$TMUX_SESSIONS"
export CLAUDE_SESSION_TMUX='my claude'
tx -n -t Beta
unset CLAUDE_SESSION_TMUX
check_in "$out" "'select-window' '-t' '@new' ';' 'select-pane'" \
    "a tmux session named with a space: its window gone to"
check_in "$out" "#{==:#{hook_window},@new}" \
    "a tmux session named with a space: the view ends with that window"
tx -n -t Beta -- 'fix the build;' ';' 'a\;'
check_in "$out" "'fix the build\\;' '\\;' 'a\\\\;'" \
    "-t: a word ending in ; escaped, for tmux to pass it on whole"
rm -f -- "$TMUX_SESSIONS"

registry "$$" Beta
tx -t -b Beta
check_rc 3 "-t, running, -b: exit 3"
check_not_in "$(cat "$TMUX_LOG")" "list-panes" "-t, running: tmux not asked"
printf 'fix\n' > "$root/answer"
cs -n Beta < "$root/answer"
check_rc 3 "-n, running: exit 3"
check_not_in "$err" "[a]bort" "-n, running: nothing asked"
check_eq "$out" "" "-n, running: nothing printed"
tx -d -t Beta < "$root/answer"
check_rc 0 "-t, running, a specialised session asked for: exit 0"
check_in "$(cat "$TMUX_LOG")" "tmux [set-option] [-p] [-t] [%7] [@claude-pane] [Beta:fix]" \
    "-t, running, a specialised session asked for: started in tmux"
rm -f -- "$CLAUDE_CONFIG_DIR/sessions/$$.json"

mkdir -p "$root/tmpd"
export TMPDIR="$root/tmpd"
tx -t Beta
unset TMPDIR
check_rc 0 "-t: exit 0"
check_eq "$(tail -n 1 "$TMUX_LOG" | sed 's/-v[0-9][0-9]*/-vPID/g')" \
    "tmux [new-session] [-t] [claude] [-s] [claude-vPID] [;] [set-option] [destroy-unattached] [on] [;] [set-hook] [window-unlinked] [if -F '#{==:#{hook_window},@7}' 'kill-session -t =claude-vPID'] [;] [select-window] [-t] [@7] [;] [select-pane] [-t] [%7]" \
    "-t, outside tmux: a view of its own, on the new pane"
check_eq "$(ls -A "$root/tmpd")" "" "-t, gone to tmux: its temporary files removed"

# -a: a session running in a tmux pane gone to there.
tx -a Beta
check_rc 0 "-a, not running: exit 0"
check_not_in "$(cat "$TMUX_LOG")" "new-" "-a, not running: no tmux session made"
check_eq "$(sed -n 's/^cwd //p' "$CLAUDE_LOG")" "$HOME/beta" \
    "-a, not running: the session started here"
registry "$$" Beta
tx -a -b Beta
check_rc 3 "-a, running in no pane known, -b: exit 3"
check_in "$err" "Beta is already running, pid $$, in no tmux pane to go to" \
    "-a, running in no pane known: said so"
rm -f -- "$CLAUDE_CONFIG_DIR/sessions/$$.json"

export TMUX=/tmp/fake-tmux,1,0 TMUX_PANE=%7 CLAUDE_SLEEP=3
bgs "$root/p1.out" Beta
unset TMUX TMUX_PANE CLAUDE_SLEEP
sleep 1
check_eq "$(cat "$locks/Beta.lock/socket" "$locks/Beta.lock/pane")" \
    "/tmp/fake-tmux
%7" "in a tmux pane: the lock records the server and the pane"
printf '/tmp/fake-tmux %%7 Work @2 Beta\n' > "$TMUX_PANES"
export TMPDIR="$root/tmpd"
tx -a Beta < /dev/null
unset TMPDIR
check_rc 0 "-a, running in a pane: exit 0"
check_eq "$(ls -A "$root/tmpd")" "" \
    "-a, gone to its pane: its temporary files removed"
check_eq "$(tail -n 1 "$TMUX_LOG" | sed 's/-v[0-9][0-9]*/-vPID/g')" \
    "tmux [-S] [/tmp/fake-tmux] [new-session] [-t] [Work] [-s] [Work-vPID] [;] [set-option] [destroy-unattached] [on] [;] [set-hook] [window-unlinked] [if -F '#{==:#{hook_window},@2}' 'kill-session -t =Work-vPID'] [;] [select-window] [-t] [@2] [;] [select-pane] [-t] [%7]" \
    "-a, running in a pane, outside tmux: a view of its own, on its pane"
check_not_in "$err" "[a]bort" "-a, running in a pane: nothing asked"
check_eq "$(cat "$CLAUDE_LOG")" "" "-a, running in a pane: no claude"
tx -a -t Beta < /dev/null
check_in "$(tail -n 1 "$TMUX_LOG")" "[select-pane] [-t] [%7]" \
    "-at, running in a pane: gone to, as -a"
check_not_in "$(cat "$TMUX_LOG")" "list-panes" "-at, running in a pane: nothing made"
export TMUX=/tmp/fake-tmux,1,0
tx -a Beta
check_eq "$(tail -n 1 "$TMUX_LOG")" "tmux [-S] [/tmp/fake-tmux] [switch-client] [-t] [%7]" \
    "-a, running in a pane, inside tmux: switched to the pane"
export TMUX=/tmp/other,1,0
tx -a Beta
unset TMUX
check_rc 1 "-a, running in another tmux server: exit 1"
check_in "$err" "Beta runs in the tmux server at /tmp/fake-tmux, not this one" \
    "-a, running in another tmux server: said so"
tx -a Beta --model opus
check_rc 2 "-a, running in a pane, arguments for claude: a usage error"
check_in "$err" "arguments for claude not passed" \
    "-a, running in a pane, arguments for claude: said so"
check_not_in "$(cat "$TMUX_LOG")" "new-session" \
    "-a, running in a pane, arguments for claude: not gone to"
tx -a -N Beta
check_rc 2 "-a -N, running in a pane: a usage error"
check_in "$err" "Beta is running in tmux: no new conversation started" \
    "-a -N, running in a pane: said so"
tx -a -F Beta
check_rc 2 "-a -F, running in a pane: a usage error"
tx -n -a Beta
check_eq "$(printf '%s\n' "$out" | sed 's/-v[0-9][0-9]*/-vPID/g')" \
    "'tmux' '-S' '/tmp/fake-tmux' 'new-session' '-t' 'Work' '-s' 'Work-vPID' ';' 'set-option' 'destroy-unattached' 'on' ';' 'set-hook' 'window-unlinked' 'if -F '\''#{==:#{hook_window},@2}'\'' '\''kill-session -t =Work-vPID'\''' ';' 'select-window' '-t' '@2' ';' 'select-pane' '-t' '%7'" \
    "-n -a: the command printed"
# tmux prints a TAB of a format as '_' to a client whose locale is not
# UTF-8.
export LC_ALL=C
tx -n -a Beta
unset LC_ALL
check_rc 0 "-n -a, the C locale: exit 0"
check_in "$out" "'select-pane' '-t' '%7'" \
    "-n -a, the C locale: its pane gone to"
printf '/tmp/fake-tmux %%7 claude-v9 @2 Beta claude\n' > "$TMUX_PANES"
tx -n -a Beta
check_in "$out" "'new-session' '-t' 'claude' '-s' 'claude-v" \
    "-a, its pane found through a view: a view named and grouped after the group"
check_not_in "$out" "claude-v9-v" \
    "-a, its pane found through a view: not named after that view"
printf '/tmp/fake-tmux %%7 Work @2 Beta\n' > "$TMUX_PANES"
tx -b Beta
check_rc 3 "running in a pane, without -a: refused, as before"
printf '/tmp/fake-tmux %%7 Work @2 Other\n' > "$TMUX_PANES"
tx -a -b Beta
check_rc 3 "-a, its pane marked for another session: not gone to"
: > "$TMUX_PANES"
tx -a -b Beta
check_rc 3 "-a, its pane gone: exit 3"
check_in "$err" "in no tmux pane to go to" "-a, its pane gone: said so"
rc=0
wait "$bg_pid" || rc=$?
check_rc 0 "in a tmux pane: the run there, exit 0"
gone Beta "in a tmux pane: the lock released, its pane with it"

# -m: a set of sessions.
tx -n -m -d -t Inner :x Alpha:y
check_rc 0 "-m: exit 0"
check_eq "$(printf '%s\n' "$out" | grep -c "'set-option' '-p' '-t' '%new' '@claude-pane'")" 3 \
    "-m: each session started"
check_in "$out" "'@claude-pane' 'Inner:x'" "-m: a :LOCAL with the name before it"
check_in "$out" "'@claude-pane' 'Alpha:y'" "-m: a NAME:LOCAL as given"
tx -n -m -d -t Inner Nobody Alpha
check_rc 1 "-m, one not known: the first failure's status"
check_in "$err" "not started: Nobody (1)" "-m, one not known: said so"
check_eq "$(printf '%s\n' "$out" | grep -c "'@claude-pane'")" 2 \
    "-m, one not known: the others started"
tx -m -t Inner
check_rc 2 "-m without -d: a usage error"
tx -m -d -t Inner -x
check_rc 2 "-m, an option among the sessions: a usage error"
check_eq "$(cat "$TMUX_LOG")" "" "-m, an option among the sessions: nothing started"

# A real tmux, on a server of its own, for what the stand-in cannot show.
real_tmux=$(PATH=$ORIG_PATH command -v tmux || true)
if [ -z "$real_tmux" ]; then
    pass "skipped: no tmux here to run the sessions in"
else
    export TMUX_REAL="$real_tmux" TMUX_TMPDIR="$root/tmuxd"
    mkdir -p "$TMUX_TMPDIR"
    # rt ARG... — the real tmux, on the test's server.
    rt() {
        "$real_tmux" -f /dev/null "$@"
    }
    # until_ok TEST... — TEST, tried for up to five seconds.
    until_ok() {
        n=0
        until "$@"; do
            n=$((n + 1))
            [ "$n" -lt 50 ] || return 1
            sleep 0.1
        done
    }
    marked() {
        rt list-panes -a -F '#{@claude-pane}' 2> /dev/null | grep -qxF -- "$1"
    }
    logged() {
        grep -q '^cwd ' "$CLAUDE_LOG"
    }
    free() {
        [ ! -e "$locks/$1.lock" ]
    }
    held() {
        [ -n "$(cat "$locks/$1.lock/pane" 2> /dev/null)" ]
    }
    # A session of the test's own keeps the server up, with claude kept
    # running in the panes made after it.
    rt new-session -d -s keep sleep 600
    rt set-environment -g CLAUDE_SLEEP 600

    tx -d -t Beta
    check_rc 0 "tmux: -dt: exit 0"
    until_ok held Beta
    check_eq "$(rt list-windows -t =claude -F '#{window_name} #{@claude-window}')" \
        "Beta Beta" "tmux: a window of the tmux session claude, named and marked Beta"
    beta=$(rt list-panes -a -F '#{pane_id} #{@claude-pane}' | sed -n 's/ Beta$//p')
    check_eq "$(cat "$locks/Beta.lock/pane")" "$beta" \
        "tmux: the run inside holds the lock, in the pane marked Beta"
    until_ok logged
    check_eq "$(sed -n 's/^cwd //p' "$CLAUDE_LOG")" "$HOME/beta" \
        "tmux: claude runs in the session's directory"
    check_not_in "$(cat "$TMUX_LOG")" "destroy-unattached" "tmux: -d, nothing gone to"

    tx -d -t Beta
    check_rc 3 "tmux: -dt again, running: exit 3"
    tx -d -s -t Beta:web
    check_rc 0 "tmux: -dst NAME:LOCAL: exit 0"
    until_ok held Beta:web
    check_eq "$(rt list-panes -t "$(rt display-message -p -t "$beta" '#{window_id}')" -F '#{pane_index} #{@claude-pane}')" \
        "0 Beta
1 Beta:web" "tmux: -s NAME:LOCAL a pane beside NAME, in its window"
    w0=$(rt display-message -p -t "$beta" '#{pane_width}')
    w1=$(rt list-panes -a -F '#{@claude-pane} #{pane_width}' | sed -n 's/^Beta:web //p')
    if [ "$w0" -gt "$w1" ]; then
        pass "tmux: NAME the main pane, the wider"
    else
        fail "tmux: NAME the main pane, the wider" "widths $w0 and $w1"
    fi

    tx -a Beta
    check_rc 0 "tmux: -a, running in its pane: exit 0"
    check_in "$(cat "$TMUX_LOG")" "[select-pane] [-t] [$beta]" \
        "tmux: -a, outside tmux: a view of its own, on its pane"
    # No locale, as under env -i: tmux prints a TAB of a format as '_'.
    lang_was=${LANG-} ctype_was=${LC_CTYPE-}
    unset LANG LC_CTYPE LC_ALL
    tx -a Beta
    [ -z "$lang_was" ] || export LANG="$lang_was"
    [ -z "$ctype_was" ] || export LC_CTYPE="$ctype_was"
    check_rc 0 "tmux: -a, no locale: exit 0"
    check_in "$(cat "$TMUX_LOG")" "[select-pane] [-t] [$beta]" \
        "tmux: -a, no locale: gone to its pane"

    rt set-environment -g CLAUDE_EXIT 5
    rt set-environment -g -u CLAUDE_SLEEP
    tx -d -s -t Beta:fail
    until_ok marked Beta:fail
    fail_pane=$(rt list-panes -a -F '#{pane_id} #{@claude-pane}' | sed -n 's/ Beta:fail$//p')
    ended() {
        [ "$(rt display-message -p -t "$fail_pane" '#{@claude-exit}')" = 5 ]
    }
    if until_ok ended; then
        pass "tmux: a run failing in its pane: the pane marked as ended"
    else
        fail "tmux: a run failing in its pane: the pane marked as ended"
    fi
    rt set-environment -g -u CLAUDE_EXIT
    rt set-environment -g CLAUDE_SLEEP 600
    # The C locale: the panes read back all the same, TABs or not.
    export LC_ALL=C
    tx -d -s -t Beta:fail
    unset LC_ALL
    check_rc 0 "tmux: -dt, its pane ended, the C locale: exit 0"
    until_ok held Beta:fail
    check_eq "$(cat "$locks/Beta:fail.lock/pane")" "$fail_pane" \
        "tmux: -dt, its pane ended, the C locale: started again in that pane"
    check_eq "$(rt display-message -p -t "$fail_pane" '#{@claude-exit}')" "" \
        "tmux: started again: no longer marked as ended"

    rt kill-pane -t "$beta"
    until_ok free Beta
    tx -d -t Beta
    until_ok held Beta
    beta=$(rt list-panes -a -F '#{pane_id} #{@claude-pane}' | sed -n 's/ Beta$//p')
    check_eq "$(rt display-message -p -t "$beta" '#{pane_index} #{@claude-window}')" \
        "0 Beta" "tmux: NAME again, beside its specialised sessions: the main pane of its window"
    check_eq "$(rt list-windows -t =claude -F '#{window_name}')" "Beta" \
        "tmux: NAME again: no other window"

    tx -m -d -s -t Inner :x
    check_rc 0 "tmux: -m -s: exit 0"
    until_ok held Inner:x
    check_eq "$(rt list-windows -t =claude -F '#{window_name}' | sort)" "Beta
Inner" "tmux: -m -s: a window for the set"
    check_eq "$(rt list-panes -a -F '#{@claude-window} #{@claude-pane}' | grep '^Inner ' | sort)" \
        "Inner Inner
Inner Inner:x" "tmux: -m -s: its sessions panes of it"

    tx -m -d -t Alpha :x :y
    check_rc 0 "tmux: -m: exit 0"
    until_ok held Alpha:y
    tx -d -t Beta:z
    check_rc 0 "tmux: -dt NAME:LOCAL: exit 0"
    until_ok held Beta:z
    check_eq "$(rt list-windows -t =claude -F '#{window_name}/#{@claude-window}/#{window_panes}')" \
        "Beta/Beta/3
Beta:z//1
Inner/Inner/2
Alpha/Alpha/1
Alpha:x//1
Alpha:y//1" "tmux: NAME:LOCAL a window of its own, unmarked, after its set's last, in order"
    zpane=$(rt list-panes -a -F '#{pane_id} #{@claude-pane}' | sed -n 's/ Beta:z$//p')
    check_eq "$(cat "$locks/Beta:z.lock/pane")" "$zpane" \
        "tmux: NAME:LOCAL in its window: the run inside holds the lock there"
    rt break-pane -d -s "$(rt list-panes -a -F '#{pane_id} #{@claude-pane}' | sed -n 's/ Beta:web$//p')"
    tx -a Beta:web
    check_rc 0 "tmux: -a, a pane moved by hand: exit 0"
    check_in "$(tail -n 1 "$TMUX_LOG")" "[select-pane] [-t] [$(cat "$locks/Beta:web.lock/pane")]" \
        "tmux: -a, a pane moved by hand: gone to where it is"

    tx -d -t Beta:semi -- 'fix the build;' ';' rename-window INJECTED
    check_rc 0 "tmux: words ending in ;: exit 0"
    until_ok logged
    check_eq "$(args | tail -n 4)" "fix the build;
;
rename-window
INJECTED" "tmux: words ending in ;: claude gets them whole"
    check_not_in "$(rt list-windows -a -F '#{window_name}')" INJECTED \
        "tmux: words ending in ;: none run as a tmux command"

    cd "$root/F#Sharp" || exit 1
    tx -d -t
    cd "$was" || exit 1
    check_rc 0 "tmux: -dt, a '#' in the directory: exit 0"
    if until_ok held FSharp; then
        pass "tmux: -dt, a '#' in the directory: the session it infers runs"
    else
        fail "tmux: -dt, a '#' in the directory: the session it infers runs"
    fi
    until_ok logged
    check_eq "$(sed -n 's/^cwd //p' "$CLAUDE_LOG")" "$root/F#Sharp" \
        "tmux: -dt, a '#' in the directory: the pane starts there"

    rt kill-server 2> /dev/null
    unset TMUX_REAL TMUX_TMPDIR
fi

# Copies, not links: an absolute link is resolved against the native
# root from the Linux userland, where these binaries are not.
mkdir -p "$root/notmux"
case $SH in
/*) ;;
*) cp -- "$(command -v "${SH%% *}")" "$root/notmux/${SH%% *}" ;;
esac
for t in sed cat; do
    cp -- "$(command -v "$t")" "$root/notmux/$t"
done
# shellcheck disable=SC2123  # tmux is what this PATH lacks
PATH="$root/notmux"
tx -a Beta
PATH=$plain_path
check_rc 1 "-a without tmux: exit 1"
check_in "$err" "no tmux, which -a and -t need" "-a without tmux: said so"

for o in -a -b -d -F -m -N -n -t; do
    cs -l "$o"
    check_rc 2 "-l $o: a usage error"
done
cs -t -a -n Beta
check_rc 0 "-a and -t together: allowed"

cs -h
check_rc 0 "-h: exit 0"
cs -x
check_rc 2 "an unknown option: a usage error"
cs -l Alpha
check_rc 2 "-l with a name: a usage error"

finish
