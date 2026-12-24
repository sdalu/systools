# Design

Why systools is shaped the way it is.


## POSIX sh, and nothing to install first

The tools run on whatever FreeBSD or Linux host needs them -- a file
server's cron, a laptop, a box with no compiler -- so they are written for
`/bin/sh` and the base utilities, and the only extra a tool needs is the
one its job is about (`zfs`, `curl`, `ssh`). A tool runs from `bin/` in
place; `make install` copies it, and `make install-links` symlinks it for
work on the tree. A script that ever needs shared code would find it at
`bin/../lib/systools/`, a layout `make install` reproduces under the
prefix; none does today.

Ruby was the alternative, and is not used: it would need an interpreter
and gems on every host. `caldav` and `carddav` are the exception, by the
user's decision: they were Ruby clients of 2000 lines between them,
whose job -- WebDAV's XML, iCalendar and vCard folded lines and escapes,
DNS SRV discovery, an `$EDITOR` round trip with conditional writes --
wants a parser and an HTTP client that sh does not have, and which
change events and mail invitations, so a rewrite would have risked
working tools for no gain to the user. They came over as they were,
given `#!/usr/bin/env ruby` for Linux, the exit statuses the other tools
use (they had usage errors on 1 and failures on 2), and `carddav` the
network errors `caldav` already caught. They run only where a calendar
is used, a desktop, not on every host the sh tools serve.

`mail-reports` is Ruby by the same kind of decision: the user chose an
in-house tool over dmarcts-report-parser, after a review. Its job is
MIME, zip, gzip, XML, JSON and a MariaDB client, none of which sh has,
and it runs on one host, the mail server, which has Ruby already.


## Portability rules the scripts keep

One script, two userlands, and several shells (FreeBSD sh, dash, bash):

- **sbin on PATH.** A script that calls `zfs`, `route`, `ip` or `idprio`
  appends the sbin directories holding them to `PATH`. FreeBSD's cron
  and login `PATH` include sbin, but Debian's cron runs jobs with
  `/usr/bin:/bin` and its `/etc/profile` leaves sbin out for anyone but
  root. Appending, not prepending, keeps a caller's own choice first.
- **Dates by arithmetic, not by `date`.** Date math has no flag common to
  BSD `date` (`-v`) and GNU `date` (`-d`), and awk's `mktime` is gawk's
  alone. `zfs-snapshot` therefore converts between dates and day numbers
  in `$(( ))` (Howard Hinnant's civil-calendar algorithms) and asks
  `date` for nothing but today, `+%Y-%m-%d`.
- **Plain POSIX tools.** `uname -n`, not `hostname`, which minimal Linux
  installs leave out. `[ \t]` in awk regexes, not `[[:space:]]`, which
  mawk before 1.3.4 does not know.
- **No `VAR=value` before a function call.** POSIX leaves unspecified
  whether such an assignment reaches the function's commands, and
  FreeBSD sh does not export it. The assignment goes on the command
  inside the function (`MESSAGE=$1 awk ...`), or is exported.
- **`local`** is the one extension used: every target shell has it.


## low-priority: try a wrapper before using it

Each scheduling tool is first run on `true`; one that is missing or
refused is dropped and the command runs under what remains, down to plain
`nice`. Asking the tool is the only test that covers every reason it may
refuse -- a sysctl, root, a jail, a container's seccomp filter -- where
checking the sysctl and the uid would cover two of them.


## zfs-snapshot: what expires, and when

Run daily, it takes `dataset@YYYY-MM-DD`, then expires the snapshots a
week old unless they are a Sunday's, and every snapshot six months old.
So weekday snapshots live a week and Sunday ones six months.

Two marks move with the date, one a week back and one six months back,
and a run expires the dates each mark has passed since the last run:
with `last` the last run and `today` this one, every date after
`last` - 7 days up to `today` - 7 days that is not a Sunday, and every
date after `last` - 6 months up to `today` - 6 months. The last run is
read from the pool, not from a state file: it is the newest snapshot of
the dataset itself named after a real date before today. A snapshot
with any other name, or dated today or later, is neither a run nor
anything to expire. Without one, the day before stands for it.

Walking from the last run is what makes a missed day harmless: the host
was off, cron skipped, and the next run expires what that day would
have, however long the gap. Stopping at the last run's marks is as
deliberate. What lies before them was that run's to expire, so a dated
snapshot still there is one somebody kept, and a rule destroying
everything older than the marks would take years of kept snapshots with
it.

The catch-up is capped: only a last run at most `-g` days back (6 by
default) is walked from; further back, the run expires as from the day
before and says on stderr which days it left. A dated snapshot alone
cannot tell a missed week from a dataset this job never ran on: a
replica received by `zfs recv`, a history kept by hand, a date set
ahead by `-p` or a wrong clock. Measured on a backup host holding such
replicas (2026-12-20), the uncapped walk would have destroyed snapshots
on each of its 36 dated datasets, back to the only one some had, from
2008; the daily rule destroyed none. Six is also the largest gap that
keeps the week's mark before the last run, so a run never destroys the
snapshot it took for the last run, and `-g` goes no higher: above, a
second run the same day would count from an older snapshot and destroy
what the first rightly kept.

A run counts from a snapshot only when it is marked, the user property
`systools:expired=yes` set once that run's destroys were all done. A
dated snapshot alone does not say its run finished: one taken by hand,
or a run that died after `zfs snapshot` or had a destroy fail, would
otherwise move the last run forward and leave its day's share undone
for good. Unmarked, the next run counts from the one before and does
it, a failed destroy tried again. The mark lives on the snapshot it
describes, so it needs no state file and goes with it; snapshots taken
before the mark existed have none, and the first run counts from
yesterday, as the rule always did. Only a value set on the snapshot
counts (`zfs get -s local`), exactly `yes` or `recursive`: user
properties inherit, and one set on the dataset would mark every
snapshot under it. A run with `-r` marks `recursive` and counts only
from such a mark, so a run without `-r` in between cannot pass for
having done the descendants' share. A rerun on a marked day clears the
mark before destroying, so a destroy failing then leaves the day to
the next run as on the first.

Under `-p` no snapshot is taken, so the dataset's newest dated one
stands as the replacement, and a run that would destroy it is refused.

Every guard reads its facts in a way whose failure cannot pass for
"nothing there": names are sorted with the sort's status checked, and
filtered by the shell, not by a filter in a pipeline whose status is
the last command's; a line count is a shell test. And the dataset is
refused unless given by the name zfs reports: a mountpoint names it to
`zfs list`, but no snapshot name begins with it, so a run would match
nothing and report all done.

With `-r` the destroys reach the descendants, each snapshot by its
name, so that one a descendant still holds goes even when the
dataset's own is gone. Before anything goes, each descendant must hold
the dataset's replacement, today's snapshot or under `-p` its newest
dated one: a parent snapshot taken by an earlier run without `-r`
makes the run skip `zfs snapshot -r`, and would otherwise let the
children's old snapshots expire with no replacement. `-n` checks the
same, so that it shows what the run would do.
Whether a snapshot is there to destroy is read from one listing with a
shell test, not asked of zfs or grep each time: a failing call would
pass for "none there" and leave the snapshot for ever.

"Six months before" clamps the day to the target month (31 August minus
six months is 28 February), so consecutive days do not map to
consecutive days: 2026-02-28 maps to 2025-08-28 and 2026-03-01 to
2025-09-01. The six-month walk therefore covers every date the mark has
passed, not one date per day, and nothing falls between two runs.

If the snapshots cannot be listed the last run is unknown, and the run
fails without expiring anything.

The snapshot comes first, and if it fails nothing expires, so an old
snapshot never goes before its replacement exists. A snapshot already
taken today is not an error, so a re-run is harmless. A destroy is tried
only for a snapshot that exists.

`-p DATE` prunes only: it runs DATE's expiries and takes no snapshot. A
replay of a missed day that took one would name today's data after
that day, and a Sunday's would be kept six months as that day's. The
day a test needs is given through date(1) instead, by a stand-in in
`tests/fake`.

There is one rule and no profile option: an option choosing among one
value chose nothing. Profiles of their own (other periods, other
counts) would come back as an option, under a letter `-p` no longer
offers.


## zfs-prune-snapshots: one range per dataset

The snapshots of each dataset are listed newest first, and everything
from the oldest through the (N+1)-th newest goes in one
`zfs destroy dataset@%snapshot`. Newest first is `-S createtxg`, not
`-S creation`: the range runs in createtxg order, and creation time has
one-second resolution, a tie listing the older snapshot first (OpenZFS
`cmd/zfs/zfs_iter.c` falls back to ascending createtxg, unreversed). Two
snapshots of one second then put the cut past the newest, and with
`-k 1` the range took every snapshot. One call per dataset, rather than one
per snapshot, keeps a prune of hundreds of snapshots to one command and
one failure to report. With `-r`, every descendant is pruned as its own
dataset and keeps its own N.


## zfs-send-account: a puller that can read and nothing more

The backup host's syncoid logs in as an unprivileged account, not as
root. The key it holds is the one secret on that host that reaches
this one, and a stolen key is worth what the account can do: with
root, everything; with `zfs-send-account`'s account, a read of the
delegated datasets. It can neither write, destroy nor reach anything
else through ZFS, and it holds no sudo to pivot through. With
`-p send:raw` an encrypted dataset leaves only as ciphertext, so the
stolen key reads no plaintext of it either. Which send permissions
exist depends on the OpenZFS release (`send:encrypted` is in 2.4.4, not
in 2.4.2), so `-p` is checked against the table the local `zfs allow`
prints, not a list written here that one release or the next would
make wrong.

No `snapshot`, `destroy` or `mount` is delegated: the source host
takes its own snapshots (`zfs-snapshot`), and syncoid with
`--no-sync-snap` ships those rather than making its own, so it has
nothing to create or clean up here. `hold` and `release` let it pin a
snapshot while it sends, and `bookmark` lets `--create-bookmark` keep
an incremental base that survives the snapshot's expiry. A permission
found beyond these is named but not removed: something else may need
it, and taking a grant away is a decision for whoever made it.

`-f` is mandatory, and its `from=` goes on every key with `restrict`:
without it the key works from anywhere, and the datasets are open to
whoever copies it. `restrict` takes away forwarding and a terminal;
the sshd `Match` block the man page recommends narrows the session
again, on the side this tool leaves to the administrator. For the same
reason `-f` refuses what would bring the anywhere back: a wildcard
(`*`, `?`) and a block of prefix length 0 (`0.0.0.0/0`, `::/0`).

A run is declarative: its arguments state the account's whole state,
every key it takes and every dataset it may send, and the run
converges to that, reading first and changing only what differs. A
rerun is then the update -- a second puller, a rotated key, `-p
send:raw`, a dataset dropped -- with nothing to remember about what an
earlier run did, and a second identical run reports nothing to change.
The alternative, a tool that only adds, leaves behind the key that was
rotated out and the delegation on the dataset that was dropped, the
very grants a stolen key would use. So `authorized_keys` is the tool's
whole file (the account is the puller's alone), and on the datasets not
given the six permissions it manages, held directly, are taken back. A
permission beyond those six is named and never removed: something else
may need it, and taking it away is a decision for whoever granted it.
The same holds for one of the six granted to everyone or to a group
the account is in: the account holds it, but the grant is not its own,
so it is named and left.

The empty set is refused, not converged to: no `-k` would empty
`authorized_keys` and no dataset would take every delegation back, and
either is far likelier a slip on the command line than a wish. Taking
the account down is a separate act, left to the administrator.

The account is made by each system's own tool, `pw useradd` or
`useradd --system`, and an existing one is never modified: an account
someone else made is theirs to change. Nor is it used unless it is
this tool's, marked by the comment given at its creation, not uid 0,
and owning its home: otherwise `-u root` or `-u daemon` would rewrite
`/root/.ssh/authorized_keys`. An account made by hand is adopted by
giving it the comment, an act of the administrator's, not a flag.

The home belongs to the account, which can swap any path in it for a
link between a check and a write. So root does nothing there but list:
the read, the comparison's input, the temporary file, the modes and
the rename all run as the account (`su -m` on FreeBSD, whose base has
no `setpriv`; `setpriv` on Linux), from `/`, the paths passed in the
environment. A link it plants then leads only where it could write
anyway. A path it does not own is refused rather than given to it,
since that chown would be root writing under the home again.

All the refusals come before the first change, so a refused run leaves
nothing half made.


## pushover: what reaches curl, and how

The tokens are written to curl's stdin as a config (`curl -K -`), so they
never appear in a process listing. Since they are written into quoted
config lines, a token must be letters and digits only; anything else is
refused rather than escaped. The message and title go as
`--data-urlencode name=value`, a form curl never reads as a file name --
unlike `-F`, which would upload `/etc/passwd` for a message starting with
`@/etc/passwd`.

`~/.pushover` is read by a small awk parser for the two-level
`section: / name: value` layout it uses, rather than through a YAML
library, which would bring back the interpreter the tools avoid.


## screen-mirror: one probe, then one xrandr call

Every question -- which outputs are connected, which is primary, what
modes each lists -- is answered from a single `xrandr --query` kept in a
temporary file, so all the answers describe the same instant; and the
whole change is then one `xrandr` call, so the screens never pass
through a half-applied layout. Why the largest common mode rather than
`--auto`, and when it scales instead, is in the script's header, next to
the code that does it.


## term-title: to the terminal, and back again

The sequences are written to `/dev/tty`, not to stdout, so a tool whose
output is redirected -- `term-title -e make > build.log` -- never puts
escape codes into the file; stdout is the fallback when there is no
terminal, and `-o` names a file outright. `-e` restores the previous
title from the terminal's own title stack (`CSI 22 t` to save,
`CSI 23 t` to restore) rather than from a title read back, because
reading a title back is a query most terminals refuse to answer. The
restore runs from the EXIT trap, so Ctrl-C restores too.


## vpn-status: dead is not the same as unknown

A WireGuard tunnel is marked dead when it has a peer set with
`PersistentKeepalive` and no peer has handshaken for three minutes plus
that interval: a peer carrying traffic re-handshakes every two minutes,
and keepalive is traffic. A tunnel without keepalive is not judged: idle,
it stops handshaking, and the first version marked a healthy, idle
Mullvad tunnel dead for exactly that. When
`wg` cannot be asked at all -- Linux answers only root -- the tunnel is
not marked: a status bar run as a user would otherwise show every tunnel
dead. The labels are what an operator already wrote down somewhere: the
interface description (or Linux alias), openconnect's `--authgroup`, the
server on a tun owner's command line, a peer's endpoint; nothing is kept
in a file of the script's own.


## transcribe and vocalise: one copy each, kept identical

Both talk to OVHcloud AI Endpoints and share their credential code: the
token lookup (environment, token file, `~/.authinfo`, aichat's config),
its hand-off to curl, and a few helpers. Every tool here is a single file
that runs on its own -- it can be copied to a server alone -- so rather
than a shared library each keeps a copy, and `make check-shared` fails as
soon as the copies differ. The token is written into a curl config line
between double quotes, where a quote or a backslash would end the value
early and leave the rest to be read as curl options, so a token outside a
bearer token's alphabet (RFC 6750) is refused rather than escaped.


## screen-extend: probe again, then check it took

`screen-mirror` asks once and changes everything in one call, so the
screens never pass through a half-applied layout. `screen-extend` keeps
the one call but not the one probe, because it runs at the moment a dock
is plugged in or wakes up, when its outputs are still appearing: it asks
twice, a settling second apart, and lays out from the second answer.
After the call it reads the layout back and compares every output's
geometry, and applies it again, up to three times, because a waking dock
can drop the request while xrandr still reports success.

The external output is the first other connected one that lists a mode,
not merely the first connected: a port that says connected but has no
EDID has nothing to drive, and choosing it would leave the real screen
dark. Positions are worked out and given explicitly rather than with
`--below` and the like, and every output set on gets `--scale 1x1`, so
the result depends neither on the mode nor on the scaling an output was
left in, and `screen-mirror -k` is undone. An output that is on keeps
its rotation and is placed by the area it then covers; one that is off
comes on unturned; `-m` names the mode, not the turned area.

An output left over from an undock is found by its geometry anywhere on
its line, not in the third field: xrandr writes `primary` before the
geometry, and the output left over is precisely the one the docked
layout made primary.

`-s` lays the panel out alone with an external screen still connected,
which a caller's "undocked" policy needs when it disagrees with what is
plugged in (a direct HDMI cable, the dock on battery). It is an option
here rather than an `xrandr --off` in the caller because only
screen-extend knows which outputs it would otherwise light, and its
read-back covers the result either way.


## shrink-pdf: never worse than the input

Ghostscript writes to a temporary file, and only then is the smaller of
that and the input copied to the output, so a failed run leaves an
existing output as it was, and a "shrunk" file larger than the original
is never kept. The copy is `cat`, not `mv`: a new file gets the umask's
mode rather than the temporary file's 0600, and an existing one keeps its
own. Writing the output over the input is refused outright, symlinks
included, because Ghostscript would read the file it is truncating.
Ghostscript has no `--`, reads an argument starting with `@` as a file
of arguments, and opens a name starting with `%` as a device -- with
`%pipe%CMD` running CMD, `-dSAFER` or not. So every relative input is
passed with `./` before it, as vocalise does, rather than only the names
whose first character is known to be dangerous today: `-x.pdf` reaches
it as `./-x.pdf`, `%pipe%cmd` as `./%pipe%cmd`. pdf2jpg hands its input
to gs the same way.


## is-docked: three signals, read where each system keeps them

A USB-C dock does not announce itself: nothing in the USB tree says
"dock", only the hubs and the network adapter it carries. So docked is
inferred from three things a dock provides at once -- external power, a
USB network interface, an external screen -- and each is read where the
system keeps it. FreeBSD has `hw.acpi.acline`, the `ue` interfaces every
USB ethernet driver attaches as, and the connector status drm-kmod
publishes as `sys.class.drm.card<N>-<connector>.status` sysctls, under
the names Linux uses. `drm_info` reads the same driver, so it adds a
dependency and nothing else -- and its outputs are a box-drawn tree, or
JSON that wants `jq`. `xrandr` remains for an X server whose driver is
not drm-kmod. Linux keeps all three in sysfs and needs no tool at all; a
USB power supply counts there, because a USB-C dock powers the laptop
over USB rather than through a Mains adapter. `acpi_dock(4)` was not
used: it covers only ACPI docking stations (`_DCK`), not USB-C docks.
Internal panels -- eDP, LVDS and DSI -- never count as the external
screen.

On FreeBSD the interface is looked for first in the `dock` interface
group, then as a `ue` one by its driver name (`ifconfig -D`), not its
interface name. Matching `ue*` names broke as soon as rc.conf renamed
the dock's interface `dock0`. The group is the user's own statement of
which interface is the dock's, and the only way a Thunderbolt dock's
PCIe NIC can count; the driver name keeps a host that sets no group
working. `net.ue.<N>` sysctls were not used: they say a `ue` exists, not
which interface it now is, and `-v` names it.


## do-screenshot: the mode is an argument, the menu a fallback

The `~/bin` script it replaces always went through a rofi menu wrapper
of the user's own (`~/.config/rofi/rofi-menu.sh`) and refused to start
without it. The mode is now an argument, so a key binding can name it
outright, and the menu is plain `rofi -dmenu`, asked only when no mode
is given. Only `maim` is required: the clipboard and the notification
are what follow a screenshot, not the screenshot itself, so without
`xclip` or `notify-send` it says what it skipped and still succeeds. A
capture that fails -- an area selection cancelled -- or that a signal
interrupts removes the file maim may have left, so a failure never
leaves an empty PNG behind.

The look that wrapper gave the menu came back as two options rather
than as the wrapper: `-t` hands rofi a theme, and `-i` four icons put
before the entries. Everything else the wrapper passed on the command
line -- the window size, the listview, mouse selection, the monitor --
is what a `.rasi` theme can hold itself, so the tool passes the theme
alone and knows nothing of its layout. The icons stay an option of
their own: they are glyphs of the theme's icon font, which the theme
cannot attach to entries, and rofi's per-row icons
(`entry\0icon\x1fname`) were rejected because they come from the
desktop's icon theme, not that font, and show only with `show-icons`.


## vorbis-edit: write back only an edit that was made

The comments are written back only when the editor exits 0 and the file
differs from what was listed: `vorbiscomment -w` rewrites the whole Ogg
file, so an edit abandoned or a file opened and closed costs nothing.
Should that write fail, the temporary file holding the edit is kept and
named, rather than removed with the edit in it.


## where-am-i: places from the configuration, hooks kept for rules

The `~/bin` script it replaces named its places in a `case` and read
`wlan0` and `net0` by name. The places are now configuration, one
`place ssid` line each, because they are the user's facts and not the
tool's; the SSID is the rest of the line, as an SSID may hold spaces.
The wireless interfaces are found rather than named -- the wlan group
on FreeBSD, `/sys/class/net/*/wireless` on Linux -- and the first one
associated decides. `wired_facts` (the default route's interface, its
address, a lagg or bond's active port) and `external_view` (Mullvad's
view of the exit address) are kept although no rule reads them yet:
they are where a rule on the wired network or the exit point starts,
by the user's decision, and are not dead code to prune. `-v` reports
the wired facts so they are exercised; the outside view is not fetched
until a rule needs it, since it is a request to a third party.

The wired rules came when a dock began to turn the Wi-Fi off: with no
SSID every place was unknown. Two keys, both the user's choice. The
gateway's MAC names the network itself, whichever port reaches it; the
interface (a lagg's active port, else the route's) names a dock that
stays in one place, and so also a jack the gateway's MAC cannot tell
apart. The subnet was rejected: 192.168.1.0/24 is every router's
default. The MAC is read from the ARP table rather than probed for, so
the tool sends nothing on the network. A line's kind is its second
word, so the existing `place ssid` lines read as before; `ssid` is
there for the SSID that starts with a keyword.


## default-gateway: the route in use

It asks the routing table the way each system answers best --
`route -n get default` on FreeBSD, `ip route show default` on Linux --
and takes the first route listed, which is the one in use. A route
without a gateway (a tunnel) prints its interface in the gateway's
place, so the output always has the same columns. Linux omits the
`%interface` of a link-local gateway and FreeBSD includes it; it is
added, so the output is usable as is on both.


## mullvad-relays: a cache, and JSON read by awk

The list (about 300 KB) is downloaded at most once a day and kept, so a
query is answered at once and does not ask Mullvad again. A download
that fails, or does not parse as a relay list, leaves the cache in
place, and the old list is used after a warning: a stale list of
relays is still useful, whereas an error page is not. The download
lands beside the cache and is renamed over it, so a reader never sees
half a file. Without curl it falls back on FreeBSD's `fetch(1)`, which
is enough for a GET, so it works on a FreeBSD base system as it is.

The JSON is parsed by awk rather than by `jq`, keeping to the one tool
the job is about (as `is-docked` and `pushover` do). Splitting the
document on its double quotes leaves pieces that are, in turn,
structure and string contents, so only the short structural pieces are
scanned character by character, and the whole list parses in a fraction
of a second. It reads any layout of the list's own shape, an array of
flat objects, nested values flattened into a single field, rather than
any JSON whatsoever. awk runs under `LC_ALL=C`, so every awk counts bytes
the same way, and the table pads a UTF-8 name by its characters, its
continuation bytes discounted.


## wireguard-peers and postfix-queue: an error, never a zero

Both feed telegraf's exec input, whose dashboards read their measurement
and field names, so their output is the one the helpers they replace
printed, byte for byte, and the suite pins it. What changed is failure:
those helpers ran `wg` and `postqueue | jq` inside pipelines, where the
shell sees only the last command's status, and printed zeros when the
first failed -- an empty queue, a peer that never handshook, recorded as
real values. Each command's output is now captured and its status
checked on its own; what could not be read prints no line, the reason
goes to stderr, and the exit status is 1, which telegraf records as an
error. `wireguard-peers` still prints the devices it could read.

The handshake becomes nanoseconds by appending nine zeros to the
seconds rather than by multiplying in awk, whose numbers are doubles and
would round a product near 2e18. `postfix-queue` keeps `jq` for
`postqueue -j`'s one object per line: the listing carries free text
(delay reasons, addresses), and a field read by sed or awk out of a JSON
line could be matched inside one. Like every tool's own dependency it is
named in the README and not declared by the port. They append the
directories `wg`, `postqueue` and `jq` live in to `PATH`, as the sbin
rule above does, since a daemon's own `PATH` may lack them.


## The FreeBSD port: in the tree, a snapshot, and few dependencies

The port lives in `ports/sysutils/systools`, as `optique` keeps its own,
so that its plist changes with the tools; `make check` holds it to
`bin/` and `man/`, since `check-plist` runs only in a port build, which
nobody does on every change. With no releases to fetch, it pins one
pushed commit of `main` and takes that commit's date as its version.
It declares no dependency for the sh tools: they need only what their
own job is about and say so when it is missing, so a package that
pulled in everything any tool can use -- X11, Ghostscript, ffmpeg --
would install a desktop on a file server. The Ruby tools are the
exception, behind the DAV and REPORTS options, because without Ruby and
their gems they cannot start at all. REPORTS is off by default: it pulls
in a MariaDB client, which only the mail server wants.


## caldav and carddav: tested against a server of the suite's own

They talk HTTP through Ruby's own client, not through `curl`, so no
stand-in on `PATH` can answer them. `tests/dav-server.rb` is a small
CalDAV and CardDAV server on 127.0.0.1, in Ruby's standard library
alone, whose collections and resources are directories and files under
the test's temporary directory: a test sets the calendar up as files,
runs the tool with `-U` pointing there, and reads the files back, and
the server logs each request with its credentials and its `If-Match`,
so a test sees that a change was conditional. It answers what the
tools send and no more -- no recurrence is expanded, a time-range is
read as UTC -- which leaves Cyrus's own behaviour, implicit scheduling
above all, unchecked.

In the gate they are parsed by `ruby -wc`, a warning failing it, and
left out of shellcheck; RuboCop is not part of it, since the house
configuration finds some 230 offences in them, nearly all of size and
of their global options, which a refactor of working code would be the
only cure for.


## The suite: stand-ins on PATH

`make tests` runs each tool unchanged, with `tests/fake/` first on
`PATH`. A stand-in records what it was asked and answers what the test
set up: `zfs` keeps a pool in a file, `uname` answers whichever platform
a test names, so both branches of a tool are tested on either system.
`tests/lib.sh` refuses to run if any stand-in does not resolve, because
the tool behind the missing one is the real `zfs`, which destroys
snapshots. Every refusal a tool makes is tested with the check that
nothing was touched beside it.


## Man pages: written, and held to the scripts

Each tool has an mdoc page in `man/`, the way `mail-imap` keeps its
own: mdoc because it is FreeBSD's native format and `mandoc -Tlint`
can check it, where `man(7)` leaves layout to the writer. The pages
are written rather than generated from the header comments, because a
reference wants examples, an exit-status list and caveats that a
header comment would carry badly; the header stays as a summary. A
page written by hand drifts, so `tests/check-man.sh` holds every page
to its script: the options of its SYNOPSIS and of its OPTIONS list must
be exactly those the script takes, read from its `getopts` -- or, for
the Ruby tools, from its OptionParser, long names included. What an
option does is not checked, only that it is there. The lint drops what
depends on the pages the host has installed -- a page referred to that
is not there, an index out of date: whether `curl(1)` is installed is a
fact about the host, not about the page.


## claude-session: the script names the session, not the model

A session started in the wrong directory loads that repository's
`CLAUDE.md` and memory and takes itself for its owner; one did, and
edited another repository's files. So the session's name and directory
are settled before `claude` starts, where no model can talk itself past
them.

The name is inferred, not looked up: from the nearest directory up whose
`CLAUDE.md` has a line `Claude session: NAME`, else from the nearest git
repository, in PascalCase, the form the hand-written names took. The
`CLAUDE.md` line comes first because it is also what a session started
with plain `claude` reads to learn whose repository it is in, so the
two cannot disagree. A table of `NAME DIR` lines overrides the
inference and serves where there is none -- a directory that is no
repository -- but is never written: a first version added each new
repository to it, and the user preferred the name to live with the
repository. The deeper of the two wins, ties going to the table, so a
line for a home directory kept in git does not take the repositories
under it. An inferred name the table gives another directory is
refused rather than guessed at.

Started by name from elsewhere, a session's directory is the table's,
else that of the running session of that name in Claude Code's registry,
else the directory just under a root (`~/Repos` by default) whose
inferred name it is, else the `cwd` of the newest conversation so
titled. Scanning the roots costs milliseconds and needs no state, and
finds a repository never started; remembering where sessions started
was the alternative, and would not have found that one. The
conversations come last since searching every transcript takes over a
second here. A name found nowhere is looked for, case aside, within
the names known, and the one session holding it started only once
confirmed: a guess is offered, never acted on. With `-b`, for scripts, nothing
is asked: where a question would be, the run fails, with 3 for a
session already running and 4 for a name not exact, so a script can
tell what to do next without reading the message.

A conversation is resumed by its id, found as the newest transcript of
the directory whose latest title is the session's name, rather than by
`--continue`, which takes the newest of the directory whatever its
name: several sessions can share a directory, and `--continue` would
hand one of them another's conversation. All of this is read from
Claude Code's own files with grep and sed rather than `jq`, which would
be the one extra a tool here does not need for its job; the price is
that a change of their format breaks the tool, as the README says.

Resuming is the default, and `-N` the exception, because the tool is
there to come back to one conversation per session: forgetting an
opt-in `-r` would start a fresh one, which would then be the newest so
titled, and every later run would resume it, the real history out of
reach with nothing said. A new conversation is asked for, and becomes
the one resumed next. `-N` with `-a` is refused when it would go to a
pane, as arguments for claude are: the conversation there is the one
running, not a new one. `-F` is the middle way, claude's
`--fork-session`: the history kept, in a conversation of its own. Being
named like the session, the copy is the newest so titled and the one
resumed next, as a new one would be; the original stays as it was, to
be found by its id. With nothing to copy it refuses rather than start
a new conversation, which is what `-N` is for; that is known before
tmux, so the refusal comes in the terminal at hand, not in a pane.

A session already running is not simply refused: the answer offered is
a specialised session `NAME:LOCAL`, named so that it is plainly a second
session in NAME's directory, rather than a second copy of NAME, which
would take itself for the owner. It is told that it is under NAME's
control, not merely to coordinate with it: NAME owns the directory and
directs the work done in it, so the specialised session takes NAME's
requests as it takes the user's, asks before touching NAME's work and
waits for the answer, and reports to it at the end. It stays within its
own permissions, and the user outranks NAME: a peer's message is not
the user's approval, as Claude Code itself holds. The
script cannot tell NAME itself -- there is no command to send a session
a message -- and NAME's prompt was fixed when it started, so the
specialised session is told to do it: by SendMessage, named in the
prompt with its address, since "message it" alone was left undone; once
before its first change, with what it was asked, so that NAME learns it
exists; before touching NAME's work; and at the end, with what it
changed and left undone. The
question is read from standard input, so a script answers it, or skips
it by naming `NAME:LOCAL` outright.

Claude Code registers a session only a second or so after it starts, so
the script cannot rely on that registry alone to refuse a second copy:
two runs started together would both find the name free. So
`claude-session` does not `exec` claude but waits for it, holding
`NAME.lock`, a directory with its own pid, in `$XDG_RUNTIME_DIR`
(cleared at reboot), and removes it when claude exits. Checking and
taking it are one step under a second, short lock -- directories,
since `mkdir` is atomic everywhere and `flock(1)` is not on every host.
A lock whose pid is dead, the script killed outright, is taken over,
which is safe because the takeover too happens under the short lock; the
short lock itself is given up after three seconds rather than broken,
since a run cannot tell a stale lock from a slow one. The price is one
waiting `sh` per session.

A registry record is not removed when its Claude is killed or crashes,
and its pid is soon another process's: `kill -0` alone would take a
shell for the session.  So a record counts only when its process is no
younger than its `startedAt`, as `ps -o etimes=` dates it, with a
minute's slack; where ps cannot date it, the live pid is taken, as
before.  The record is left in place: it is Claude Code's.  A lock of
claude-session's own, left by a run killed outright, is the same case:
it notes when it was taken, and its pid counts by the same test.

Two options say where, each answering one question, so that they
combine rather than exclude each other: `-a` says what to do when the
session is already running (go to its tmux pane, rather than ask), and
`-t` where to start it when it is not (in tmux, rather than here). `-at`
is the usual pair: back to it, or start it in tmux. Claude Code's own
`--tmux` serves only worktrees, and its split panes only teammates of
one session, so neither fits one session per repository.

Whether a session runs is the lock's to say, never a tmux name: a name
proves nothing, since claude may have exited under it and the user may
have made one like it. So the lock records the tmux server's socket and
the pane, when
the session starts in one, and `-a` goes to that pane, asking tmux
first whether it is still there -- `display-message` on a pane gone
prints nothing and exits 0, so the answer is its output, not its
status. A session started with plain `claude` is still seen running, by
the registry, but has no pane to go to: it is asked about as without
`-a`; a pane marked for another session is not taken for this one's.
Arguments for claude given with `-a` are refused when it goes to a
pane, since the session running would never get them.

Every session `-t` starts lives in one tmux session, `claude` unless
`CLAUDE_SESSION_TMUX` says otherwise, a window per session named after
it, each `NAME:LOCAL` too, placed after the last window of NAME's set.
One tmux session rather than
one each makes the status bar, which shows each window's busy or idle
state, a view of all of them, and `-a` already goes to a pane, wherever
it is. Windows and panes are found by tmux options, `@claude-window`
NAME and `@claude-pane` SESSION, never by their names: tmux names are
neither unique nor safe (it takes `a.b:c` as a session's name, then
cannot find it by it), and window names change under automatic rename.
Every command after the making targets the ids the making printed:
`new-window -d ... \; set-option -w` would mark the current window, not
the new one. Finding, making and marking run under the lock claims
take, so two runs make one window, and the run inside, which claims
there, cannot end before its pane is marked. A window `-t` did not make
is never split; a `NAME:LOCAL` whose NAME has no window gets one.

A window each is the default because a tmux window has one layout, one
zoom and one size for every terminal that shows it: a view of its own
chooses a terminal's current window, not how that window's panes are
laid out. With each `NAME:LOCAL` a pane of NAME's window, a second
terminal going to `NAME:web` shows the same split as the first, both
showing every pane, each a fraction of the screen. `-s` keeps that
layout, the lead and the sessions under its control side by side, for
one terminal that holds them all, and `CLAUDE_SESSION_LAYOUT` makes it
the default; `-w` restores the window for one run. A `NAME:LOCAL` window
is named after the whole session and carries no `@claude-window` mark,
so that a later `-s` never splits it, and it goes after the last window
holding a pane of the set, by `new-window -a`, so that a set stays
together in the status bar. A session's pane is found by its mark
wherever it ended up, so a pane moved by hand (`break-pane`,
`join-pane`) is still gone to by `-a` and started again in place.

Whether a run in a pane has ended is the pane's to say: the run inside
is `claude-session -b` again, wrapped so that on a failure it marks its
pane `@claude-exit` before waiting for Enter, which keeps its message on
screen. A marked pane without that mark is starting or running, and is
refused rather than started over; with it, `respawn-pane -k` starts it
again in place, with its marks. tmux's own `remain-on-exit` would say
the same without the wrapper, but its dead pane shows only "Pane is
dead", the message scrolled away. NAME's own pane gone while its
specialised sessions keep its window, NAME comes back before the first
pane, as the main one of a `main-vertical` layout, 60% wide, made again
by a `pane-exited` hook when a pane goes: an 80-column window refuses a
fifth plain split, and a relaid one takes eight.

Windows and panes are made detached and gone to by id, since making one
current, or selecting it, moves the view of every terminal attached to
that tmux session. Outside tmux, a terminal attaches a view of its own,
a session grouped with `claude` that tmux destroys when the terminal
leaves it, so two terminals can show two sessions; inside, the client
switches to the pane. A view's name is tmux's choice, so nothing takes
a session's name from a pane.

The run inside tmux is `claude-session -b` rather than `claude` itself,
so that the lock is held where claude runs and the inner run asks
nothing it could only ask in a pane about to close. The variables the
tool reads go with `tmux -e`, because a tmux server already running
gives a new pane its own environment, not the caller's. Once the
terminal goes to tmux, the exit status is the tmux client's: carrying
claude's out through a file is not worth its cost. `-d` keeps the
terminal out of it, for a script. It goes only with `-t`, and not with
`-a`, which is all about going there; with `-m` as well, every operand
is a session, a `:LOCAL` one of the name before it, each started by a
run of its own, so that one that fails stops none of the others and
the status is the first failure's. `-m` wants `-dt`: several sessions
cannot all be gone to.

`-l` adds what Claude Code's registry says a session running is doing,
its `status` as written there (`busy`, `idle` and `shell` seen so far),
rather than a set of words of the tool's own, which a new state of
Claude Code's would fall outside of.

`-n` is a dry run of the whole decision, so it asks nothing, as `-b`:
a question answered would print a command for a choice never made.
Under `-t` it prints the tmux commands and then the claude command the
run inside would run. `-l` runs nothing, so the options that change a
run (`-a`, `-b`, `-d`, `-F`, `-m`, `-N`, `-n`, `-t`) are refused beside it rather than ignored,
and a table `-f` names must be there, where the default one may not be
yet: a mistyped path would otherwise read as an empty table.

Claude Code keeps its temporary files -- tool output, scratch files,
the sockets sessions message each other by -- under
`$CLAUDE_CODE_TMPDIR`, else `/tmp`. Where `/tmp` is a small tmpfs, a
gigabyte here, a few sessions fill it, and every program on the host
that writes there fails with them. So `claude-session` points it at
`~/tmp`, on the disk, unless the caller has set it -- Claude Code
keeps its own `claude-UID` directory there -- and makes it private
when it has to make it, since Claude Code refuses a sockets directory
that others can write to. Setting it in the shell's profile instead
would also reach a `claude` started by hand, but would depend on which
shell, and which profile, started the session; set here, it holds for
every session the tool starts, whatever started the tool.

The terminal's title is set to the session's name before claude starts
and put back when it exits. Claude Code titles the terminal itself, with
the name given by `-n` behind a mark of its state, and has no setting
for a prefix, so the name at start only covers the moment before it
does; putting the old title back is what Claude Code leaves undone, the
terminal keeping its last title after the session ends. `term-title`
does the work, called by name, not by its path beside this script, so
that the suite can stand in for it and a copy installed without it still
runs; it writes to `/dev/tty` only, so that a redirected output never
receives the sequences, and fails quietly without one. Only xterm's kind
keeps a stack of titles to restore from; under tmux nothing is restored,
and the pane closes with the session anyway.

A tmux server started from inside `bundle exec` hands that project's
bundle -- `BUNDLE_GEMFILE`, `BUNDLE_LOCKFILE`, a `RUBYOPT` loading
`bundler/setup`, its `PATH` and `GEM_*` -- to every session it opens,
and Claude Code passes it on to its MCP servers: one written in Ruby
then loaded the wrong bundle and rewrote that project's lock file. So
`claude-session` undoes it before starting anything, claude or a tmux
server given its `PATH`, and the run inside tmux undoes it again, for a
server whose own environment is the polluted one. Refusing to start was
the alternative, and the sharper signal, but a polluted server would then
block every session in it until restarted. Bundler saves each variable
it changes as `BUNDLER_ORIG_X`, `BUNDLER_ENVIRONMENT_PRESERVER_INTENTIONALLY_NIL`
for one that was unset, so restoring from every saved value found undoes
exactly what it did, whatever it saves in a later version; the five
variables a running bundle sets are dropped only when no saved value
restored them, and the rest of `BUNDLE_*` is the user's own
configuration, left alone. `RUBYOPT` loses only the `-r` word ending in
`bundler/setup`, absolute as Bundler writes it. This is one layer of
three: the rake task that started the server now detaches from the bundle
itself, and the MCP entries started through Bundler are meant to name
their own lock file. A `claude` started without this tool is covered
only by those two.


## upgrade-src: FreeBSD only, and tested up to su

`upgrade-src` came over from a home directory, its history with it, and
is the one sh tool that runs on FreeBSD alone: upgrading the base system
from source is a FreeBSD procedure (`buildworld`, `etcupdate`, `bectl`,
the EFI loader), with no Linux branch to give it. It joins rather than
staying a loose script so that it gets what the others have -- a page
held to its options, a suite, the port -- and keeps the same exit
statuses.

The suite stops at the hand-off to `su`. Every step after it runs as
root and changes the system the suite runs on -- a kernel, the world,
`/etc`, the boot partition, a pool checkpoint -- so standing in for all
of them would test the stand-ins more than the script. What runs before
it is tested whole: every option combination refused, the `-l` guard,
the arguments reaching root intact through the environment (root's
shell may be csh, where a `!` is a history event), and the command `-r`
sends. `id` is a stand-in answering a non-root uid, so no test can get
past `su`, whoever runs the suite. A function past it that only reads
and decides -- `same_state`, `unmounted_trees`, `kernel_ident` -- is
taken out of the script with `sed` and run on its own, as
`check-shared.sh` takes out the functions it compares.

A build's `src.conf` and `make.conf` are matched by their contents, not
their paths: make reads what they say, and a build host and its targets
name their files as they like. Matching the paths as well would refuse
an install whose configuration is identical; matching nothing would
install a world under a configuration it was not built with.

The source and object trees a run mounts from `fstab` stay mounted when
it ends, unlike the boot partition it mounts for itself: a later `-N`
or `-E`, and `make delete-old-libs` after the reboot, read them, and
unmounting them would leave each of those to fail. The summary on exit
names them instead.

The tool leaves no mark on the system it installs. Whether the built
kernel is there already is read from the kernels themselves: the
version line of the built one against the installed file's and
`kern.version`. A version line, not a hash: it is the same whether the
kernel was stripped at build or at install. A record written at install
time would be exact, but it is a trace, and it would go stale under a
rollback that does not reach the filesystem it sits on. The installed
world has no such line, and is not checked yet.

## mail-reports: spooled before it is parsed, trusted by position

A Postfix pipe hands it mail from strangers, so the order is fixed:
the raw message is written to the spool (a temporary file, then a
rename into `new/`) before anything reads it, and the exit is 0 from
then on, whatever the parse says. Any other status would bounce the
report to its sender; 75, before the spool write, keeps it queued in
Postfix. A refusal moves the file to `failed/`, an untrusted message to
`unlisted/`, so nothing is lost, and nothing is loaded twice: a report
already in the database, by its unique key, is a no-op.

Trust is the verdict of this host's own DKIM verifier, read from where
the verifier writes it: the topmost `Authentication-Results` field,
above the first `Received`, with the configured authserv-id. A sender
can write a field of that name and id too; it lands below the
`Received` this host's server added. A verifier that adds no field to
an unsigned message would otherwise leave the forged one topmost,
which is why the position is checked and not the id alone. Trust is
decided before any part is inflated, so untrusted mail is never
parsed.

Inflating is capped (`max_size`) while it streams, a zip holds one
entry whose name is never used, and XML with a DOCTYPE is refused, so
no entity is expanded and nothing is fetched. A database that is down,
or a connection lost during a load, leaves the message in `new/` for
`replay`; a value the database refuses is the message's fault, and
sends it to `failed/`.

The suite has no MariaDB: `tests/mysql2.rb`, reached through
`RUBYLIB`, stands in for the gem, holding rows in a JSON file and
enforcing the columns, unique keys and foreign keys it reads from the
tool's own `schema` output. The real gem's API is checked only on the
mail server.
