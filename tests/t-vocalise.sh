#!/bin/sh
# vocalise: the Riva request and the WAV assembled from its answers, long
# text split and retried smaller, which engine speaks, the encoders, the
# audio outputs per system, and the refusals.  Every run writes with -o:
# nothing is played.
# shellcheck source=tests/lib.sh
. "$(dirname -- "$0")/lib.sh"

mkdir -p "$tmp/home" "$tmp/scratch" "$tmp/voices"
export HOME="$tmp/home" TMPDIR="$tmp/scratch" PIPER_VOICE_PATH="$tmp/voices" \
    VOCALISE_ENGINE=auto VOCALISE_AUDIO=auto OVH_AI_TOKEN='tok.EN-123_x' \
    CURL_ARGV="$tmp/argv" CURL_CONFIG="$tmp/curlrc" CURL_RIVA=100000 \
    CURL_REQUESTS="$tmp/requests" ESPEAK_LOG="$tmp/espeak.log" \
    ESPEAK_LANGS='fr nl' FFMPEG_LOG="$tmp/ffmpeg.log" FAKE_UNAME=FreeBSD
wav=$tmp/out.wav

say() {
    rm -f -- "$wav" "$CURL_ARGV" "$CURL_CONFIG"
    : > "$CURL_REQUESTS"
    : > "$ESPEAK_LOG"
    : > "$FFMPEG_LOG"
    run vocalise "$@"
}
requests() {
    grep -c . "$CURL_REQUESTS"
}
# the sample rate and the data size of the WAV written
rate_of() {
    od -An -tu4 -j 24 -N 4 < "$wav" | tr -d ' '
}
data_of() {
    od -An -tu4 -j 40 -N 4 < "$wav" | tr -d ' '
}

say -o "$wav" 'Hello there.'
check_rc 0 "riva: succeeds"
check_eq "$(requests)" 1 "riva: one request for a short text"
check_in "$(cat "$CURL_REQUESTS")" \
    '{"encoding":1,"language_code":"en-US","sample_rate_hz":22050,"voice_name":"English-US.Female-1","text":"Hello there."}' \
    "riva: English, 22050 Hz, the first voice, the text"
check_in "$(cat "$CURL_ARGV")" "https://nvr-tts-en-us.endpoints.kepler.ai.cloud.ovh.net/api/v1/tts/text_to_audio" \
    "riva: the English model's own host"
check_not_in "$(cat "$CURL_ARGV")" "tok.EN-123_x" "the token is not in curl's arguments"
check_in "$(cat "$CURL_CONFIG")" "Bearer tok.EN-123_x" "the token reaches curl in its config"
check_eq "$(head -c 4 "$wav")" RIFF "a WAV is written"
check_eq "$(rate_of)" 22050 "its header says 22050 Hz"
check_eq "$(data_of)" 12 "its data is the audio the endpoint returned"
check_in "$err" "12 chars in 1 request, free" "announced on stderr"
check_eq "$(ls -A "$TMPDIR")" "" "the temporary directory is removed"

say -r 44100 -o "$wav" 'Hi.'
check_in "$(cat "$CURL_REQUESTS")" '"sample_rate_hz":44100' "-r: asked for at that rate"
check_eq "$(rate_of)" 44100 "-r: and the header written for it, not Riva's 16 kHz"
say -v Male-1 -o "$wav" 'Hi.'
check_in "$(cat "$CURL_REQUESTS")" '"voice_name":"English-US.Male-1"' "-v: the prefix is optional"
say -v Nobody -o "$wav" 'Hi.'
check_rc 1 "-v unknown: exit 1"
check_in "$err" "English-US.Female-Calm" "-v unknown: the voices offered are listed"

say -o "$wav" 'say "hi" \ & <ok>'
check_in "$(cat "$CURL_REQUESTS")" '"text":"say \"hi\" \\ & <ok>"' \
    "quotes and backslashes escaped for JSON"
say -s 0.8 -o "$wav" 'a & b < c'
check_in "$(cat "$CURL_REQUESTS")" \
    '"text":"<speak><prosody rate=\"80%\">a &amp; b &lt; c</prosody></speak>"' \
    "-s: SSML, and the text escaped for it"

long=$(awk 'BEGIN { for (i = 1; i <= 120; i++) printf "Sentence number %03d here. ", i }')
say -o "$wav" "$long"
check_rc 0 "long text: succeeds"
check_eq "$(requests)" 3 "long text: split into pieces under the limit"
check_in "$err" "in 3 requests" "long text: the requests counted"
check_eq "$(awk '{ t = $0; sub(/.*"text":"/, "", t); sub(/"}$/, "", t); if (length(t) > 1200) bad = 1 } END { print bad + 0 }' "$CURL_REQUESTS")" 0 \
    "no piece is over 1200 characters"
check_eq "$(awk '{ t = $0; sub(/.*"text":"/, "", t); sub(/"}$/, "", t); if (t !~ /here\.$/) bad = 1 } END { print bad + 0 }' "$CURL_REQUESTS")" 0 \
    "every piece ends on a sentence"
check_eq "$(data_of)" "$(awk '{ t = $0; sub(/.*"text":"/, "", t); sub(/"}$/, "", t); n += length(t) } END { print n }' "$CURL_REQUESTS")" \
    "the pieces' audio is joined in one WAV"
export CURL_RIVA=400
say -o "$wav" "$long"
check_rc 0 "too long for the model: still succeeds"
check_in "$err" "retrying at 595 chars" "too long: retried at half the first cut (1190)"
check_in "$err" "retrying at 297 chars" "still too long: halved again"
export CURL_RIVA=10
say -o "$wav" "$long"
check_rc 1 "never short enough: exit 1"
check_in "$err" "still too big for the model" "never short enough: said so"
export CURL_RIVA=100000

unset CURL_RIVA
export CURL_CODE=500 CURL_BODY='boom'
say -o "$wav" 'Hi.'
check_rc 1 "HTTP 500: exit 1"
check_in "$err" "HTTP 500 from the synthesis endpoint" "HTTP 500: said so"
export CURL_CODE=200 CURL_BODY='not a wav at all, though long enough'
say -o "$wav" 'Hi.'
check_rc 1 "an answer that is not a WAV: exit 1"
check_in "$err" "something other than the" "an answer that is not a WAV: said so"
unset CURL_CODE CURL_BODY
export CURL_RIVA=100000

# shellcheck disable=SC2089,SC2090  # the quote is the point
export OVH_AI_TOKEN='bad"token'
say -o "$wav" 'Hi.'
check_rc 1 "a token with a quote: exit 1"
check_eq "$(requests)" 0 "a token with a quote: nothing sent"
unset OVH_AI_TOKEN
say -o "$wav" 'Hi.'
check_rc 1 "no token: exit 1"
check_in "$err" "no API token" "no token: said so"
# shellcheck disable=SC2090
export OVH_AI_TOKEN='tok.EN-123_x'

say -l fr -o "$wav" 'Bonjour.'
check_rc 0 "French: succeeds"
check_eq "$(requests)" 0 "French: Riva has no French voice, nothing sent"
check_in "$(cat "$ESPEAK_LOG")" "-v fr -w " "French: espeak-ng speaks it"
check_in "$err" "(espeak-ng, fr)" "French: announced as espeak-ng"
say -E local -o "$wav" 'Hello.'
check_rc 1 "-E local, English, no local engine knows it: exit 1"
check_eq "$(requests)" 0 "-E local: the text never leaves the machine"
say -E offline -o "$wav" 'Hello.'
check_eq "$(requests)" 1 "-E offline: falls back to the network"
say -E riva -l fr -o "$wav" 'Bonjour.'
check_rc 1 "-E riva -l fr: exit 1"
say -l xx -o "$wav" 'Hm.'
check_rc 1 "a language no engine knows: exit 1"
say -l fr -s 1.5 -o "$wav" 'Vite.'
check_in "$(cat "$ESPEAK_LOG")" "-s 262" "espeak -s: words per minute scaled from 175"

say -o "$tmp/out.mp3" 'Hi.'
check_in "$(cat "$FFMPEG_LOG")" "-c:a libmp3lame" "-o .mp3: encoded by ffmpeg with lame"
check_eq "$(head -c 7 "$tmp/out.mp3")" "FFMPEG:" "-o .mp3: ffmpeg's output written"
say -f flac -b 5 -o "$tmp/out.flac" 'Hi.'
check_in "$(cat "$FFMPEG_LOG")" "-compression_level 5" "-f flac -b 5: the compression level"
say -o "$tmp/OUT.WAV" 'Hi.'
check_eq "$(cat "$FFMPEG_LOG")" "" "-o .WAV: a copy, no encoder"
say -o "$tmp/out." 'Hi.'
check_rc 0 "-o out.: succeeds"
check_eq "$(cat "$FFMPEG_LOG")" "" "-o out.: a dot with nothing after it is no extension, so wav"
check_eq "$(head -c 4 "$tmp/out.")" RIFF "-o out.: a WAV written"

run vocalise -h
check_in "$out" "auto tries, in order, sndio oss" "FreeBSD: sndio, then oss"
export FAKE_UNAME=Linux
run vocalise -h
check_in "$out" "auto tries, in order, pulse alsa" "Linux: pulse, then alsa"
export FAKE_UNAME=FreeBSD

say -o "$wav" '   '
check_rc 1 "whitespace only: exit 1"
check_in "$err" "no text to speak" "whitespace only: said so"
printf 'From stdin.\n' > "$tmp/text"
rm -f -- "$wav"
: > "$CURL_REQUESTS"
# shellcheck disable=SC2086  # SH may carry options
$SH "$top/bin/vocalise" -q -o "$wav" < "$tmp/text"
check_in "$(cat "$CURL_REQUESTS")" '"text":"From stdin."' "text from stdin, its newline dropped"

# piper voices for a language with a region: pt-br, the help's own
# example, is piper's pt_BR, upper-case region and all.
export PIPER_LOG="$tmp/piper.log"
mkdir -p "$tmp/pv"
: > "$tmp/pv/pt_BR-faber-medium.onnx"
printf '{}\n' > "$tmp/pv/pt_BR-faber-medium.onnx.json"
export PIPER_VOICE_PATH="$tmp/pv"
for l in pt-br pt_BR PT-BR; do
    run vocalise -E piper -l "$l" -L
    check_in "$out" "pt_BR-faber-medium" "-l $l: the installed pt_BR voice is found"
done
: > "$PIPER_LOG"
export ESPEAK_LANGS='pt-br'
say -l pt-br -o "$wav" 'Olá.'
export PIPER_VOICE_PATH="$tmp/voices" ESPEAK_LANGS='fr nl'
check_in "$(cat "$PIPER_LOG")" "pt_BR-faber-medium.onnx" \
    "-l pt-br, default engine: piper speaks, not espeak"
check_in "$err" "(piper, pt_BR-faber-medium.onnx)" "-l pt-br: announced as piper"
# shellcheck disable=SC2089,SC2090  # the quotes are the JSON index's
CURL_BODY='{"pt_BR-faber-medium": {"key": "pt_BR-faber-medium"},
 "fr_FR-siwis-medium": {"key": "fr_FR-siwis-medium"}}'
# shellcheck disable=SC2090
export CURL_BODY
run vocalise -q -D -l pt-br
check_eq "$out" "piper/pt_BR-faber-medium" "-D -l pt-br: the downloadable pt_BR voice listed"
unset CURL_BODY

# A cut never lands inside a UTF-8 character, whatever the locale: under
# C, awk counts bytes, and 'a' then 2-byte characters puts byte 1190 --
# the first cut -- on a character's first byte.
long=$(awk 'BEGIN { printf "a"; for (i = 0; i < 1000; i++) printf "\303\274" }')
export LC_ALL=C
say -o "$wav" "$long"
unset LC_ALL
check_rc 0 "C locale, long text with no space: succeeds"
check_eq "$(requests)" 2 "C locale: split in two"
# the last byte of the first piece, and the first of the second
piece() {
    sed -n "$1p" "$CURL_REQUESTS" | sed 's/.*"text":"//; s/"}$//' | tr -d '\n'
}
last=$(piece 1 | od -An -tx1 | tr -s ' \n' ' ' | awk '{ print $NF }')
first=$(piece 2 | od -An -tx1 | awk '{ print $1; exit }')
check_eq "$last $first" "bc c3" \
    "C locale: the cut falls between two characters, not inside one"
check_in "$err" "1001 chars" "C locale: characters counted (1001), not bytes (2001)"

export CURL_RIVA=10
say -o "$wav" "$(awk 'BEGIN { for (i = 1; i <= 30; i++) printf "Word number %02d here. ", i }')"
check_in "$err" "even cut into 148-character pieces" \
    "never short enough: the last size actually tried, not the floor"
export CURL_RIVA=100000

# -s rounds to the nearest percent: 0.57 * 100 is 56.99... in binary.
say -s 0.57 -o "$wav" 'Hi.'
check_in "$(cat "$CURL_REQUESTS")" 'prosody rate=\"57%\"' \
    "-s 0.57: 57%, rounded rather than truncated"

# Riva reads -l in any case, with _ or - before the region, as piper does.
for l in EN EN-us en_US; do
    say -l "$l" -o "$wav" 'Hi.'
    check_in "$(cat "$CURL_REQUESTS")" '"language_code":"en-US"' \
        "-l $l: Riva's English"
done
say -l de_DE -o "$wav" 'Hallo.'
check_in "$(cat "$CURL_ARGV")" "https://nvr-tts-de-de." "-l de_DE: Riva's German host"

# piper voices: fr_FR-siwis-medium installed in pv1, nothing for English.
mkdir -p "$tmp/pv1" "$tmp/pv2" "$tmp/other" "$tmp/dl"
for d in pv1 pv2 other; do
    : > "$tmp/$d/fr_FR-siwis-medium.onnx"
    printf '{}\n' > "$tmp/$d/fr_FR-siwis-medium.onnx.json"
done
export PIPER_VOICE_PATH="$tmp/pv1"
: > "$PIPER_LOG"
say -E piper -v "$tmp/other/fr_FR-siwis-medium.onnx" -o "$wav" 'Bonjour.'
check_rc 0 "-E piper -v a .onnx file: no voice for -l needed"
check_in "$(cat "$PIPER_LOG")" "-m $tmp/other/fr_FR-siwis-medium.onnx" \
    "-E piper -v a .onnx file: that file speaks"
say -E piper -v fr_FR-siwis-medium -o "$wav" 'Bonjour.'
check_rc 0 "-E piper -v a full key: no voice for -l needed"
check_in "$err" "(piper, fr_FR-siwis-medium.onnx)" \
    "-E piper -v a full key: that voice speaks"

# The same voice in two directories of the path: the first one wins.
export PIPER_VOICE_PATH="$tmp/pv1:$tmp/pv2"
: > "$PIPER_LOG"
say -E piper -l fr -v siwis -o "$wav" 'Bonjour.'
check_rc 0 "a voice in two path directories: not ambiguous"
check_in "$(cat "$PIPER_LOG")" "-m $tmp/pv1/fr_FR-siwis-medium.onnx" \
    "a voice in two path directories: the first directory's copy"

# A voice installed in a later directory of the path is installed: -d
# does not fetch it again into the first, writable one.
# shellcheck disable=SC2089,SC2090  # the quotes are the JSON index's
CURL_BODY='{"fr_FR-siwis-medium": {"key": "fr_FR-siwis-medium"}}'
# shellcheck disable=SC2090
export CURL_BODY PIPER_VOICE_PATH="$tmp/dl:$tmp/pv1"
run vocalise -E piper -d fr_FR-siwis-medium
check_in "$err" "fr_FR-siwis-medium already installed" \
    "-d a voice in a later path directory: already installed"
check_eq "$(ls -A "$tmp/dl")" "" "-d a voice in a later path directory: nothing fetched"
rm -f -- "$tmp/dl"/*
run vocalise -E piper -l fr -d
check_in "$err" "already installed" \
    "-d everything, the voice in a later path directory: already installed"
check_eq "$(ls -A "$tmp/dl")" "" \
    "-d everything, the voice in a later path directory: nothing fetched"

# jq failing to size a bulk fetch: announced without the size, and the
# fetch goes on. This jq fails only at sizing (--slurpfile).
mkdir -p "$tmp/badjq"
printf '#!/bin/sh\ncase " $* " in *" --slurpfile "*) exit 5 ;; esac\n' \
    > "$tmp/badjq/jq"
chmod +x "$tmp/badjq/jq"
saved_path=$PATH
export PATH="$tmp/badjq:$PATH" PIPER_VOICE_PATH="$tmp/dl"
rm -f -- "$tmp/dl"/*
run vocalise -E piper -l fr -d
export PATH="$saved_path"
check_rc 0 "-d everything, jq cannot size it: succeeds"
check_in "$err" "fetching 1 voices into $tmp/dl" \
    "-d everything, jq cannot size it: announced without a size"
check_eq "$(ls "$tmp/dl")" "fr_FR-siwis-medium.onnx
fr_FR-siwis-medium.onnx.json" "-d everything, jq cannot size it: the voice installed"

# The index cannot be downloaded: that one error, and nothing after it.
export CURL_CODE=500
run vocalise -D
check_rc 1 "-D, no index: exit 1"
check_in "$err" "could not download" "-D, no index: said so"
check_not_in "$err" "no piper voice published" "-D, no index: no second error"
run vocalise -E piper -l fr -d siwis
check_rc 1 "-d siwis, no index: exit 1"
check_in "$err" "could not download" "-d siwis, no index: said so"
check_not_in "$err" "no voice siwis" "-d siwis, no index: no second error"
unset CURL_CODE CURL_BODY
export PIPER_VOICE_PATH="$tmp/voices"

# A quoted api_key in aichat's config: transcribe's tests cover the
# reader, this that vocalise has the same one.
unset OVH_AI_TOKEN
mkdir -p "$HOME/.config/aichat"
printf 'clients:\n- name: OVH\n  api_key: "from.aichat"\n' \
    > "$HOME/.config/aichat/config.yaml"
say -o "$wav" 'Hi.'
check_in "$(cat "$CURL_CONFIG" 2> /dev/null)" "Bearer from.aichat" \
    "aichat: a quoted api_key, unquoted"
rm -f -- "$HOME/.config/aichat/config.yaml"
# shellcheck disable=SC2090
export OVH_AI_TOKEN='tok.EN-123_x'

for args in '-A bogus' '-E bogus' '-r 7000' '-r abc' '-b x' '-f flac -b 9' \
    '-s 3' '-s abc' '-z'; do
    # shellcheck disable=SC2086  # each case is a word list
    say $args -o "$wav" 'Hi.'
    check_rc 2 "refuses [$args] as a usage error"
    check_eq "$(requests)" 0 "refuses [$args]: nothing sent"
done

finish
