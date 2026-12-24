# systools

Small system tools, written in POSIX sh, that behave the same on FreeBSD
and on Linux -- all but four: `caldav`, `carddav` and `mail-reports`,
which are Ruby, and `upgrade-src`, which upgrades FreeBSD and runs only
there. They
run from `bin/` as they are, from a symlink, or installed under a prefix;
there is nothing to build.


## The tools

| Tool | What it does | Needs |
|---|---|---|
| `caldav` | list, show, add, change, edit, import, delete and back up the events and tasks of a CalDAV calendar, and set its name, colour and description | Ruby 3.4 or later, with the `nokogiri` gem |
| `carddav` | list, show, add, change, edit, import, delete and back up the contacts of a CardDAV address book | Ruby 3.4 or later, with the `nokogiri` gem |
| `claude-session` | start or resume the Claude Code session that owns a directory, one named session per directory, its name from the repository's `CLAUDE.md`, else the git repository's, a table overriding, found by name, or part of one, from anywhere, or from another directory with `-C`: resumes that name's newest conversation there, or starts a new one with `-N`, or a copy of it with `-F`, refuses a second copy, goes to its tmux pane when it runs in one with `-a`, starts it in tmux with `-t`, a window of the tmux session `claude` for each session, `NAME:LOCAL` included, or with `-s` a pane beside NAME's for each `NAME:LOCAL`, without going there with `-dt`, a whole set at once with `-m`, offers a specialised `NAME:LOCAL` session beside one already running, tells the session which directories the others own, and titles the terminal with its name | `claude` (Claude Code); `tmux` for `-a` and `-t`; `term-title`, from here, for the terminal's title |
| `compositor-picom` | run picom at an effect level -- tear, light or full -- remembered for the next login, refusing a software-rendered X server | `picom`; `glxinfo` to check the renderer |
| `default-gateway` | print the gateway of the default route, IPv4 or IPv6, in a given FIB or table; a route with no gateway prints its interface | `route` (FreeBSD), `ip` (Linux) |
| `do-screenshot` | screenshot the X11 desktop, a mouse-picked area or the active window (now or after a countdown) to a dated PNG, copied to the clipboard and announced; without a mode, a rofi menu asks, in a theme and with icons if given | `maim`; `xdotool` for a window; `xclip`, `notify-send` and `rofi` when present |
| `is-docked` | tell whether a laptop sits in its dock: on external power, with a USB network interface, and with an external screen | `sysctl` and `ifconfig`, with drm-kmod for the screen (else `xrandr` under X) on FreeBSD; sysfs only on Linux |
| `low-priority` | run a command at the lowest priority the system allows | `nice`; `idprio` (FreeBSD) or `chrt` and `ionice` (Linux), used when present and permitted |
| `mail-reports` | store the DMARC aggregate and TLS-RPT reports a Postfix pipe hands it in MariaDB: spooled first, then loaded once each, only when this host's own topmost Authentication-Results shows a passing DKIM signature (of a listed reporter, with an allow list), refusals and untrusted mail kept aside; `replay` loads what waited for the database, `status` reports the spool and whether the database answers, `influxdb` prints the counts for telegraf, `schema` the SQL | Ruby 3.4 or later, with the `mail`, `rubyzip`, `rexml` and `mysql2` gems; `logger` |
| `mullvad-relays` | list Mullvad's VPN relays, selected by country, city, type, provider, ownership, DAITA or speed, as a table, every field, chosen fields for scripts, or a count per place; `-R` draws one at random, `-w` prints its WireGuard `[Peer]` section | `curl`, or FreeBSD's `fetch`, once a day |
| `openwrt-acl` | manage the MAC accept-list of an OpenWrt SSID over ssh | `ssh` to the router; `uci`, `ubus`, `jsonfilter` and `iw` on it |
| `pdf2jpg` | turn PDF pages into JPEGs at a pixel size, optionally under a byte cap per page, each stage done by the tool best at it | `pdftoppm`; `magick` to downsample; `cjpeg` (mozjpeg best) or `magick` to encode; `gs` and `pdfinfo` for `-e gs` |
| `postfix-queue` | print the number of messages in each Postfix queue as InfluxDB line protocol, for telegraf; a queue that cannot be read prints nothing and fails, never a zero | `postqueue`; `jq` |
| `pushover` | send a [Pushover](https://pushover.net/api) notification, tokens read from `~/.pushover` | `curl` |
| `qr` | encode text as a QR code, drawn in the terminal or written as SVG, PNG, EPS or XPM | `qrencode` (4.1 or later, for its SVG options) |
| `screen-extend` | lay an external X11 output out as the primary, the internal panel below, above, beside it or off; the panel alone when undocked, or with `-s` | `xrandr` |
| `screen-mirror` | mirror one X11 output onto the others, at the largest mode they share, or scaled; `-x` undoes it | `xrandr` |
| `shrink-pdf` | make a PDF smaller by recompressing it with Ghostscript; the original is passed through when the result is not smaller | `gs` |
| `term-title` | set the terminal's window title or icon name (the window name under screen and tmux), or run a command under its own title and restore the old one | a terminal that speaks xterm's title sequences, or screen or tmux |
| `transcribe` | transcribe audio with Whisper on OVHcloud AI Endpoints, announcing the duration and cost first | `curl`; `ffmpeg` and `ffprobe` to resample and measure, when present |
| `upgrade-src` | upgrade FreeBSD from `/usr/src`: build, then install the kernel, the world, `/etc` and the EFI loaders, each install step asked; to the newest release of the branch or the next major, on another host in tmux, into a boot environment booted once, behind a pool checkpoint | FreeBSD only, its base system; `git` for `-p`, `-R` and `-M`; a ZFS root for `-B` (boot environments) and `-C` (a checkpoint); `tmux` on the host for `-r` |
| `vocalise` | speak text: OVHcloud's Riva voices, or piper and espeak-ng locally, to a file or to the speakers | `curl` for Riva; `piper` or `espeak-ng` offline; `ffmpeg` (or `lame`, `oggenc`, `opusenc`, `flac`) for anything but WAV |
| `vorbis-edit` | edit the comments of an Ogg Vorbis file in `$VISUAL`, written back only when changed | `vorbiscomment` (vorbis-tools) |
| `vpn-status` | list the VPN tunnels that are up, one word each, marking a WireGuard tunnel that no longer answers; `-p` for polybar | `ifconfig` (FreeBSD) or sysfs (Linux), `wg` for WireGuard |
| `where-am-i` | name the place this machine is at -- home, work, whatever the configuration says -- from the SSID of the Wi-Fi it is associated with, else the default gateway's MAC or the interface in use; `unknown` otherwise | `ifconfig`, `route`, `arp` (FreeBSD); `iw`, else `wpa_cli`, and `ip` (Linux) |
| `wireguard-peers` | print each WireGuard peer's last handshake and traffic as InfluxDB line protocol, under the names of telegraf's wireguard input; a device that cannot be read prints nothing and fails | `wg` |
| `with-gnu-make` | run a command with GNU make exposed as `make`, and `cc` as `gcc` where there is none | `gmake` |
| `zfs-prune-snapshots` | destroy all but the newest N snapshots of datasets | `zfs` |
| `zfs-send-account` | on a ZFS source host, create or update the unprivileged account a backup host's syncoid pulls from, to exactly the keys and datasets given: its ssh keys restricted to the puller's address, and only `send` (or `send:raw`, or `send:encrypted` where the local zfs knows it), `hold`, `release` and `bookmark` delegated on the datasets, taken back from those no longer given; run as root | `zfs`; `pw` and `su` (FreeBSD) or `useradd` and `setpriv` (Linux); `getent` |
| `zfs-snapshot` | take today's dated snapshot of a dataset and expire old ones; meant to run once a day | `zfs` |

Each tool prints its usage with `-h`, and has a man page (`man/`,
installed with the tools) saying the rest -- configuration, defaults,
platform differences; the header comment at the top of each script
summarises it. Options are short ones only (`-r`, not `--recursive`). Exit
status is 0 on success, 1 on failure and 2 on a usage error, except for
`low-priority`, `with-gnu-make` and `term-title -e`, which run a command
and return its own, `is-docked`, which answers with 0 (docked) or 1
(not), `pdf2jpg`, which exits 3 when a page stays over its byte
cap, and `claude-session`, which returns claude's own, and exits 3 when
the session is already running and 4 when its name is not exact.

Where a tool calls one kept in an sbin directory -- `zfs`, `route`,
`ip`, `ifconfig`, `sysctl`, `idprio` -- it adds those directories to the
end of `PATH`, so it also works on Linux from cron, whose `PATH` leaves
them out, and from an unprivileged account.


## Installing

```sh
make install                    # copies bin/* to /usr/local/bin
make install PREFIX=/opt DESTDIR=/tmp/stage
make install-links PREFIX=$HOME # symlinks into ~/bin, for working on them
make uninstall                  # or uninstall-links
```

`install` puts each tool's man page under `$(PREFIX)/share/man/man1`
(`MANDIR`); `install-links` symlinks them there too, so `man` finds
the pages beside `~/bin`.

On FreeBSD there is a port, `ports/sysutils/systools`, kept in this
tree: `make -C ports/sysutils/systools install clean` builds the package
from a snapshot of `main` on GitHub. `ports/README.md` says how to use
it as an overlay and how to move it to a newer commit.

Beyond `sh`, `awk`, `sed` and the usual utilities -- any POSIX awk will
do: FreeBSD's, gawk, mawk -- a tool needs only what its row above names.


## Testing

```sh
make check                      # preflight: every script parses and lints clean
make tests                      # the suite
make tests SH=dash              # the suite, with the scripts run under dash
```

`make check` needs `shellcheck` and `mandoc` (in FreeBSD base; a
package on Linux); it lints the man pages, holds each page's options to
its tool's `getopts`, and checks that the functions
`transcribe` and `vocalise` share are still the same in both. `make
tests` runs every tool against stand-ins in `tests/fake/` for `zfs`,
`curl`, `fetch`, `gs`, `ip`, `route`, `arp`, `ssh`, `sysctl`, `ifconfig`, `xrandr`,
`qrencode`, `wg`, `ps`, `pdftoppm`, `magick`, `cjpeg`, `ffmpeg`,
`ffprobe`, `espeak-ng`, `piper`, `picom`, `pgrep`, `pkill`, `glxinfo`,
`maim`, `xdotool`, `xclip`, `notify-send`, `rofi`, `vorbiscomment`,
`iw`, `wpa_cli`, OpenWrt's `uci`, `ubus`, `jsonfilter` and `wifi`, `claude`, `tmux`, `term-title`,
`scp`, `su`, `id`, `pw`, `useradd`, `getent`, `chown`,
`postqueue`, `jq`,
`uname` and the priority tools, an editor (`edit-tags`), a sysfs tree
for Linux, and a CalDAV and CardDAV server on 127.0.0.1 for `caldav` and
`carddav` (`tests/dav-server.rb`), so it touches no pool, no network, no
router and no calendar, and it
takes the FreeBSD and the Linux branch of each tool on either system.
Each `tests/t-*.sh` names what it checks in its header and prints one
line per check.


## Known shortfalls

- `caldav` and `carddav` without `-U` need the user given (`-u`,
  `CALDAV_USER` and `CARDDAV_USER`, or `EMAIL`): the server is found
  from the user's domain, and only then its `~/.authinfo` entry. The suite runs
  them against its own small server (`tests/dav-server.rb`), not
  against Cyrus, and skips them on a host without Ruby 3.4 and
  `nokogiri` -- the Debian userland here among them.
- `claude-session` reads Claude Code's private files -- its registry of
  running sessions and the titles in its transcripts -- whose format
  Claude Code may change without notice; `-l` shows at a glance whether
  it still reads them. A session started with plain `claude` is not
  checked: it learns its repository's session only from the
  `Claude session:` line of `CLAUDE.md`. A session never started is
  found by name from elsewhere only under the roots (`~/Repos` by
  default, one level deep) or in the table.
- `low-priority` gets the idle class on FreeBSD only for root, unless
  `security.bsd.unprivileged_idprio=1`; otherwise it runs under plain
  `nice`. On Linux, `ionice -c 3` has an effect only with the BFQ or CFQ
  disk scheduler.
- `default-gateway` reports the first nexthop of a multipath route only.
- `is-docked` recognises the dock by what it provides, not by what it
  is: any USB network interface counts, and a dock whose network
  interface is PCIe over Thunderbolt does not -- on FreeBSD, unless
  that interface is put in the `dock` group.
- `openwrt-acl` defaults to the router `maxwell` and the SSID
  `rezo_zero`; set `OPENWRT_ACL_HOST` and `OPENWRT_ACL_SSID`, or use `-H`
  and `-s`.
- `screen-mirror` works under X11 only; a Wayland session has no
  `xrandr` to drive.
- `do-screenshot` works under X11 only, like `screen-mirror`. Its menu
  is rofi's plain dmenu: `-t` restyles it and `-i` puts an icon before
  each entry, but its four entries and how one is picked stay fixed.
- `term-title` knows terminals by `TERM`; one outside its list is
  refused unless `-T` names the sequences to send. Restoring a title
  needs the terminal's title stack, which screen and tmux lack.
- `where-am-i` trusts an SSID, and an SSID is not unique: any network
  named like the one at home is home. A gateway's MAC is read from the
  ARP table, not asked for, so an expired entry gives no place; an
  interface names where its dock stays, not where it is carried. The
  outside view of `external_view` is gathered for rules not yet
  written; no answer rests on it.
- `mullvad-relays` reads the list through Mullvad's website API
  (`/www/relays/all/`), which is public but undocumented, so a change
  to its fields goes unannounced. Matching ignores case for ASCII
  letters only: `-C malmö` finds Malmö, `-C MALMÖ` does not.
- `vpn-status` never marks a WireGuard tunnel without
  `PersistentKeepalive` dead: idle, a peer stops handshaking, and that
  silence cannot be told from a peer that is gone.
- `vpn-status` on Linux needs root for two things: `wg` answers only
  root, so a dead WireGuard tunnel is not marked, and the owner of a tun
  device run by root is not visible, so it is labelled by its name.
- `vpn-status` does not know which options take a value, so a server
  after a bare flag can be missed: `openconnect -b vpn.example.com -u
  jdoe` is labelled `jdoe`. Describe the interface to name it instead.
- `vocalise`'s Linux audio outputs, pulse and alsa, are new and have
  not been tried on real hardware.
- `transcribe -f srt` and `-f vtt` are refused by the API today, with
  HTTP 400, though it advertises them.
- `pushover` reads only the two-level layout of `~/.pushover` its header
  shows, and accepts only tokens made of letters and digits.
- `vorbis-edit` edits Ogg Vorbis only; an Opus file's tags need
  `opustags`.
- The suite runs `openwrt-acl`'s router half against stand-ins, not on
  OpenWrt, and covers neither `with-gnu-make`'s `gcc` shim nor `qr`
  drawing in a terminal. On a host whose system directories hold
  `rofi`, `xclip`, `notify-send` or `wpa_cli`, the cases of
  `do-screenshot` and `where-am-i` without them skip themselves. Nothing
  has been run under BusyBox.
- `upgrade-src` is tested only up to its hand-off to `su`: the option
  checks, the `-l` guard, the arguments reaching root intact, and the
  command `-r` sends. What root does after -- the build, the installs,
  `etcupdate`, the loaders, the boot environment, `efibootmgr` and the
  checkpoint -- changes the system it runs on, and has been checked by
  hand against stand-ins outside the suite, not by `make tests`.
- `wireguard-peers` on Linux needs root, or `CAP_NET_ADMIN`: `wg`
  answers no one else.
- The suite checks `postfix-queue` against a listing written in the form `postqueue(1)` documents for `-j`, not one
  recorded from a real queue, and its `jq` stand-in knows only the one
  filter the tool asks for.
