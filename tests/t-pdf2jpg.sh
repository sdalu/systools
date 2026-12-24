#!/bin/sh
# pdf2jpg: what each stage is asked for, the naming, the -s quality
# search, the encoder it picks, and the refusals.  The stand-ins write
# PNM headers, so the sizes read back are the ones the stages produced;
# the cjpeg and magick stand-ins write 100 bytes per point of quality.
# shellcheck source=tests/lib.sh
. "$(dirname -- "$0")/lib.sh"

export PDFTOPPM_LOG="$tmp/pdftoppm.log" MAGICK_LOG="$tmp/magick.log" \
    CJPEG_LOG="$tmp/cjpeg.log" GS_ARGV="$tmp/gs.argv" TMPDIR="$tmp/scratch"
mkdir -p "$TMPDIR" "$tmp/w"
printf '%%PDF-1.4\n' > "$tmp/w/doc.pdf"
base=$PATH

# p2j PAGES ARG... — run on doc.pdf, its pages "WxH ...", in a clean $tmp/w
p2j() {
    export PDFTOPPM_PAGES="$1"
    shift
    rm -rf -- "$tmp/w/out"
    : > "$PDFTOPPM_LOG"
    : > "$MAGICK_LOG"
    : > "$CJPEG_LOG"
    rm -f -- "$GS_ARGV" "$tmp"/w/*.jpg
    (cd "$tmp/w" && run pdf2jpg "$@" doc.pdf && \
        printf '%s\n%s\n%s\n' "$rc" "$out" "$err" > "$tmp/result")
    rc=$(sed -n 1p "$tmp/result")
    out=$(sed -n '2,/^$/p' "$tmp/result" | sed '$d')
    err=$(cat "$tmp/err")
}
jpgs() {
    (cd "$tmp/w" && find . -name '*.jpg' | sort | tr '\n' ' ')
}
log() {
    cat -- "$1" 2> /dev/null
}

three='596x842 596x842 842x596'

p2j "$three" -w 600
check_rc 0 "three pages: succeeds"
check_eq "$(jpgs)" "./doc-01.jpg ./doc-02.jpg ./doc-03.jpg " \
    "three pages: numbered, two digits at least"
check_in "$out" "./doc-01.jpg  424x600 px  q=92  9200 bytes" \
    "each page reported: path, size, quality, bytes"
check_in "$out" "./doc-03.jpg  600x424 px" "a landscape page keeps its long edge at -w"
check_in "$(log "$PDFTOPPM_LOG")" "-mono -r 72 ./doc.pdf" "the probe: one 72 dpi bilevel pass"
check_in "$(log "$PDFTOPPM_LOG")" \
    "-f 2 -l 2 -singlefile -scale-to 1200 -aa yes -aaVector yes ./doc.pdf" \
    "each page rendered at twice the target, anti-aliased"
check_in "$(log "$PDFTOPPM_LOG")" "-cropbox -mono -r 72 ./doc.pdf" \
    "the probe measures the crop box, the area gs renders"
check_in "$(log "$PDFTOPPM_LOG")" "-cropbox -f 2 -l 2 -singlefile" \
    "each page rendered from its crop box, as gs does"
check_in "$(log "$MAGICK_LOG")" "-filter Lanczos -resize 600x600> -strip" \
    "downsampled with Lanczos to the target box"
check_in "$(log "$CJPEG_LOG")" "-quality 92 -optimize -progressive -sample 1x1 -outfile" \
    "encoded by cjpeg at 92, optimised, progressive, 4:4:4"
check_in "$err" "cjpeg is libjpeg, not mozjpeg" "libjpeg's cjpeg: a note says so"

p2j '596x842' -w 600
check_eq "$(jpgs)" "./doc.jpg " "a one-page document: no number"
p2j '596x842' -w 600 -n always
check_eq "$(jpgs)" "./doc-01.jpg " "-n always: numbered anyway"
p2j "$three" -w 600 -n never -f 2 -l 2
check_eq "$(jpgs)" "./doc.jpg " "-n never, one page selected: no number"
pages=''
n=0
while [ "$n" -lt 120 ]; do pages="$pages 596x842"; n=$((n + 1)); done
p2j "$pages" -w 100 -f 7 -l 7
check_eq "$(jpgs)" "./doc-007.jpg " "120 pages: three digits"

p2j "$three" -w 600 -f 2 -l 3 -o out -p report
check_eq "$(jpgs)" "./out/report-02.jpg ./out/report-03.jpg " \
    "-f, -l, -o (created) and -p"
p2j "$three" -w 600 -f 4
check_rc 1 "a range past the end: exit 1"
check_in "$err" "page range selects nothing" "a range past the end: said so"

p2j '596x842' -w 600 -x 1
check_eq "$(log "$MAGICK_LOG")" "" "-x 1: nothing to downsample, magick not run"
check_in "$(log "$PDFTOPPM_LOG")" "-scale-to 600 " "-x 1: rendered at the target"
p2j '596x842' -w 600 -x 1.5
check_in "$(log "$PDFTOPPM_LOG")" "-scale-to 900 " "-x 1.5: rendered at 900"

p2j '596x842' -w 600 -g
check_in "$(log "$PDFTOPPM_LOG")" "-aaVector yes -gray ./doc.pdf" "-g: rendered in gray"
check_in "$(log "$MAGICK_LOG")" "raster.pgm " "-g: a PGM raster"
p2j '596x842' -w 600 -L
check_in "$(log "$MAGICK_LOG")" \
    "-colorspace RGB -filter Lanczos -resize 600x600> -colorspace sRGB -strip" \
    "-L: downsampled in linear light, back to sRGB"
p2j '596x842' -w 600 -L -g
check_in "$(log "$MAGICK_LOG")" "-colorspace Gray -strip" "-L -g: back to Gray"
p2j '596x842' -w 600 -c
check_in "$(log "$CJPEG_LOG")" "-sample 2x2" "-c: 4:2:0 chroma"

export GS_OUTPUT='P6
424 600
255
'
p2j '596x842' -w 600 -e gs
check_rc 0 "-e gs: succeeds"
check_in "$(log "$GS_ARGV")" "-dUseCropBox
-dTextAlphaBits=4
-dGraphicsAlphaBits=4
-sDEVICE=ppmraw
-r102.6128
-dFirstPage=1" "-e gs: the crop box, anti-aliasing, and 600*72*2/842 dpi"
export PDFINFO_PAGES='595.3x841.2' PDFINFO_LOG="$tmp/pdfinfo.log"
: > "$PDFINFO_LOG"
p2j '596x842' -w 600 -x 1 -e gs
unset PDFINFO_PAGES
check_in "$(log "$PDFINFO_LOG")" "-f 1 -l 1 -box ./doc.pdf" \
    "-e gs: the page's exact crop box read by pdfinfo"
check_in "$(log "$GS_ARGV")" "-r51.3552" \
    "-e gs, a 595.3x841.2 page: 600*72/841.2 dpi, not from the rounded 842"
p2j '596x842' -w 600 -e gs -g -i my.icc
check_in "$(log "$GS_ARGV")" "-sDEVICE=pgmraw
-sOutputICCProfile=my.icc
-dRenderIntent=1
-dOverrideICC" "-e gs -g -i: gray, and the ICC profile"

# A PDF named like an option: gs has no -- and skips an unknown switch,
# so every renderer is handed a path that cannot start with -.
cp -- "$tmp/w/doc.pdf" "$tmp/w/-x.pdf"
for engine in poppler gs; do
    export PDFTOPPM_PAGES='596x842'
    : > "$PDFTOPPM_LOG"
    rm -f -- "$GS_ARGV" "$tmp"/w/*.jpg
    (cd "$tmp/w" && run pdf2jpg -w 600 -e "$engine" -- -x.pdf &&
        printf '%s\n' "$rc" > "$tmp/result")
    check_eq "$(cat "$tmp/result")" 0 "a PDF named -x.pdf, -e $engine: succeeds"
    check_in "$(log "$PDFTOPPM_LOG")" "-mono -r 72 ./-x.pdf" \
        "a PDF named -x.pdf, -e $engine: the probe given ./-x.pdf"
    if [ "$engine" = gs ]; then
        check_eq "$(tail -n 1 "$GS_ARGV")" "./-x.pdf" \
            "a PDF named -x.pdf, -e gs: gs given ./-x.pdf"
    else
        check_in "$(log "$PDFTOPPM_LOG")" "-aaVector yes ./-x.pdf" \
            "a PDF named -x.pdf, -e poppler: the page given ./-x.pdf"
    fi
    check_eq "$(jpgs)" "./-x.jpg " "a PDF named -x.pdf, -e $engine: named -x.jpg"
done
rm -f -- "$tmp/w/-x.pdf" "$tmp/w/-x.jpg"
# gs reads an argument starting with @ as a file of arguments.
cp -- "$tmp/w/doc.pdf" "$tmp/w/@in.pdf"
export PDFTOPPM_PAGES='596x842'
rm -f -- "$GS_ARGV"
(cd "$tmp/w" && run pdf2jpg -w 600 -e gs @in.pdf &&
    printf '%s\n' "$rc" > "$tmp/result")
check_eq "$(cat "$tmp/result")" 0 "a PDF named @in.pdf, -e gs: succeeds"
check_eq "$(tail -n 1 "$GS_ARGV")" "./@in.pdf" \
    "a PDF named @in.pdf, -e gs: gs given ./@in.pdf, not an arguments file"
check_eq "$(jpgs)" "./@in.jpg " "a PDF named @in.pdf: named @in.jpg"
rm -f -- "$tmp/w/@in.pdf" "$tmp/w/@in.jpg"
# gs opens a name starting with % as a device: %pipe%CMD runs CMD, -dSAFER
# or not.  The real gs would; the stand-in records what it was given.
cp -- "$tmp/w/doc.pdf" "$tmp/w/%pipe%touch MARK"
export PDFTOPPM_PAGES='596x842'
rm -f -- "$GS_ARGV"
(cd "$tmp/w" && run pdf2jpg -w 600 -e gs '%pipe%touch MARK' &&
    printf '%s\n' "$rc" > "$tmp/result")
check_eq "$(cat "$tmp/result")" 0 "a PDF named %pipe%touch MARK, -e gs: succeeds"
check_eq "$(tail -n 1 "$GS_ARGV")" "./%pipe%touch MARK" \
    "a PDF named %pipe%touch MARK, -e gs: gs given ./%pipe%..., not a device"
check_eq "$(test -e "$tmp/w/MARK" && echo made || echo none)" none \
    "a PDF named %pipe%touch MARK: MARK is never created"
rm -f -- "$tmp/w/%pipe%touch MARK" "$tmp/w/%pipe%touch MARK.jpg"
p2j '596x842' -w 600 -e gs
check_eq "$(tail -n 1 "$GS_ARGV")" "./doc.pdf" \
    "-e gs: every relative input reaches gs with ./ before it"
unset GS_OUTPUT

p2j '596x842' -w 600 -s 5000
check_rc 0 "-s 5000: succeeds"
check_in "$out" "q=50  5000 bytes" "-s 5000: the highest quality that fits"
p2j '596x842' -w 600 -s 4.9k
check_in "$out" "q=50  5000 bytes" "-s 4.9k: 5018 bytes, the same quality"
p2j '596x842' -w 600 -s 5000 -q 40
check_in "$out" "q=40  4000 bytes" "-q caps the search"
p2j '596x842' -w 600 -s 900 -q 8
check_in "$out" "q=8  800 bytes" "-q below the search floor is still the ceiling"
p2j '596x842' -w 600 -s 1 -q 10
check_rc 3 "-q below the floor, -s unreachable: exit 3"
check_in "$out" "q=10  1000 bytes" \
    "-q below the floor, -s unreachable: written at -q, not above it at the floor"
p2j '596x842' -w 600 -s 5kb
check_in "$out" "q=51  5100 bytes" "-s 5kb: kb is a unit, as 500kb in the Ruby version's help was"
p2j '596x842' -w 600 -x 1.0
check_in "$out" "424x600 px" "-x 1.0: rendered at the target, not resampled"
p2j '596x842' -w 600 -s 1000
check_rc 3 "-s 1000, unreachable: exit 3"
check_in "$out" "q=15  1500 bytes" "-s unreachable: written at the floor"
check_in "$err" "./doc.jpg exceeds cap at lowest quality" "-s unreachable: said so"
check_eq "$(ls -A "$TMPDIR")" "" "no temporary file is left behind"

# An encoder that writes half a file and fails: nothing is left, under
# the final name or any other, in the destination.
mkdir -p "$tmp/half"
cat > "$tmp/half/cjpeg" <<'STUB'
#!/bin/sh
if [ "${1-}" = -version ]; then
    printf 'libjpeg-turbo version 3.1.4\n' >&2
    exit 0
fi
while [ "$#" -gt 1 ]; do
    case $1 in -outfile) out=$2 ;; esac
    shift
done
head -c 50 /dev/zero > "$out"
exit 1
STUB
chmod 755 "$tmp/half/cjpeg"
PATH=$tmp/half:$base
p2j '596x842' -w 600 -o out
PATH=$base
check_rc 1 "cjpeg fails half way: exit 1"
check_eq "$(ls -A "$tmp/w/out")" "" \
    "cjpeg fails half way: no JPEG and no temporary file in the destination"
check_eq "$(ls -A "$TMPDIR")" "" "cjpeg fails half way: no work directory left"
p2j '596x842' -w 600
check_eq "$(ls -A "$tmp/w/out" 2> /dev/null; jpgs)" "./doc.jpg " \
    "a good run leaves the page under its name and nothing else beside it"

# A page there already is treated as a plain write would treat it.
mkdir -p "$tmp/w/keep"
printf 'old\n' > "$tmp/w/keep/target.jpg"
ln -s target.jpg "$tmp/w/keep/doc.jpg"
p2j '596x842' -w 600 -o keep
check_rc 0 "a symlinked page: succeeds"
check_eq "$(find "$tmp/w/keep/doc.jpg" -type l)" "$tmp/w/keep/doc.jpg" \
    "a symlinked page: the link is kept"
check_eq "$(wc -c < "$tmp/w/keep/target.jpg" | tr -d ' ')" 9200 \
    "a symlinked page: the file it points to is the new page"
check_eq "$(ls -A "$tmp/w/keep")" "doc.jpg
target.jpg" "a symlinked page: nothing else beside it"
rm -f -- "$tmp/w/keep/doc.jpg" "$tmp/w/keep/target.jpg"
printf 'old\n' > "$tmp/w/keep/doc.jpg"
chmod 640 "$tmp/w/keep/doc.jpg"
p2j '596x842' -w 600 -o keep
check_rc 0 "a page of mode 640: succeeds"
check_eq "$(find "$tmp/w/keep/doc.jpg" -perm 640)" "$tmp/w/keep/doc.jpg" \
    "a page of mode 640: the mode is kept"
check_eq "$(wc -c < "$tmp/w/keep/doc.jpg" | tr -d ' ')" 9200 \
    "a page of mode 640: the new page"
chmod 444 "$tmp/w/keep/doc.jpg"
if [ -w "$tmp/w/keep/doc.jpg" ]; then
    pass "skipped: a read-only page, this user writes it anyway"
else
    p2j '596x842' -w 600 -o keep
    check_rc 1 "a read-only page: exit 1"
    check_in "$err" "keep/doc.jpg: not writable" "a read-only page: said so"
    check_eq "$(find "$tmp/w/keep/doc.jpg" -perm 444)" "$tmp/w/keep/doc.jpg" \
        "a read-only page: left as it was"
    check_eq "$(ls -A "$tmp/w/keep")" "doc.jpg" \
        "a read-only page: no temporary file beside it"
fi
rm -rf -- "$tmp/w/keep"

# mozjpeg beside libjpeg's cjpeg: its own log and its own -version
mkdir -p "$tmp/moz"
printf '#!/bin/sh\nCJPEG_LOG=%s CJPEG_VERSION=%s exec %s "$@"\n' \
    "$tmp/moz.log" "'mozjpeg version 4.1.5'" "$fakes/cjpeg" \
    > "$tmp/moz/mozjpeg-cjpeg"
chmod 755 "$tmp/moz/mozjpeg-cjpeg"
: > "$tmp/moz.log"
PATH=$tmp/moz:$base
p2j '596x842' -w 600
PATH=$base
check_rc 0 "mozjpeg: succeeds"
check_in "$(log "$tmp/moz.log")" "-quality 92" "mozjpeg: preferred to libjpeg's cjpeg"
check_eq "$(log "$CJPEG_LOG")" "" "mozjpeg: libjpeg's cjpeg not used"
check_eq "$err" "" "mozjpeg: no note"

# No cjpeg at all: the stand-ins but that one, and the caller's PATH
# without any directory holding a real one.
mkdir -p "$tmp/nocjpeg"
for f in "$fakes"/*; do
    [ "${f##*/}" = cjpeg ] || ln -sf "$f" "$tmp/nocjpeg/"
done
nocjpeg=$tmp/nocjpeg
saved_ifs=$IFS
IFS=:
for d in $ORIG_PATH; do
    [ -x "$d/cjpeg" ] || [ -x "$d/mozjpeg-cjpeg" ] || [ -x "$d/mozcjpeg" ] ||
        nocjpeg=$nocjpeg:$d
done
IFS=$saved_ifs
usable=1
for t in awk dd mktemp sed tr; do
    PATH=$nocjpeg command -v "$t" > /dev/null || usable=0
done
if [ "$usable" -eq 0 ]; then
    pass "no cjpeg: skipped, cjpeg shares a directory with base tools here"
else
    PATH=$nocjpeg
    p2j '596x842' -w 600 -x 1
    PATH=$base
    check_rc 0 "no cjpeg: succeeds"
    check_in "$(log "$MAGICK_LOG")" \
        "-quality 92 -sampling-factor 1x1 -interlace JPEG" \
        "no cjpeg: magick encodes"
    check_in "$err" "no cjpeg found, encoding with magick" "no cjpeg: a note says so"
    # An -o like -out is a directory, not an option, to every tool.
    PATH=$nocjpeg
    p2j '596x842' -w 600 -x 1 -o -out
    PATH=$base
    check_rc 0 "no cjpeg, -o -out: succeeds"
    check_eq "$(jpgs)" "./-out/doc.jpg " "no cjpeg, -o -out: ./-out/doc.jpg written"
    rm -rf -- "$tmp/w/-out"
    # magick reads a % in its output path as a frame-number template.
    PATH=$nocjpeg
    p2j '596x842' -w 600 -x 1 -p 'My%20doc'
    PATH=$base
    check_rc 0 "no cjpeg, a name with %: succeeds"
    check_eq "$(grep -e '-quality' "$MAGICK_LOG" | grep -c %)" 0 \
        "no cjpeg, a name with %: magick's output path carries no %"
    check_eq "$(jpgs)" "./My%20doc.jpg " "no cjpeg, a name with %: written as named"
    # The same for a % in the -o directory.
    PATH=$nocjpeg
    p2j '596x842' -w 600 -x 1 -o 'out%d'
    PATH=$base
    check_rc 0 "no cjpeg, -o with %: succeeds"
    check_eq "$(grep -e '-quality' "$MAGICK_LOG" | grep -c %)" 0 \
        "no cjpeg, -o with %: magick's output path carries no %"
    check_eq "$(jpgs)" "./out%d/doc.jpg " "no cjpeg, -o with %: written as named"
    rm -rf -- "$tmp/w/out%d"
    # A magick that refuses any argument holding a %, as the real one reads
    # it as a template: a % in -o and in TMPDIR, resampling or not.
    mkdir -p "$tmp/strict"
    cat > "$tmp/strict/magick" <<STUB
#!/bin/sh
for a; do
    case \$a in *%*) printf 'magick: a %% in %s\n' "\$a" >&2; exit 1 ;; esac
done
exec $fakes/magick "\$@"
STUB
    chmod 755 "$tmp/strict/magick"
    saved_tmpdir=$TMPDIR
    TMPDIR="$tmp/sc%d"
    mkdir -p "$TMPDIR"
    for x in 1 2; do
        PATH=$tmp/strict:$nocjpeg
        p2j '596x842' -w 600 -x "$x" -o 'out%d'
        PATH=$base
        check_rc 0 "no cjpeg, % in -o and TMPDIR, -x $x: succeeds"
        check_eq "$(jpgs)" "./out%d/doc.jpg " \
            "no cjpeg, % in -o and TMPDIR, -x $x: written as named"
        check_eq "$(ls -A "$tmp/w/out%d")" "doc.jpg" \
            "no cjpeg, % in -o and TMPDIR, -x $x: nothing else beside it"
        rm -rf -- "$tmp/w/out%d"
    done
    check_eq "$(ls -A "$TMPDIR")" "" "no cjpeg, % in TMPDIR: no work directory left"
    TMPDIR=$saved_tmpdir
    # A magick that writes half a file and fails: no JPEG, no temporary file.
    mkdir -p "$tmp/halfmagick"
    cat > "$tmp/halfmagick/magick" <<STUB
#!/bin/sh
for dest; do :; done
case \$dest in
*.jpg) head -c 50 /dev/zero > "\$dest"; exit 1 ;;
esac
exec $fakes/magick "\$@"
STUB
    chmod 755 "$tmp/halfmagick/magick"
    PATH=$tmp/halfmagick:$nocjpeg
    p2j '596x842' -w 600 -x 1 -o out
    PATH=$base
    check_rc 1 "no cjpeg, magick fails half way: exit 1"
    check_eq "$(ls -A "$tmp/w/out")" "" \
        "no cjpeg, magick fails half way: no JPEG and no temporary file"
    # A magick that succeeds and writes nothing: the error says so.
    mkdir -p "$tmp/mute"
    # shellcheck disable=SC2016  # the expansions are the stand-in's own
    printf '#!/bin/sh\nfor a; do :; done\ncase $a in *.jpg) exit 0 ;; esac\nexec %s "$@"\n' \
        "$fakes/magick" > "$tmp/mute/magick"
    chmod 755 "$tmp/mute/magick"
    PATH=$tmp/mute:$nocjpeg
    p2j '596x842' -w 600 -x 1
    PATH=$base
    check_rc 1 "no cjpeg, magick writes nothing: exit 1"
    check_in "$err" "magick: nothing written to ./doc.jpg" \
        "no cjpeg, magick writes nothing: said so"
    check_eq "$(jpgs)" "" "no cjpeg, magick writes nothing: no file left"
fi

export PDFTOPPM_FAIL=1
p2j '596x842'
unset PDFTOPPM_FAIL
check_rc 1 "pdftoppm fails: exit 1"
check_in "$err" "probe failed" "pdftoppm fails: said so"
export PDFTOPPM_FAIL_PAGE=2
p2j "$three" -w 600
unset PDFTOPPM_FAIL_PAGE
check_rc 1 "a page fails to render: exit 1"
check_in "$err" "page 2: Syntax Error: Bad page 2" \
    "a page fails to render: named by its number"

for args in '-w 0' '-w x' '-q 0' '-q 101' '-x 0' '-x abc' '-x 0.5' \
    '-s abc' '-s 500kg' '-s 1.5mx' '-n sometimes' '-e cairo' '-i my.icc' \
    '-f 0' '-z'; do
    # shellcheck disable=SC2086  # each case is a word list
    p2j "$three" $args
    check_rc 2 "refuses [$args] as a usage error"
    check_eq "$(log "$PDFTOPPM_LOG")" "" "refuses [$args]: nothing rendered"
done
p2j "$three" -n never
check_rc 2 "-n never across three pages: a usage error"
check_eq "$(jpgs)" "" "-n never across three pages: nothing written"
run pdf2jpg
check_rc 2 "no PDF: a usage error"
run pdf2jpg "$tmp/none.pdf"
check_rc 1 "a missing PDF: exit 1"
run pdf2jpg -h
check_rc 0 "-h: help"

finish
