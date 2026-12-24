#!/usr/bin/env bash
# Regression test suite for sudachi.sh
# Usage: bash tests/run_tests.sh
# Each test runs in an isolated subshell with a fresh HOME and re-sources the
# (truncated) library, so no test can leak state into another.
# shellcheck disable=SC1090  # library path is dynamic

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$SCRIPT_DIR/../sudachi.sh"
LIB=""
PASS=0
FAIL=0
FAILED_TESTS=()

TESTS_TMP="$(mktemp -d /tmp/sudachi-tests.XXXXXX)"
trap 'rm -rf "$TESTS_TMP"' EXIT

# Library: everything before the main loop (`load_settings`).
build_lib() {
    local main_start
    main_start=$(grep -n '^load_settings$' "$SCRIPT" | head -1 | cut -d: -f1)
    if [[ -z "$main_start" || "$main_start" -lt 100 ]]; then
        echo "FATAL: cannot find main-loop boundary in $SCRIPT" >&2
        exit 1
    fi
    LIB="$TESTS_TMP/sudachi_lib.sh"
    head -n "$((main_start - 1))" "$SCRIPT" > "$LIB"
}

# run_test NAME — run test_<name> in a fresh HOME.
run_test() {
    local name="$1"
    local home="$TESTS_TMP/home-$name"
    local out rc
    # -c so the test body (defined in the parent) is available after sourcing.
    # "sleep 1" is the pause after a message: tests skip it.
    out=$(export HOME="$home" TEST_HOME="$home"; unset XDG_CACHE_HOME; \
          mkdir -p "$home"; \
          source "$LIB" 2>&1; \
          PREVIEW=$(create_preview_script); export PREVIEW; \
          sleep() { [[ "$1" == 1 ]] || command sleep "$1"; }; \
          "test_$name" 2>&1)
    rc=$?
    if [[ $rc -eq 0 ]]; then
        PASS=$((PASS + 1))
        printf '  PASS  %s\n' "$name"
    else
        FAIL=$((FAIL + 1))
        FAILED_TESTS+=("$name")
        printf '  FAIL  %s (rc=%s)\n' "$name" "$rc"
        printf '%s\n' "$out" | sed 's/^/        /'
    fi
}

# assert_eq — compare expected/actual.
assert_eq() {
    local expected="$1" actual="$2" msg="${3:-}"
    if [[ "$expected" != "$actual" ]]; then
        echo "ASSERT_EQ FAIL: $msg" >&2
        echo "  expected: [$expected]" >&2
        echo "  actual:   [$actual]" >&2
        return 1
    fi
}

assert_contains() {
    local haystack="$1" needle="$2" msg="${3:-}"
    if [[ "$haystack" != *"$needle"* ]]; then
        echo "ASSERT_CONTAINS FAIL: $msg" >&2
        echo "  needle:   [$needle]" >&2
        echo "  haystack: [$haystack]" >&2
        return 1
    fi
}


# fake_bin <name> <script body> -- put an executable stub on a private PATH dir.
fake_bin() {
    local dir="$TEST_HOME/bin-$1"
    mkdir -p "$dir"
    printf '#!/bin/bash\n%s\n' "$2" > "$dir/$1"
    chmod +x "$dir/$1"
    printf '%s' "$dir"
}

# wait_until <command> -- until it succeeds, 5 seconds at most.
wait_until() {
    for _ in {1..100}; do "$@" && return; sleep 0.05; done
    return 1
}

# listed <n> -- that many downloads in Tải về; the queue writes them in the background.
listed() { [[ "$(wc -l < "$TASKS")" == "$1" ]]; }

# state_is <state> <download log>
state_is() { [[ "$(download_state "$2")" == "$1" ]]; }

test_sanitize_field() {
    assert_eq "a b" "$(sanitize_field $'a\nb')" "newline to space" || return 1
    assert_eq "a b" "$(sanitize_field $'a\rb')" "CR to space" || return 1
    assert_eq "a-b" "$(sanitize_field "a|b")" "pipe to dash" || return 1
    assert_eq "" "$(sanitize_field "")" "empty" || return 1
}

test_format_movie_items() {
    local out f1 f2 f3 f5
    out=$(format_movie_items <<< "Phim Test|2026|kkphim|kkphim:x|https://img/p.jpg")
    IFS='|' read -r f1 f2 f3 _ f5 _ <<< "$out"
    assert_contains "$f1" "Phim Test" "display has title" || return 1
    assert_contains "$f1" "2026" "display has year" || return 1
    assert_contains "$f1" "kkphim" "display has provider" || return 1
    assert_eq "Phim Test" "$f2" "clean title" || return 1
    assert_eq "2026" "$f3" "year" || return 1
    assert_eq "kkphim:x" "$f5" "id" || return 1
}


test_group_results() {
    local out
    out=$(group_results <<'ROWS'
Trùm Cuối Giá Lâm! / Trùm Cuối Xuất Hiện! (Phần 2)|2026|kkphim|kkphim:tc2|https://img/tc2.jpg
Thám Tử Conan (Vietsub)|1996|nguonc|nguonc:conan-vs|
Trùm Cuối Xuất Hiện! (Phần 2)|2026|nguonc|nguonc:tc2|
Trùm Cuối Xuất Hiện! (Phần 1)|2025|nguonc|nguonc:tc1|
thám tử conan (Lồng Tiếng)|1996|nguonc|nguonc:conan-lt|https://img/c.jpg
Thám Tử Conan|2011|kkphim|kkphim:conan-2011|
ROWS
)
    assert_eq 4 "$(wc -l <<< "$out")" "same title + year merged, other years kept apart" || return 1
    assert_eq "Trùm Cuối Giá Lâm! / Trùm Cuối Xuất Hiện! (Phần 2)|2026|kkphim, nguonc|kkphim:tc2|https://img/tc2.jpg|kkphim:tc2~Trùm Cuối Giá Lâm! / Trùm Cuối Xuất Hiện! (Phần 2)^nguonc:tc2~Trùm Cuối Xuất Hiện! (Phần 2)" \
        "$(sed -n 1p <<< "$out")" "matched on a ' / ' part, first row leads" || return 1
    assert_contains "$(sed -n 2p <<< "$out")" "|nguonc|nguonc:conan-vs|https://img/c.jpg|nguonc:conan-vs~Thám Tử Conan (Vietsub)^nguonc:conan-lt~" \
        "case and audio tags ignored, provider listed once, poster filled from a later row" || return 1
}


test_open_choice_source_picker() {
    local got="" row
    watch_episode() { got="$1|$2"; }
    row=$(format_movie_items <<< "Phim|2026|kkphim, nguonc|kkphim:a||kkphim:a~Phim A^nguonc:b~Phim B")
    fzf() { cat > "$TEST_HOME/picker"; sed -n 2p "$TEST_HOME/picker"; }
    open_choice "$row"
    assert_contains "$(cat "$TEST_HOME/picker")" "[kkphim] Phim A~" "picker shows provider and name" || return 1
    assert_eq "nguonc:b|Phim B" "$got" "chosen source opened" || return 1

    got=""
    open_choice "$(format_movie_items <<< "Solo|2026|kkphim|kkphim:s||kkphim:s~Solo")"
    assert_eq "kkphim:s|Solo" "$got" "single source opens without asking" || return 1
}

test_lists() {
    local bin
    bin=$(fake_bin curl 'url=${@: -1}
case "$url" in
    "https://phimapi.com/danh-sach/phim-moi-cap-nhat-v3?page=3&limit=24") echo "{\"items\":[{\"name\":\"New\",\"slug\":\"n\",\"poster_url\":\"upload/n.jpg\"}],\"pagination\":{\"currentPage\":3}}" ;;
    "https://phimapi.com/danh-sach/phim-moi-cap-nhat-v3?page=9&limit=24") echo "{\"items\":[{\"name\":\"First\",\"slug\":\"f\"}],\"pagination\":{\"currentPage\":1}}" ;;
    "https://phimapi.com/v1/api/tim-kiem?keyword=ph%C3%A1p&page=1&limit=24") echo "{\"data\":{\"items\":[{\"name\":\"P|S\",\"slug\":\"ps\",\"year\":2026,\"origin_name\":\"A|B~C\"}]}}" ;;
    "https://phim.nguonc.com/api/films/search?keyword=ps&page=1") echo "{\"items\":[{\"name\":\"PS\",\"slug\":\"ps\",\"year\":\"2026\",\"poster_url\":\"\",\"thumb_url\":\"https://i/t.jpg\"}]}" ;;
    *) exit 22 ;;
esac')
    local PATH="$bin:$PATH"
    assert_eq "New||kkphim|kkphim:n|https://phimimg.com/upload/n.jpg|" "$(kkphim_list danh-sach/phim-moi-cap-nhat-v3 3)" \
        "page asked for, bare poster path made absolute" || return 1
    assert_eq "" "$(kkphim_list danh-sach/phim-moi-cap-nhat-v3 9)" "page 1 again means no such page" || return 1
    assert_eq "P-S|2026|kkphim|kkphim:ps||A/B/C" "$(kkphim_list "v1/api/tim-kiem?keyword=ph%C3%A1p" 1)" "search, | in a name replaced" || return 1
    assert_eq "PS|2026|nguonc|nguonc:ps|https://i/t.jpg|" "$(nguonc_list "films/search?keyword=ps" 1)" "NguonC, thumb as poster" || return 1
    assert_eq "" "$(nguonc_list films/danh-sach/phim-le 9)" "past the last page (422)" || return 1
}


test_resolve_stream() {
    streams() { printf 'NguonC · Vietsub\thttps://cdn.test/a.m3u8\tReferer: https://embed.test/\tUser-Agent: UA, with comma\n'; }
    resolve_stream "nguonc:x:1" || return 1
    assert_eq "https://cdn.test/a.m3u8" "$STREAM_URL" "single version, no prompt" || return 1
    assert_eq $'Referer: https://embed.test/\nUser-Agent: UA, with comma' "$(printf '%s\n' "${STREAM_HEADERS[@]}")" "headers" || return 1

    streams() { printf 'A\thttps://a\nB\thttps://b\n'; }
    fzf() { sed -n 2p; }
    resolve_stream "kkphim:y" || return 1
    assert_eq "https://b" "$STREAM_URL" "second version picked via fzf" || return 1
    assert_eq 0 "${#STREAM_HEADERS[@]}" "no headers" || return 1

    streams() { printf 'Evil\t--exec=touch /tmp/pwned\n'; }
    if resolve_stream "kkphim:evil"; then
        echo "non-http URL must be refused" >&2; return 1
    fi

    streams() { printf 'KKPhim · Vietsub\thttps://v\nKKPhim · Lồng Tiếng\thttps://l\n'; }
    fzf() { echo "fzf asked" >&2; return 1; }
    VERSION_PREF="LỒNG TIẾNG"
    resolve_stream "kkphim:a:1" || return 1
    assert_eq "https://l" "$STREAM_URL" "preferred version taken without asking, case-insensitively" || return 1
    VERSION_PREF="Thuyết Minh"
    NO_ASK=1 resolve_stream "kkphim:a:1" || return 1
    assert_eq "https://v" "$STREAM_URL" "no match in the background: first version" || return 1
    if resolve_stream "kkphim:a:1" 2>/dev/null; then
        echo "no match in the foreground must ask (fzf Esc cancels)" >&2; return 1
    fi
    VERSION_PREF=""

    streams() { :; }
    if resolve_stream "kkphim:z"; then
        echo "empty stream list must fail" >&2; return 1
    fi
}

# Fake KKPhim CDN: a master pointing at a relative variant, whose playlist opens
# with a pre-roll ad, then movie segments, convertv clips and a mid-roll ad.
kkphim_cdn() {
    fake_bin curl 'url=${@: -1}
case "$url" in
    */hls/index.m3u8) cat <<PL
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:8
#EXTINF:5.0,
/v9/d3b5/segment_0001.ts
#EXT-X-DISCONTINUITY
#EXTINF:6.8,
movie1.ts
#EXT-X-DISCONTINUITY
#EXTINF:3.6,
convertv9/clip1.ts
#EXT-X-DISCONTINUITY
#EXT-X-KEY:METHOD=NONE
#EXTINF:2.7,
/v9/d3b5/segment_0002.ts
#EXT-X-DISCONTINUITY
#EXTINF:4.0,
movie2.ts
#EXT-X-ENDLIST
PL
    ;;
    */index.m3u8) printf "%s\n" "#EXTM3U" "#EXT-X-STREAM-INF:BANDWIDTH=3500000" "3500kb/hls/index.m3u8" ;;
    *) exit 22 ;;
esac'
}

test_kkphim_playlist() {
    local bin out
    bin=$(kkphim_cdn)
    out=$(PATH="$bin:$PATH" kkphim_playlist "https://cdn.test/ep/index.m3u8") || return 1
    assert_eq $'#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:8\n#EXT-X-DISCONTINUITY\n#EXTINF:6.8,\nhttps://cdn.test/ep/3500kb/hls/movie1.ts\n#EXT-X-DISCONTINUITY\n#EXTINF:3.6,\nhttps://cdn.test/ep/3500kb/hls/convertv9/clip1.ts\n#EXT-X-KEY:METHOD=NONE\n#EXT-X-DISCONTINUITY\n#EXTINF:4.0,\nhttps://cdn.test/ep/3500kb/hls/movie2.ts\n#EXT-X-ENDLIST' \
        "$(cat "$out")" "ads dropped with their tags, convertv kept, URIs absolute" || return 1

    local base="${out%.m3u8}" name
    name="${base##*/}"
    assert_eq "# mpv EDL v0
%$(( ${#name} + 9 ))%$name-001.m3u8,length=6.800
%$(( ${#name} + 9 ))%$name-002.m3u8,length=3.600
%$(( ${#name} + 9 ))%$name-003.m3u8,length=4.000" "$(cat "$base.edl")" "one EDL part per splice, relative names" || return 1
    assert_eq $'#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:8\n#EXTINF:3.6,\nhttps://cdn.test/ep/3500kb/hls/convertv9/clip1.ts\n#EXT-X-ENDLIST' \
        "$(cat "$base-002.m3u8")" "part playlist is self-contained" || return 1

    # Movie moved to another directory: everything but convertv would be dropped.
    local moved
    moved=$(fake_bin curl 'printf "%s\n" "#EXTM3U" "#EXTINF:6.0," "/elsewhere/movie1.ts" "#EXTINF:6.0," "/elsewhere/movie2.ts" "#EXTINF:3.0," "convertv9/c.ts" "#EXT-X-ENDLIST"')
    if PATH="$moved:$PATH" kkphim_playlist "https://cdn.test/ep/hls/index.m3u8"; then
        echo "a rebuild that drops more than it keeps must be refused" >&2; return 1
    fi

    local enc
    enc=$(fake_bin curl 'printf "%s\n" "#EXTM3U" "#EXT-X-KEY:METHOD=AES-128,URI=\"k.bin\"" "#EXTINF:6.0," "movie1.ts" "#EXT-X-ENDLIST"')
    if PATH="$enc:$PATH" kkphim_playlist "https://cdn.test/ep/hls/index.m3u8"; then
        echo "an encrypted playlist must play as served" >&2; return 1
    fi
}

test_stream_url_kkphim() {
    local bin
    bin=$(kkphim_cdn)
    resolve_stream() { STREAM_URL="https://cdn.test/ep/index.m3u8"; STREAM_HEADERS=("Referer: x"); }
    PATH="$bin:$PATH" stream_url "kkphim:a:tap-1" || return 1
    assert_contains "$STREAM_URL" "$CACHE/playlists/kkphim-" "KKPhim plays the local playlist" || return 1
    assert_eq 0 "${#STREAM_HEADERS[@]}" "local playlist needs no headers" || return 1

    bin=$(fake_bin curl 'exit 7')
    PATH="$bin:$PATH" stream_url "kkphim:a:tap-1" || return 1
    assert_eq "https://cdn.test/ep/index.m3u8" "$STREAM_URL" "a failed rebuild plays the CDN playlist" || return 1
}

test_meta_streams_kkphim() {
    local bin out
    bin=$(fake_bin curl 'url=${@: -1}
case "$url" in
    https://phimapi.com/phim/ps) cat <<JSON
{"status":true,"movie":{"name":"PS","time":"25 phút","country":[{"name":"Nhật Bản"}],"category":[]},"episodes":[
 {"server_name":"Vietsub","server_data":[{"name":"Tập 01","slug":"tap-01","link_m3u8":"https://c/v1.m3u8"}]},
 {"server_name":"Lồng Tiếng","server_data":[{"name":"Tập 01","slug":"tap-01","link_m3u8":"https://c/l1.m3u8"},{"name":"Tập 02","slug":"tap-02","link_m3u8":""}]}]}
JSON
    ;;
    https://phimapi.com/phim/gone) echo "{\"status\":false,\"msg\":\"x\"}" ;;
    *) exit 6 ;;
esac')
    local PATH="$bin:$PATH"
    out=$(meta "kkphim:ps") || return 1
    assert_eq '{"n":"PS","c":["Nhật Bản"],"v":[["kkphim:ps:tap-01","Tập 01"]]}' \
        "$(jq -c '{n: .name, c: .country, v: [.videos[] | [.id, .title]]}' <<< "$out")" "one row per episode, linkless ones dropped" || return 1
    assert_eq $'KKPhim · Vietsub\thttps://c/v1.m3u8\nKKPhim · Lồng Tiếng\thttps://c/l1.m3u8' "$(streams "kkphim:ps:tap-01")" "every version of the episode" || return 1
    assert_eq $'KKPhim · Vietsub\thttps://c/v1.m3u8\nKKPhim · Lồng Tiếng\thttps://c/l1.m3u8' "$(streams "kkphim:ps")" "a title id plays its first episode" || return 1
    if meta "kkphim:gone" >/dev/null; then echo "an error body is not a title" >&2; return 1; fi
    if meta "vsmov:x" >/dev/null || streams "vsmov:x:1" >/dev/null; then echo "unknown providers must fail" >&2; return 1; fi
}

test_meta_streams_nguonc() {
    local bin out
    bin=$(fake_bin curl 'url=${@: -1}; printf "%s\n" "$*" >> "$HOME/calls"
case "$url" in
    https://phim.nguonc.com/api/film/ps) cat <<JSON
{"movie":{"name":"PS","time":"23 phút","thumb_url":"https://i/t.jpg","poster_url":"","category":{"1":{"group":{"name":"Thể loại"},"list":[{"name":"Phiêu lưu"}]},"2":{"group":{"name":"Quốc gia"},"list":[{"name":"Nhật Bản"}]}},
 "episodes":[{"server_name":"Vietsub #1","items":[{"name":"1","slug":"tap-1","embed":"https://e1.test/embed.php?hash=abc"},{"name":"2","slug":"tap-2","embed":"https://e1.test/embed.php?hash=def"}]},
  {"server_name":"Evil","items":[{"name":"1","slug":"tap-1","embed":"https://e1.test\"x/embed.php?hash=abc"}]}]}}
JSON
    ;;
    "https://e1.test/embed.php?hash=abc") echo "{\"turnstileEnabled\":false,\"preissued\":{\"playlistFormat\":\"hls\",\"playlist\":\"https://e1.test/pl\"}}" ;;
    *) exit 6 ;;
esac')
    local PATH="$bin:$PATH"
    out=$(meta "nguonc:ps") || return 1
    assert_eq '{"n":"PS","g":["Phiêu lưu"],"c":["Nhật Bản"],"p":"https://i/t.jpg","v":[["nguonc:ps:tap-1","1"],["nguonc:ps:tap-2","2"]]}' \
        "$(jq -c '{n: .name, g: .genres, c: .country, p: .poster, v: [.videos[] | [.id, .title]]}' <<< "$out")" "meta, one row per episode" || return 1
    assert_eq $'NguonC · Vietsub #1\thttps://e1.test/pl\tOrigin: https://e1.test\tReferer: https://e1.test/\tUser-Agent: Sudachi' \
        "$(streams "nguonc:ps:tap-1")" "bootstrapped playlist with embed headers; a malformed embed host is skipped" || return 1
    assert_contains "$(cat "$HOME/calls")" "Origin: https://e1.test" "bootstrap sent as the embed page" || return 1
}

test_nguonc_proxy() {
    local real_curl bin out seg
    real_curl=$(type -P curl)
    # Upstream as the proxy sees it: a playlist with a .png segment, the segment
    # bytes, and the headers it was given recorded per request.
    bin=$(fake_bin curl 'url=${@: -1}; printf "%s\n" "$*" >> "$HOME/upstream"
case "$url" in
    https://cdn.test/list.m3u8) printf "%s\n" "#EXTM3U" "#EXTINF:5.0," "seg0.png" "#EXT-X-ENDLIST" ;;
    https://cdn.test/seg0.png) printf "TSDATA" ;;
    *) exit 22 ;;
esac')
    STREAM_URL="https://cdn.test/list.m3u8"
    STREAM_HEADERS=("Referer: https://embed.test/")
    PATH="$bin:$PATH" nguonc_proxy_start || { echo "proxy did not start" >&2; return 1; }
    assert_contains "$STREAM_URL" "http://127.0.0.1:" "STREAM_URL points at the proxy" || { nguonc_proxy_stop; return 1; }
    assert_eq 0 "${#STREAM_HEADERS[@]}" "headers move into the proxy" || { nguonc_proxy_stop; return 1; }

    out=$("$real_curl" -fsS --max-time 10 "$STREAM_URL")
    seg=$(grep -v '^#' <<< "$out")
    assert_contains "$seg" "/s.ts?u=https%3A%2F%2Fcdn.test%2Fseg0.png&f=.ts" "segment URL ends in .ts, served by the proxy" || { nguonc_proxy_stop; return 1; }
    assert_eq "TSDATA" "$("$real_curl" -fsS --max-time 10 "$seg")" "segment bytes passed through" || { nguonc_proxy_stop; return 1; }
    assert_contains "$(cat "$HOME/upstream")" "-H Referer: https://embed.test/" "CDN headers sent upstream" || { nguonc_proxy_stop; return 1; }
    assert_eq 403 "$("$real_curl" -s -o /dev/null -w '%{http_code}' "${STREAM_URL%%\?*}?u=https%3A%2F%2Fevil.test%2Fx")" \
        "URLs it did not write itself are refused" || { nguonc_proxy_stop; return 1; }

    local pid=$NGUONC_PROXY_PID
    nguonc_proxy_stop
    sleep 0.3
    if kill -0 "$pid" 2>/dev/null; then echo "proxy still running after stop" >&2; return 1; fi
}

test_stream_url_nguonc() {
    resolve_stream() { STREAM_URL="https://cdn.test/nguonc-hls.m3u8"; STREAM_HEADERS=("Referer: x"); }
    nguonc_proxy_start() { STREAM_URL="http://127.0.0.1:1/p.m3u8"; STREAM_HEADERS=(); }
    stream_url "nguonc:a:tap-1" || return 1
    assert_eq "http://127.0.0.1:1/p.m3u8" "$STREAM_URL" "NguonC goes through the local proxy" || return 1

    nguonc_proxy_start() { return 1; }
    show_error() { echo "ERR $1"; }
    local out
    out=$(stream_url "nguonc:a:tap-1") && { echo "must fail without the proxy" >&2; return 1; }
    assert_contains "$out" "python3" "user told what is missing" || return 1
}

test_play_video_mpv() {
    local args="$TEST_HOME/mpv-args" bin
    bin=$(fake_bin mpv "printf '%s\n' \"\$@\" > '$args'")
    resolve_stream() { STREAM_URL="https://cdn.test/p.m3u8"; STREAM_HEADERS=("User-Agent: UA, with comma"); }
    kkphim_playlist() { return 1; }
    PLAYER_DEFAULT=mpv
    PATH="$bin:$PATH" play_video "kkphim:x:1" "T" || return 1
    assert_eq "https://cdn.test/p.m3u8" "$(head -1 "$args")" "resolved URL first" || return 1
    assert_contains "$(cat "$args")" "--http-header-fields-append=User-Agent: UA, with comma" "header verbatim" || return 1
    assert_contains "$(cat "$args")" "--demuxer-seekable-cache=yes" "seekable cache" || return 1
    [[ "$(cat "$args")" != *protocol_whitelist* ]] || { echo "whitelist only for local playlists" >&2; return 1; }
    local broken="$TEST_HOME/broken"
    mkdir -p "$broken" && printf '#!/bin/bash\nexit 2\n' > "$broken/mpv" && chmod +x "$broken/mpv"
    show_error() { :; }
    if PATH="$broken:$PATH" play_video "kkphim:x:1" "T"; then
        echo "an episode mpv could not play must not count as watched" >&2; return 1
    fi

    resolve_stream() { STREAM_URL="$CACHE/playlists/kkphim-x.m3u8"; STREAM_HEADERS=(); }
    PATH="$bin:$PATH" play_video "kkphim:x:1" "T" || return 1
    assert_contains "$(cat "$args")" '--demuxer-lavf-o=protocol_whitelist="https,http,file,tcp,tls,crypto,data"' "local playlist may load https segments" || return 1
    assert_eq "$CACHE/playlists/kkphim-x.m3u8" "$(head -1 "$args")" "no EDL yet: the playlist plays" || return 1
    mkdir -p "$CACHE/playlists"
    echo "# mpv EDL v0" > "$CACHE/playlists/kkphim-x.edl"
    PATH="$bin:$PATH" play_video "kkphim:x:1" "T" || return 1
    assert_eq "$CACHE/playlists/kkphim-x.edl" "$(head -1 "$args")" "mpv plays the EDL when present" || return 1
    resolve_stream() { STREAM_URL="https://cdn.test/p.m3u8"; STREAM_HEADERS=("User-Agent: UA, with comma"); }

    PATH="$bin:$PATH" play_video "https://old.example/ep.m3u8" "Old" || return 1
    assert_eq "https://old.example/ep.m3u8" "$(head -1 "$args")" "legacy playlist link played as is" || return 1
    : > "$args"
    show_error() { :; }
    if PATH="$bin:$PATH" play_video "https://embed11.streamc.xyz/embed.php?hash=x" "Old"; then
        echo "legacy player page must not reach mpv" >&2; return 1
    fi
    assert_eq "" "$(cat "$args")" "mpv not started for a player page" || return 1
    if PATH="$bin:$PATH" play_video "--script=x.m3u8" "Old"; then
        echo "non-http playlist must not reach mpv" >&2; return 1
    fi
}

test_play_video_vlc() {
    local args="$TEST_HOME/vlc-args" bin
    bin=$(fake_bin vlc "printf '%s\n' \"\$@\" > '$args'")
    resolve_stream() { STREAM_URL="https://cdn.test/p.m3u8"; STREAM_HEADERS=("Referer: https://embed.test/" "Origin: https://embed.test"); }
    kkphim_playlist() { return 1; }
    PLAYER_DEFAULT=vlc
    PATH="$bin:$PATH" play_video "kkphim:x:1" "T" || return 1
    assert_contains "$(cat "$args")" "--http-referrer=https://embed.test/" "referrer" || return 1
    assert_contains "$(cat "$args")" "--no-input-fast-seek" "accurate seek" || return 1
    assert_contains "$(cat "$args")" "--network-caching=3000" "network buffer" || return 1
}

test_preview_script() {
    local bin p out row
    bin=$(fake_bin curl 'echo "{\"status\":true,\"movie\":{\"time\":\"76 phút\",\"category\":[{\"name\":\"Hài\"},{\"name\":\"Nhạc\"}],\"content\":\"<p>Dòng một</p>\nDòng hai\"}}"')
    p=$(create_preview_script) || return 1
    # Search rows carry the source alternatives as a last field.
    row=$(format_movie_items <<< "Bocchi|2024|kkphim|kkphim:bocchi||kkphim:bocchi~Bocchi^nguonc:b~B")
    out=$(PATH="$bin:$PATH" TERM=dumb FZF_PREVIEW_COLUMNS=60 "$p" "$row" | sed 's/\x1b\[[0-9;]*m//g')
    assert_contains "$out" "2024 · kkphim · 76 phút" "year, provider and runtime on one line" || return 1
    assert_contains "$out" $'\nHài, Nhạc\n' "genres" || return 1
    assert_contains "$out" "Dòng một Dòng hai" "description without tags" || return 1
    [[ -s "$CACHE/$(hash_url "$API_KKPHIM/phim/bocchi").json" ]] || { echo "meta not cached" >&2; return 1; }
    out=$(PATH="$bin:$PATH" TERM=xterm-kitty "$p" "$row")
    [[ "$out" == *$'\e_Ga=d,d=A\e\\'* ]] || { echo "kitty: a row without a poster must clear the last one" >&2; return 1; }
}

test_vlc_plugin_check() {
    local bin
    bin=$(fake_bin vlc 'printf "  avcodec  FFmpeg audio/video decoder\n"')
    if PATH="$bin:$PATH" vlc_plays_hls; then
        echo "missing ts demuxer must be detected" >&2; return 1
    fi
    bin=$(fake_bin vlc 'printf "  ts  MPEG Transport Stream demuxer\n  avcodec  FFmpeg audio/video decoder\n"')
    PATH="$bin:$PATH" vlc_plays_hls || { echo "full VLC reported broken" >&2; return 1; }

    local only="$TEST_HOME/vlc-only" both="$TEST_HOME/vlc-mpv"
    mkdir -p "$only" "$both"
    printf '#!/bin/bash\n' > "$only/vlc"; chmod +x "$only/vlc"
    cp "$only/vlc" "$both/vlc"; cp "$only/vlc" "$both/mpv"
    show_error() { echo "WARN $1"; }
    assert_eq "mpv" "$(PLAYER_DEFAULT=vlc; PATH="$both"; check_player >/dev/null; printf '%s' "$PLAYER_DEFAULT")" "broken VLC falls back to mpv" || return 1
    assert_contains "$(PLAYER_DEFAULT=vlc; PATH="$only"; check_player)" "vlc-plugin-dvb vlc-plugin-ffmpeg" "user told which packages to install" || return 1
}

test_watch_episode_records_after_play() {
    meta() { echo '{"videos":[{"id":"kkphim:x:tap-1","title":"1"}]}'; }
    fzf() {
        local n
        n=$(cat "$TEST_HOME/fzf-calls" 2>/dev/null || echo 0)
        echo $((n + 1)) > "$TEST_HOME/fzf-calls"
        (( n < 2 )) && { printf 'enter\n'; head -1; }
    }
    play_video() { [[ -f "$TEST_HOME/play-ok" ]]; }
    show_error() { :; }
    watch_episode "kkphim:x" "X" >/dev/null
    assert_eq "" "$(cat "$HIST")" "failed playback is not recorded" || return 1

    rm -f "$TEST_HOME/fzf-calls"
    touch "$TEST_HOME/play-ok"
    watch_episode "kkphim:x" "X" >/dev/null
    assert_contains "$(cat "$HIST")" "|X - Tập 1|kkphim:x|kkphim:x:tap-1|1" "played episode recorded" || return 1
    assert_eq "kkphim:x|1" "$(cat "$PROGRESS")" "progress recorded" || return 1
}

test_browse_catalog() {
    local got=""
    # The lister runs in a command substitution, so pages are logged to a file.
    lister() { printf '%s %s\n' "$1" "$2" >> "$TEST_HOME/pages"; [[ "$2" == 1 ]] && echo "A|2024|kkphim|kkphim:a|"; }
    fzf() {
        local n
        n=$(cat "$TEST_HOME/fzf-n" 2>/dev/null || echo 0)
        echo $((n + 1)) > "$TEST_HOME/fzf-n"
        case "$n" in
            0) echo right ;;
            1) printf 'enter\n'; head -1 ;;
            *) cat > /dev/null ;;  # Esc
        esac
    }
    watch_episode() { got="$1|$2"; }
    browse_catalog "P" lister some/path
    assert_eq "some/path 1 some/path 2 some/path 1 some/path 1" "$(paste -sd' ' "$TEST_HOME/pages")" \
        "empty page 2 falls back to page 1, and page 1 shows again after the title" || return 1
    assert_eq "kkphim:a|A" "$got" "selection opens the title" || return 1
    assert_eq 3 "$(cat "$TEST_HOME/fzf-n")" "back from the episode list to this list, then Esc leaves" || return 1
}


test_download_episode() {
    local args="$TEST_HOME/dl-args" bin
    bin=$(fake_bin yt-dlp "printf '%s\n' \"\$@\" > '$args'")
    resolve_stream() { STREAM_URL="https://cdn.test/p.m3u8"; STREAM_HEADERS=("Referer: https://embed.test/"); }
    kkphim_playlist() { return 1; }
    local shown
    shown=$(PATH="$bin:$PATH" download_episode "kkphim:x:1" 'Frieren: Pháp Sư (Phần 2) - Tập 01 \c end')
    wait
    assert_contains "$shown" '\c end' "API title printed as text, not as an escape" || return 1
    assert_contains "$(cat "$args")" "Frieren_-_Pháp_Sư_(Phần_2)_-_Tập_01_-_c_end.mp4" "Vietnamese file name kept, backslash replaced" || return 1
    assert_eq $'https://cdn.test/p.m3u8\n--add-header\nReferer: https://embed.test/' "$(head -3 "$args")" "URL and header" || return 1
    local log
    IFS='|' read -r _ _ log _ < "$CACHE/downloads/tasks.log"
    assert_eq "0" "$(cat "$log.rc")" "exit status recorded" || return 1
}

test_download_queue() {
    local args="$TEST_HOME/dl-args" bin
    bin=$(fake_bin yt-dlp "printf '%s\n' \"\$1\" >> '$args'")
    stream_url() {
        [[ "$1" == *bad* ]] && return 1
        STREAM_URL="https://cdn.test/${1##*:}"; STREAM_HEADERS=()
    }
    PATH="$bin:$PATH" download_episode "kkphim:p:a" "P - Tập 1" "kkphim:p:bad" "P - Tập 2" "kkphim:p:c" "P - Tập 3" >/dev/null
    wait
    assert_eq $'https://cdn.test/a\nhttps://cdn.test/c' "$(cat "$args")" "episodes downloaded in order, each with its own link" || return 1
    assert_eq 3 "$(wc -l < "$CACHE/downloads/tasks.log")" "every episode listed in Tải về" || return 1
    local log
    log=$(awk -F'|' '/Tập 2/ {print $3}' "$CACHE/downloads/tasks.log")
    assert_eq 1 "$(cat "$log.rc")" "a link that fails later is recorded as an error" || return 1
}

test_download_local_playlist() {
    local args="$TEST_HOME/dl-local" bin
    bin=$(fake_bin yt-dlp "printf '%s\n' \"\$@\" > '$args'")
    resolve_stream() { STREAM_URL="$CACHE/playlists/kkphim-x.m3u8"; STREAM_HEADERS=(); }
    kkphim_playlist() { return 1; }
    PATH="$bin:$PATH" download_episode "kkphim:x:1" "Phim" >/dev/null
    wait
    assert_eq "file://$CACHE/playlists/kkphim-x.m3u8" "$(head -1 "$args")" "local playlist as file URL" || return 1
    assert_contains "$(cat "$args")" "--enable-file-urls" "yt-dlp allowed to read it" || return 1
}

test_view_downloads_status() {
    mkdir -p "$CACHE/downloads"
    local log="$CACHE/downloads/1_new.log"
    : > "$log"
    printf '%s|%s|%s\n' "Phim Mới" "new.mp4" "$log" > "$CACHE/downloads/tasks.log"
    printf '0\n' > "$log.rc"
    fzf() { cat > "$TEST_HOME/fzf-in"; }
    view_downloads
    assert_contains "$(cat "$TEST_HOME/fzf-in")" "xong" "rc=0 is complete" || return 1
    assert_contains "$(cat "$TEST_HOME/fzf-in")" "Phim Mới|$log" "title shown, log hidden" || return 1
}

test_watch_episode_list() {
    meta() { echo '{"videos":[{"id":"kkphim:x:tap-1","title":"Tập 1"},{"id":"kkphim:x:tap-2","title":"2|b"}]}'; }
    fzf() { cat > "$TEST_HOME/eps"; }
    watch_episode "kkphim:x" "X" >/dev/null
    assert_eq $'Tập 1|kkphim:x:tap-1\n2-b|kkphim:x:tap-2' "$(cat "$TEST_HOME/eps")" "episodes carry their ids" || return 1

    meta() { echo '{"videos":[]}'; }
    watch_episode "kkphim:y" "Y" >/dev/null
    assert_eq "Full|kkphim:y" "$(cat "$TEST_HOME/eps")" "movie without videos plays the title id" || return 1
}

test_search_script() {
    local bin s out
    bin=$(fake_bin curl 'url=${@: -1}; echo "$url" >> "$HOME/urls"
[[ $url == https://phimapi.com/* ]] && { echo "{\"data\":{\"items\":[{\"name\":\"KK\",\"slug\":\"kk\",\"year\":2024},{\"name\":\"Dup\",\"slug\":\"dup\",\"year\":2024}]}}"; exit; }
[[ $url == https://phim.nguonc.com/*page=1 ]] && { echo "{\"items\":[{\"name\":\"NC\",\"slug\":\"nc\"},{\"name\":\"Dup\",\"slug\":\"dup2\",\"year\":2024}]}"; exit; }
[[ $url == https://phim.nguonc.com/*page=2 ]] && { echo "{\"items\":[{\"name\":\"NC2\",\"slug\":\"nc2\"}]}"; exit; }
exit 22')
    s=$(create_search_script) || return 1
    out=$(PATH="$bin:$PATH" "$s" "BOCCHI" | cut -d'|' -f2,5)
    assert_eq $'KK|kkphim:kk\nDup|kkphim:dup\nNC|nguonc:nc\nNC2|nguonc:nc2' "$out" \
        "KKPhim then NguonC pages in order, the title on both merged into one row" || return 1
    assert_contains "$(cat "$HOME/urls")" "tim-kiem?keyword=BOCCHI&limit=64&page=1" "KKPhim asked for 64 titles" || return 1
    if grep -q 'limit=24' "$HOME/urls"; then echo "default limit must not override the search one" >&2; return 1; fi
    assert_eq "" "$(PATH="$bin:$PATH" "$s" "b")" "one-letter query ignored" || return 1
}

test_self_update() {
    local self="$TEST_HOME/bin/sudachi" bin out
    mkdir -p "$TEST_HOME/bin"
    printf '#!/bin/bash\necho old\n' > "$self"
    chmod 755 "$self"
    ln -s "$self" "$TEST_HOME/link"
    # The fake writes $NEW to the -o file.
    bin=$(fake_bin curl 'while [[ $# -gt 0 ]]; do [[ $1 == -o ]] && { printf "%b" "$NEW" > "$2"; shift; }; shift; done; [[ -n $FAIL ]] && exit 22; exit 0')
    out=$(PATH="$bin:$PATH" NEW='#!/bin/bash\necho new\n' self_update "$TEST_HOME/link")
    assert_contains "$out" "Đã cập nhật" "updated" || return 1
    assert_eq ok "$(cat "$CACHE/update-check")" "update clears the notice" || return 1
    assert_eq "new" "$("$TEST_HOME/link")" "new copy runs through the symlink" || return 1
    [[ -L "$TEST_HOME/link" ]] || { echo "symlink replaced by a file" >&2; return 1; }
    assert_eq 755 "$(stat -c %a "$self")" "mode kept" || return 1

    assert_contains "$(PATH="$bin:$PATH" NEW='#!/bin/bash\necho new\n' self_update "$self")" "mới nhất" "same file: nothing to do" || return 1
    for bad in 'FAIL=1' 'NEW=<html>portal</html>' 'NEW=#!/bin/bash\nif then\n'; do
        PATH="$bin:$PATH" env "$bad" bash -c "$(declare -f self_update); UA=x; self_update '$self'" >/dev/null \
            && { echo "bad download accepted: $bad" >&2; return 1; }
        assert_eq "new" "$("$self")" "old copy kept after: $bad" || return 1
    done
    assert_eq "" "$(find "$TEST_HOME/bin" -name 'sudachi.*')" "no temp files left" || return 1
    assert_contains "$(self_update "")" "chạy thẳng từ mạng" "nothing to replace under bash -c" || return 1
}

test_check_update() {
    local self="$TEST_HOME/sudachi" calls="$TEST_HOME/calls" bin
    printf '#!/bin/bash\necho v1\n' > "$self"
    bin=$(fake_bin curl "printf x >> '$calls'; [[ -n \${FAIL:-} ]] && exit 7; printf '%b' \"\$LATEST\"")
    LATEST='#!/bin/bash\necho v2\n' PATH="$bin:$PATH" check_update "$self"
    wait
    assert_eq new "$(cat "$CACHE/update-check")" "main differs: new" || return 1
    LATEST='#!/bin/bash\necho v2\n' PATH="$bin:$PATH" check_update "$self"
    wait
    assert_eq x "$(cat "$calls")" "checked at most once a day" || return 1

    touch -d "2 days ago" "$CACHE/update-check"
    FAIL=1 PATH="$bin:$PATH" check_update "$self"
    wait
    assert_eq new "$(cat "$CACHE/update-check")" "a failed check keeps the last answer" || return 1
    [[ -n "$(find "$CACHE/update-check" -mmin -5)" ]] || { echo "a failed check must also wait a day" >&2; return 1; }

    touch -d "2 days ago" "$CACHE/update-check"
    LATEST='#!/bin/bash\necho v1\n' PATH="$bin:$PATH" check_update "$self"
    wait
    assert_eq ok "$(cat "$CACHE/update-check")" "same as main: ok" || return 1

    echo new > "$CACHE/update-check"
    create_search_script() { echo true; }
    fzf() { printf '%s\n' "$@" > "$TEST_HOME/args"; return 130; }
    home
    assert_contains "$(cat "$TEST_HOME/args")" "có bản mới: sudachi -u" "home tells about it" || return 1
    echo ok > "$CACHE/update-check"
    home
    if grep -q 'bản mới' "$TEST_HOME/args"; then echo "no notice when up to date" >&2; return 1; fi
}

test_handle_cli_args() {
    local out
    out=$(bash "$SCRIPT" -h)
    assert_contains "$out" "--search" "help has search" || return 1
    assert_contains "$out" "--continue" "help has continue" || return 1
}

test_continue_plays_latest() {
    printf '%s\n' "100|Old|a|https://old|1" "200|New - Tập 2|b|https://new|2" > "$HIST"
    play_video() { echo "PLAY $1|$2"; }
    assert_contains "$(handle_cli_args -c)" "PLAY https://new|New - Tập 2" "latest row" || return 1
}

test_get_cache() {
    local counter="$TEST_HOME/count" bin out1 out2
    : > "$counter"
    bin=$(fake_bin curl "printf x >> '$counter'; echo '{\"items\":[]}'")
    out1=$(PATH="$bin:$PATH" get "https://api.test/a")
    out2=$(PATH="$bin:$PATH" get "https://api.test/a")
    assert_eq '{"items":[]}' "$out1" "body" || return 1
    assert_eq "$out1" "$out2" "cache returns same body" || return 1
    assert_eq "x" "$(cat "$counter")" "curl called once" || return 1

    touch -d "2 hours ago" "$CACHE/$(hash_url "https://api.test/a").json"
    PATH="$bin:$PATH" get "https://api.test/a" >/dev/null
    assert_eq "xx" "$(cat "$counter")" "stale answer fetched again" || return 1

    for body in "exit 22" "echo '{\"status\":false}'" "echo '{\"error\":\"x\"}'" "echo nope"; do
        bin=$(fake_bin curl "$body")
        if PATH="$bin:$PATH" get "https://api.test/b" >/dev/null; then echo "failure accepted: $body" >&2; return 1; fi
    done
    assert_eq 1 "$(find "$CACHE" -maxdepth 1 -name '*.json' | wc -l)" "failures not cached, no part files left" || return 1
}

test_migrate_k20_rows() {
    printf '%s\n' "1|A - Tập 1|series/kkphim:a|https://sc.k-20.xyz/stream/series/kkphim:a:tap-1.json|1" \
        "2|B - Full|series/nguonc:b|sudachi://local/stream/series/nguonc:b.json|Full" \
        "3|Cũ|old|https://old.example/ep.m3u8|3" > "$HIST"
    printf '%s\n' "1|A|series/kkphim:a|||k20" > "$FAV"
    printf '%s\n' "series/kkphim:a|1" > "$PROGRESS"
    source "$LIB"
    assert_eq $'1|A - Tập 1|kkphim:a|kkphim:a:tap-1|1\n2|B - Full|nguonc:b|nguonc:b|Full\n3|Cũ|old|https://old.example/ep.m3u8|3' \
        "$(cat "$HIST")" "addon ids reduced to provider ids, pre-K20 rows untouched" || return 1
    assert_eq "1|A|kkphim:a|||k20" "$(cat "$FAV")" "favorites" || return 1
    assert_eq "kkphim:a|1" "$(cat "$PROGRESS")" "progress" || return 1
}

test_record_history() {
    record_history "slug-1" $'Title | weird\nname' "http://url/1" "5" || return 1
    assert_contains "$(cat "$HIST")" "|Title - weird name|slug-1|http://url/1|5" "record shape" || return 1
    record_history "slug-1" "New Title" "http://url/2" "6" || return 1
    assert_eq 1 "$(wc -l < "$HIST")" "dedupe by slug" || return 1
    record_history "slug-2" "Other" "http://url/3" "1" || return 1
    assert_eq 2 "$(wc -l < "$HIST")" "append new slug" || return 1
}

test_home() {
    local now s out
    printf -v now '%(%s)T' -1
    printf '%s\n' \
        "$((now - 200000))|Frieren - Tập 01|kkphim:frieren|kkphim:frieren:tap-01|01" \
        "$((now - 7200))|Psyren - A - Tập 02|nguonc:p|nguonc:p:tap-2|2" \
        "$((now - 100))|Frieren - Tập 02|kkphim:frieren|kkphim:frieren:tap-02|02" \
        "1600000000|Cũ - Tập 3|old-slug|https://old.example/ep.m3u8|3" > "$HIST"
    s=$(create_search_script) || return 1
    out=$("$s" "" | sed 's/\x1b\[[0-9;]*m//g')
    assert_eq $'Frieren  Tập 02 · 1 phút trước|Frieren||kkphim|kkphim:frieren||
Psyren - A  Tập 2 · 2 giờ trước|Psyren - A||nguonc|nguonc:p||
Cũ - Tập 3  ngày trước' "$(sed 's/  [0-9]* ngày trước.*/  ngày trước/' <<< "$out")" \
        "history before typing: newest row per title, name without its episode" || return 1

    local got="" played=""
    watch_episode() { got="$1|$2"; }
    play_video() { played="$1|$2"; }
    view_downloads() { echo downloads >> "$TEST_HOME/keys"; }
    fzf() {
        local n
        n=$(cat "$TEST_HOME/n" 2>/dev/null || echo 0)
        echo $((n + 1)) > "$TEST_HOME/n"
        case "$n" in
            0) cat > "$TEST_HOME/rows"; printf '\nenter\n'; sed -n 2p "$TEST_HOME/rows" ;;
            1) printf '\nenter\n'; grep 'old.example' ;;
            2) printf '\nctrl-x\n'; grep 'Psyren' ;;
            3) printf '\nctrl-x\n'; grep 'old.example' ;;
            4) printf '\nctrl-d\n' ;;
            5) return 2 ;;
            *) printf '%s\n' "$@" > "$TEST_HOME/last-args"; return 130 ;;
        esac
    }
    home
    assert_eq "nguonc:p|Psyren - A" "$got" "a history row opens the episode list" || return 1
    assert_eq "https://old.example/ep.m3u8|Cũ - Tập 3" "$played" "pre-K20 rows still play directly" || return 1
    assert_eq 0 "$(grep -c 'nguonc:p\|old.example' "$HIST")" "^X forgets the title, pre-K20 rows too" || return 1
    assert_eq downloads "$(cat "$TEST_HOME/keys")" "keys open the other screens" || return 1
    [[ ! -e "$TEST_HOME/last-args" ]] || { echo "an fzf error must leave, not loop" >&2; return 1; }
}

test_watch_episode_cursor() {
    meta() { echo '{"videos":[{"id":"x:1","title":"1"},{"id":"x:2","title":"2"},{"id":"x:3","title":"3"}]}'; }
    fzf() { printf '%s\n' "$@" > "$TEST_HOME/fzf-args"; cat > /dev/null; }
    watch_episode "kkphim:x" "X" >/dev/null
    assert_contains "$(cat "$TEST_HOME/fzf-args")" "load:pos(1)" "nothing watched: first episode" || return 1

    record_progress "kkphim:x" "2"
    watch_episode "kkphim:x" "X" >/dev/null
    assert_contains "$(cat "$TEST_HOME/fzf-args")" "load:pos(3)" "cursor on the episode after the last watched" || return 1
    assert_contains "$(cat "$TEST_HOME/fzf-args")" "tiếp: Tập 3" "header names it" || return 1

    record_progress "kkphim:x" "3"
    watch_episode "kkphim:x" "X" >/dev/null
    assert_contains "$(cat "$TEST_HOME/fzf-args")" "load:pos(3)" "last episode watched: stays on it" || return 1
    assert_contains "$(cat "$TEST_HOME/fzf-args")" "đã xem hết, tập cuối: Tập 3" "header says it was watched" || return 1

    record_progress "kkphim:x" "Tập 01"
    watch_episode "kkphim:x" "X" >/dev/null
    assert_contains "$(cat "$TEST_HOME/fzf-args")" "load:pos(1)" "unknown saved episode: first episode" || return 1
    if grep -q "đã xem\|tiếp:" "$TEST_HOME/fzf-args"; then echo "no claim for an episode that is not listed" >&2; return 1; fi
}


test_rewrite_rows_keeps_dir_clean() {
    record_history "a" "A" "http://u" "1" || return 1
    add_favorite "A" "a" || return 1
    remove_favorite "a" || return 1
    assert_eq "" "$(find "$CONF" -name '*.log.*')" "no temp files left next to the logs" || return 1
    assert_eq "" "$(cat "$FAV")" "favorite removed" || return 1
}

test_record_progress() {
    record_progress "slug-1" "5" || return 1
    record_progress "slug-1" "6" || return 1
    assert_eq "slug-1|6" "$(cat "$PROGRESS")" "progress updated" || return 1
    record_progress "slug-2" "1" || return 1
    assert_eq 2 "$(wc -l < "$PROGRESS")" "two slugs" || return 1
}

test_favorites() {
    add_favorite $'Title | X' "kkphim:a" || return 1
    assert_eq "Title - X|kkphim:a" "$(cut -d'|' -f2- "$FAV")" "row shape" || return 1
    add_favorite "Title Y" "kkphim:a" || return 1
    assert_eq 1 "$(wc -l < "$FAV")" "dedupe by id" || return 1
    add_favorite "B" "nguonc:b" || return 1

    local got=""
    watch_episode() { got="$1|$2"; }
    fzf() {
        [[ -e "$TEST_HOME/fav-shown" ]] && return 130  # Esc on the second visit
        touch "$TEST_HOME/fav-shown"
        printf 'enter\n'; grep 'nguonc:b'
    }
    favorites
    assert_eq "nguonc:b|B" "$got" "opens the title, then the list shows again" || return 1

    remove_favorite "kkphim:a" || return 1
    assert_eq 1 "$(wc -l < "$FAV")" "removed" || return 1
}

test_load_settings() {
    assert_eq "mpv" "$PLAYER_DEFAULT" "default player" || return 1
    printf '%s\n' 'PLAYER_DEFAULT = "vlc"' '# comment' 'SOURCE=phimapi' 'SEARCH_SOURCES=vsmov' > "$CONFIG_FILE"
    load_settings
    assert_eq "vlc" "$PLAYER_DEFAULT" "quoted player, old keys ignored" || return 1
    printf 'PLAYER_DEFAULT=mplayer\n' > "$CONFIG_FILE"
    load_settings
    assert_eq "vlc" "$PLAYER_DEFAULT" "unknown player ignored" || return 1
}

test_save_settings() {
    PLAYER_DEFAULT=vlc
    save_settings
    assert_eq "PLAYER_DEFAULT=vlc" "$(cat "$CONFIG_FILE")" "config file" || return 1
    VERSION_PREF="Lồng Tiếng"
    save_settings
    VERSION_PREF=""
    load_settings
    assert_eq "Lồng Tiếng" "$VERSION_PREF" "version preference round trip" || return 1
    printf 'VERSION_PREF=Bất kỳ\n' > "$CONFIG_FILE"
    VERSION_PREF=""
    load_settings
    assert_eq "" "$VERSION_PREF" "unknown version ignored" || return 1
    printf 'PLAYER_DEFAULT=vlc\n' > "$CONFIG_FILE"
    PLAYER_DEFAULT=mpv
    load_settings
    assert_eq "vlc" "$PLAYER_DEFAULT" "round trip" || return 1
}

test_stream_url_ids() {
    resolve_stream() { STREAM_URL="https://cdn.test/a.m3u8"; STREAM_HEADERS=(); }
    kkphim_playlist() { return 1; }
    stream_url "kkphim:a:tap-1" || { echo "episode id refused" >&2; return 1; }
    if stream_url "vsmov:a:1" || stream_url "https://sc.k-20.xyz/stream/series/vsmov:a:1.json"; then
        echo "providers without an API must not resolve" >&2; return 1
    fi
}

test_clear_cache() {
    mkdir -p "$CACHE/desc" "$CACHE/downloads" "$CONF/cache/segments"
    : > "$CACHE/api.json"
    : > "$CACHE/desc/poster.img"
    local done_log="$CACHE/downloads/1_done.log" live_log="$CACHE/downloads/2_live.log"
    : > "$done_log"
    printf '0\n' > "$done_log.rc"
    : > "$live_log"
    printf '%s\n' "Xong|done.mp4|$done_log" "Đang|live.mp4|$live_log" > "$CACHE/downloads/tasks.log"
    clear_cache >/dev/null
    [[ ! -e "$CACHE/api.json" && ! -e "$CACHE/desc" ]] || { echo "cache left" >&2; return 1; }
    [[ ! -e "$CONF/cache" ]] || { echo "old cache dir under config left" >&2; return 1; }
    [[ ! -e "$done_log" && ! -e "$done_log.rc" ]] || { echo "finished download log left" >&2; return 1; }
    [[ -f "$live_log" ]] || { echo "running download log removed" >&2; return 1; }
    assert_eq "Đang|live.mp4|$live_log" "$(cat "$CACHE/downloads/tasks.log")" "only the running download stays listed" || return 1
}

test_check_dependencies_fzf_version() {
    local bin
    bin=$(fake_bin fzf 'echo "0.44.1 (debian)"')
    ( PATH="$bin:$PATH"; check_dependencies ) >/dev/null
    assert_eq 1 "$?" "fzf older than 0.60 refused" || return 1
    bin=$(fake_bin fzf 'echo "0.60.0 (abc)"')
    ( PATH="$bin:$PATH"; check_dependencies ) >/dev/null
    assert_eq 0 "$?" "fzf 0.60 accepted" || return 1
    assert_eq "--wrap" "$(PATH="$bin:$PATH"; check_dependencies; printf '%s' "${FZF_OPTS[-1]}")" "0.60 wraps by character" || return 1
    bin=$(fake_bin fzf 'echo "0.75.0 (abc)"')
    assert_eq $'--wrap=word\n--gutter= ' "$(PATH="$bin:$PATH"; check_dependencies; printf '%s\n' "${FZF_OPTS[@]: -2}")" \
        "0.68+ wraps whole words, 0.66+ hides the gutter" || return 1
}

test_check_dependencies_missing() {
    local minbin="$TEST_HOME/minbin"
    mkdir -p "$minbin"
    ( export PATH="$minbin"; check_dependencies ) >/dev/null
    assert_eq 1 "$?" "exit 1 when deps missing" || return 1
}

test_check_player() {
    local bin="$TEST_HOME/playerbin" empty="$TEST_HOME/emptybin"
    mkdir -p "$bin" "$empty"
    ln -s "$(type -P true)" "$bin/vlc"
    assert_eq "vlc" "$(PLAYER_DEFAULT=mpv; PATH="$bin"; check_player; printf '%s' "$PLAYER_DEFAULT")" "falls back to vlc" || return 1
    ( PATH="$empty"; check_player ) >/dev/null
    assert_eq 1 "$?" "exit 1 when no player" || return 1
}

test_select_player() {
    local bin both="$TEST_HOME/both"
    bin=$(fake_bin mpv ':')
    mkdir -p "$both"; cp "$bin/mpv" "$both/mpv"; cp "$bin/mpv" "$both/vlc"
    fzf() { local l; : > "$TEST_HOME/menu"; while IFS= read -r l; do printf '%s\n' "$l" >> "$TEST_HOME/menu"; done; return 130; }
    ( PATH="$bin"; select_player )
    assert_eq "mpv (đang dùng)|mpv" "$(sed 's/^$/EMPTY/' "$TEST_HOME/menu")" "one player: one row" || return 1
    ( PATH="$both"; select_player )
    assert_eq $'mpv (đang dùng)|mpv\nvlc|vlc' "$(cat "$TEST_HOME/menu")" "both" || return 1
    fzf() { tail -1; }
    vlc_plays_hls() { :; }
    ( PATH="$both:$PATH"; select_player )
    assert_eq "PLAYER_DEFAULT=vlc" "$(cat "$CONFIG_FILE")" "the pick is saved" || return 1
}

test_temp_files() {
    local s bin lib_copy="$TEST_HOME/lib.sh"
    s=$(create_search_script) || return 1
    assert_contains "$s" "$RUN/" "search script in the run directory" || return 1
    assert_contains "$PREVIEW" "$RUN/" "preview script too" || return 1

    # What fzf does on a keystroke: SIGKILL while the fetches hang.
    bin=$(fake_bin curl 'sleep 5')
    ( PATH="$bin:$PATH" exec setsid "$s" "naruto" ) >/dev/null 2>&1 &
    local pid=$!
    sleep 0.3
    [[ -n "$(find "$RUN" -name 'q.*')" ]] || { echo "query directory must be inside RUN" >&2; return 1; }
    kill -KILL -- "-$pid" 2>/dev/null
    cleanup
    [[ ! -e "$RUN" ]] || { echo "cleanup left the run directory" >&2; return 1; }

    # Next start: a dead process's directory goes, an open window's stays.
    command sleep 30 & local alive=$!
    mkdir -p "$CACHE/run/$alive" "$CACHE/run/4194999"
    : > "$CACHE/preview.old.sh"; touch -d "3 days ago" "$CACHE/preview.old.sh"
    cp "$LIB" "$lib_copy"
    bash "$lib_copy"
    kill "$alive"
    [[ -d "$CACHE/run/$alive" && ! -e "$CACHE/run/4194999" ]] || { echo "wrong run directories removed" >&2; return 1; }
    [[ ! -e "$CACHE/preview.old.sh" ]] || { echo "old temp script left" >&2; return 1; }
    assert_eq "$alive" "$(ls "$CACHE/run")" "a finished run leaves nothing" || return 1
}

test_preview_partial_poster() {
    local bin chafa row="x|A|2024|kkphim|kkphim:a|https://img.test/a.jpg|"
    # The first download is cut off (curl exits 28 with a part written), the second is whole.
    bin=$(fake_bin curl 'out=""; for ((i=1; i<=$#; i++)); do [[ "${!i}" == -o ]] && { j=$((i+1)); out="${!j}"; }; done
[[ -n "$out" ]] || exit 22
if [[ -e "$HOME/whole" ]]; then printf WHOLE > "$out"; else printf PA > "$out"; exit 28; fi')
    chafa=$(fake_bin chafa ':')
    PATH="$bin:$chafa:$PATH" TERM=dumb "$PREVIEW" "$row" >/dev/null
    assert_eq "" "$(find "$CACHE/desc" -type f)" "a cut-off poster is not cached" || return 1
    touch "$HOME/whole"
    PATH="$bin:$chafa:$PATH" TERM=dumb "$PREVIEW" "$row" >/dev/null
    assert_eq "WHOLE" "$(cat "$CACHE"/desc/*.img)" "a whole one is" || return 1
}

test_preview_tmux() {
    local bin row="x|A|2024|kkphim|kkphim:a|https://img.test/a.jpg|" v
    bin=$(fake_bin chafa 'echo "FMT $2"')
    ln -s "$(fake_bin curl 'exit 22')/curl" "$bin/curl"
    mkdir -p "$CACHE/desc"; echo img > "$CACHE/desc/$(hash_url "https://img.test/a.jpg").img"
    printf '#!/bin/bash\necho png\n' > "$bin/magick"; chmod +x "$bin/magick"
    unset TMUX STY GHOSTTY_RESOURCES_DIR
    assert_contains "$(PATH="$bin:$PATH" TERM=xterm-kitty KITTY_WINDOW_ID=1 "$PREVIEW" "$row")" "FMT kitty" "kitty graphics in kitty" || return 1
    for v in TMUX STY; do
        assert_contains "$(export "$v=x"; PATH="$bin:$PATH" TERM=tmux-256color KITTY_WINDOW_ID=1 "$PREVIEW" "$row")" "FMT symbols" "text blocks with $v" || return 1
    done
}

test_kkphim_streams_cached() {
    local bin
    bin=$(fake_bin curl 'url=${@: -1}; echo "$url" >> "$HOME/urls"
[[ "$url" == https://phimapi.com/phim/ps ]] && { echo "{\"status\":true,\"movie\":{\"name\":\"PS\"},\"episodes\":[{\"server_name\":\"Vietsub\",\"server_data\":[{\"name\":\"1\",\"slug\":\"tap-1\",\"link_m3u8\":\"https://c/v1.m3u8\"}]}]}"; exit; }
exit 7')
    local PATH="$bin:$PATH"
    meta "kkphim:ps" >/dev/null || return 1
    assert_eq $'KKPhim · Vietsub\thttps://c/v1.m3u8' "$(streams "kkphim:ps:tap-1")" "stream from the cached answer" || return 1
    assert_eq 1 "$(grep -c phimapi "$HOME/urls")" "title asked for once" || return 1

    stream_url "kkphim:ps:tap-1" || return 1
    streams "kkphim:ps:tap-1" >/dev/null
    assert_eq 2 "$(grep -c phimapi "$HOME/urls")" "asked again after its playlist failed" || return 1
}

test_rewrite_rows_two_windows() {
    command -v flock >/dev/null || return 0
    local w i
    for w in a b c; do
        ( for i in {1..15}; do rewrite_rows "$HIST" 3 "$w$i" "1|T|$w$i|e|1"; done ) &
    done
    wait
    assert_eq 45 "$(wc -l < "$HIST")" "no row lost" || return 1

    # Without flock it still saves.
    local bin="$TEST_HOME/noflock" t
    mkdir -p "$bin"
    for t in awk mktemp mv rm; do ln -s "$(type -P "$t")" "$bin/$t"; done
    PATH="$bin" rewrite_rows "$HIST" 3 "z" "1|T|z|e|1" || return 1
    assert_eq 46 "$(wc -l < "$HIST")" "saved without flock" || return 1
}

test_vlc_notice() {
    local both="$TEST_HOME/vlc-mpv"
    mkdir -p "$both"
    printf '#!/bin/bash\n' > "$both/vlc"; chmod +x "$both/vlc"; cp "$both/vlc" "$both/mpv"
    show_error() { echo "PAUSE" >> "$TEST_HOME/pauses"; }
    PLAYER_DEFAULT=vlc
    PATH="$both:$PATH" check_player
    [[ ! -e "$TEST_HOME/pauses" ]] || { echo "startup must not pause" >&2; return 1; }
    fzf() { printf '%s\n' "$@" > "$TEST_HOME/args"; return 130; }
    home
    assert_contains "$(cat "$TEST_HOME/args")" "VLC thiếu plugin, đang dùng mpv" "home says why mpv plays" || return 1
}

test_nguonc_fixed_path() {
    local bin first
    bin=$(fake_bin curl 'for ((i=1; i<=$#; i++)); do [[ "${!i}" == -o ]] && { j=$((i+1)); echo "#EXTM3U ${*: -3:1}" > "${!j}"; }; done; exit 0')
    resolve_stream() { STREAM_URL="https://cdn.test/$RANDOM.m3u8"; STREAM_HEADERS=("Referer: x"); }
    nguonc_proxy_start() { STREAM_URL="http://127.0.0.1:$RANDOM/p.m3u8?u=$RANDOM"; STREAM_HEADERS=(); }
    PATH="$bin:$PATH" stream_url "nguonc:a:tap-1" || return 1
    first="$STREAM_URL"
    assert_contains "$(cat "$first")" "#EXTM3U" "a local copy of the playlist" || return 1
    PATH="$bin:$PATH" stream_url "nguonc:a:tap-1" || return 1
    assert_eq "$first" "$STREAM_URL" "same path next time, so mpv finds its position" || return 1
    PATH="$bin:$PATH" stream_url "nguonc:a:tap-2" || return 1
    [[ "$first" != "$STREAM_URL" ]] || { echo "episodes must not share a position" >&2; return 1; }
    assert_eq 2 "$(find "$CACHE/playlists" -type f | wc -l)" "no part files left" || return 1
}

test_unfinished_episode() {
    local bin
    meta() { echo '{"videos":[{"id":"kkphim:x:1","title":"1"},{"id":"kkphim:x:2","title":"2"},{"id":"kkphim:x:3","title":"3"}]}'; }
    stream_url() { STREAM_URL="https://cdn.test/p.m3u8"; STREAM_HEADERS=(); }
    bin=$(fake_bin mpv 'cat "$HOME/mpv-out"')
    local PATH="$bin:$PATH"
    fzf() { printf '%s\n' "$@" > "$TEST_HOME/args"; cat >/dev/null; }

    printf 'POS 1.5\nPOS 42.7\nExiting... (Quit)\n' > "$HOME/mpv-out"
    play_episode "kkphim:x" "X" "2" "kkphim:x:2" || return 1
    assert_eq "kkphim:x|2|42" "$(cat "$PROGRESS")" "quit at 42%" || return 1
    watch_episode "kkphim:x" "X" >/dev/null
    assert_contains "$(cat "$TEST_HOME/args")" "load:pos(2)" "cursor stays on it" || return 1
    assert_contains "$(cat "$TEST_HOME/args")" "đang xem dở: Tập 2 (42%)" "header says so" || return 1

    printf 'Exiting... (Quit)\n' > "$HOME/mpv-out"
    play_episode "kkphim:x" "X" "2" "kkphim:x:2"
    assert_eq "kkphim:x|2|42" "$(cat "$PROGRESS")" "quit while loading: position kept" || return 1
    play_episode "kkphim:x" "X" "1" "kkphim:x:1"
    assert_eq "kkphim:x|1|0" "$(cat "$PROGRESS")" "another episode quit while loading: not watched" || return 1

    local out
    for out in 'POS 93.1\nExiting... (Quit)\n' 'POS 99.9\nExiting... (End of file)\n' ''; do
        printf "$out" > "$HOME/mpv-out"
        play_episode "kkphim:x" "X" "2" "kkphim:x:2"
        assert_eq "kkphim:x|2" "$(cat "$PROGRESS")" "watched after: $out" || return 1
    done
    watch_episode "kkphim:x" "X" >/dev/null
    assert_contains "$(cat "$TEST_HOME/args")" "tiếp: Tập 3" "then the next one" || return 1
}

test_continue_next_episode() {
    meta() { echo '{"videos":[{"id":"kkphim:x:1","title":"1"},{"id":"kkphim:x:2","title":"2"}]}'; }
    play_video() { echo "$1|$2" >> "$TEST_HOME/played"; export PLAY_PCT; PLAY_PCT=$(cat "$TEST_HOME/pct" 2>/dev/null); }
    record_history "kkphim:x" "X - Y - Tập 1" "kkphim:x:1" "1"
    record_progress "kkphim:x" "1" "30"
    echo 55 > "$TEST_HOME/pct"
    ( handle_cli_args -c ) >/dev/null
    assert_eq "kkphim:x:1|X - Y - Tập 1" "$(tail -1 "$TEST_HOME/played")" "unfinished: the same episode" || return 1
    assert_eq "kkphim:x|1|55" "$(cat "$PROGRESS")" "progress recorded" || return 1

    record_progress "kkphim:x" "1"
    : > "$TEST_HOME/pct"
    ( handle_cli_args -c ) >/dev/null
    assert_eq "kkphim:x:2|X - Y - Tập 2" "$(tail -1 "$TEST_HOME/played")" "watched: the next one" || return 1
    assert_contains "$(cat "$HIST")" "|X - Y - Tập 2|kkphim:x|kkphim:x:2|2" "history moves on" || return 1

    ( handle_cli_args -c ) >/dev/null
    assert_eq "kkphim:x:2|X - Y - Tập 2" "$(tail -1 "$TEST_HOME/played")" "last episode: plays again" || return 1
    meta() { return 1; }
    ( handle_cli_args -c ) >/dev/null
    assert_eq 4 "$(wc -l < "$TEST_HOME/played")" "no answer about the title: the saved episode plays" || return 1
}

test_source_down() {
    local bin s
    # NguonC refuses the connection, KKPhim finds nothing.
    bin=$(fake_bin curl '[[ ${@: -1} == https://phimapi.com/* ]] && { echo "{\"data\":{\"items\":[]}}"; exit; }
[[ -e "$HOME/http-error" ]] && exit 22; exit 7')
    s=$(create_search_script) || return 1
    assert_eq "" "$(PATH="$bin:$PATH" "$s" "naruto")" "no message among the rows" || return 1
    assert_eq $'\nkhông kết nối được NguonC' "$(cat "$RUN/notice")" "the source that failed is named, not the empty one" || return 1
    "$s" "" >/dev/null
    [[ ! -e "$RUN/notice" ]] || { echo "notice left over the history" >&2; return 1; }

    fzf() { printf '%s\n' "$@" > "$TEST_HOME/args"; return 130; }
    home
    assert_contains "$(cat "$TEST_HOME/args")" "transform-header:cat '$RUN/header' '$RUN/notice'" "home shows it" || return 1

    show_error() { echo "ERR $1"; }
    assert_eq "ERR Không kết nối được NguonC" "$(PATH="$bin:$PATH" browse_catalog P nguonc_list films/x)" "catalog without network" || return 1
    assert_eq "ERR Không có kết quả" "$(PATH="$bin:$PATH" browse_catalog P kkphim_list x)" "empty catalog" || return 1
}

test_search_slow_source() {
    local bin s out start
    bin=$(fake_bin curl '[[ ${@: -1} == https://phimapi.com/* ]] && { echo "{\"data\":{\"items\":[{\"name\":\"KK\",\"slug\":\"kk\",\"year\":2024}]}}"; exit; }
sleep 3.5; [[ ${@: -1} == *page=1 ]] && echo "{\"items\":[{\"name\":\"NC\",\"slug\":\"nc\"}]}" || echo "{\"items\":[]}"')
    s=$(create_search_script) || return 1
    start=${EPOCHREALTIME/[.,]/}
    out=$(PATH="$bin:$PATH" "$s" "naruto" | cut -d'|' -f5)
    (( ${EPOCHREALTIME/[.,]/} - start < 3200000 )) || { echo "waited for the slow source" >&2; return 1; }
    assert_eq "kkphim:kk" "$out" "rows of the source that answered" || return 1
    assert_contains "$(cat "$RUN/notice")" "NguonC chưa trả lời" "the missing one is named" || return 1
    sleep 1.8
    out=$(PATH="$bin:$PATH" "$s" "naruto" | cut -d'|' -f5)
    assert_eq $'kkphim:kk\nnguonc:nc' "$out" "its late answer was cached for the next try" || return 1

    # Nothing to show yet: wait for the slow source however long it takes.
    bin=$(fake_bin curl '[[ ${@: -1} == https://phimapi.com/* ]] && exit 7
sleep 2.5; echo "{\"items\":[{\"name\":\"B\",\"slug\":\"b\"}]}"')
    out=$(PATH="$bin:$PATH" "$s" "bleach" | cut -d'|' -f5 | head -1)
    assert_eq "nguonc:b" "$out" "a dead source does not cut the live one short" || return 1
}

test_group_original_names() {
    local out
    out=$(group_results <<'ROWS' | cut -d'|' -f1,3
Frieren: Pháp Sư (Phần 2)|2026|kkphim|kkphim:f2||Frieren: Beyond Journey's End (Season 2)
Frieren: Pháp Sư (Phần 1)|2026|kkphim|kkphim:f1||Frieren: Beyond Journey's End (Season 1)
Siêu Nhân Và Người Dơi|2009|kkphim|kkphim:sb||Superman/Batman: Public Enemies
Một|2020|kkphim|kkphim:o1||Same Name
Hai|2020|kkphim|kkphim:o2||Same Name
Không Năm||kkphim|kkphim:ny||No Year
Pháp Sư (Phần 1)|2026|nguonc|nguonc:f1||Sousou no Frieren, Frieren: Beyond Journey’s End
Pháp Sư|2026|nguonc|nguonc:f2||Sousou no Frieren 2nd Season, Frieren: Beyond Journey's End Season 2
Super Man Batman|2009|nguonc|nguonc:sb||Superman/Batman: Public Enemies
Pháp Sư Cũ|2019|nguonc|nguonc:f0||Frieren: Beyond Journey's End
Ba||nguonc|nguonc:ny||No Year
ROWS
)
    assert_eq $'Frieren: Pháp Sư (Phần 2)|kkphim, nguonc
Frieren: Pháp Sư (Phần 1)|kkphim, nguonc
Siêu Nhân Và Người Dơi|kkphim, nguonc
Một|kkphim
Hai|kkphim
Không Năm|kkphim
Pháp Sư Cũ|nguonc
Ba|nguonc' "$out" "merged by original name, but not across seasons, years, or within a source" || return 1
}

test_manage_downloads() {
    local bin log played
    bin=$(fake_bin yt-dlp 'printf "%s\n" "$@" > "$HOME/dl-args"; exec sleep 20')
    bin="$bin:$(fake_bin mpv 'printf "%s\n" "$1" >> "$HOME/played"')"
    local PATH="$bin:$PATH"
    stream_url() { STREAM_URL="https://cdn.test/a"; STREAM_HEADERS=(); export STREAM_LABEL="KKPhim · Vietsub"; echo "$VERSION_PREF" >> "$TEST_HOME/versions"; }
    show_error() { echo "$1" >> "$TEST_HOME/errors"; }
    notify-send() { echo "$*" >> "$TEST_HOME/notices"; }
    # Each visit presses the next key of $keys on the first row.
    fzf() {
        local k
        k=$(sed -n 1p "$TEST_HOME/keys"); sed -i 1d "$TEST_HOME/keys"
        [[ -n "$k" ]] && { echo "$k"; head -1 | tee -a "$TEST_HOME/rows"; }
    }
    download_episode "kkphim:x:1" "100% X - Tập 1" >/dev/null
    wait_until listed 1
    log=$(head -1 "$TASKS" | cut -d'|' -f3)
    wait_until state_is running "$log"
    log=$(cut -d'|' -f3 "$TASKS")
    assert_eq "100% X - Tập 1|100%_X_-_Tập_1.mp4|$log|kkphim:x:1" "$(cat "$TASKS")" "row" || return 1
    wait_until grep -qs '/100%%_X' "$TEST_HOME/dl-args"
    assert_contains "$(tail -1 "$TEST_HOME/dl-args")" "/100%%_X_-_Tập_1.mp4" "% escaped in the output template" || return 1
    assert_eq running "$(download_state "$log")" "alive" || return 1

    printf '%s\n' enter ctrl-r ctrl-x > "$TEST_HOME/keys"
    view_downloads
    assert_eq $'Tập này chưa tải xong\nTập này đang tải' "$(cat "$TEST_HOME/errors")" "a running one cannot be played or restarted" || return 1
    assert_eq cancelled "$(download_state "$log")" "^X stops it" || return 1
    if grep -q "Lỗi" "$TEST_HOME/notices"; then echo "a cancel is not an error" >&2; return 1; fi

    fake_bin yt-dlp 'exit 0' >/dev/null
    echo ctrl-r > "$TEST_HOME/keys"
    view_downloads
    wait
    assert_eq "KKPhim · Vietsub" "$(tail -1 "$TEST_HOME/versions")" "retry asks for the same version" || return 1
    assert_eq 1 "$(wc -l < "$TASKS")" "retry replaces the row" || return 1
    log=$(cut -d'|' -f3 "$TASKS")
    assert_eq finished "$(download_state "$log")" "finished" || return 1

    : > "$DL/100%_X_-_Tập_1.mp4"
    printf '%s\n' enter ctrl-x > "$TEST_HOME/keys"
    view_downloads
    assert_eq "$DL/100%_X_-_Tập_1.mp4" "$(cat "$HOME/played")" "Enter plays the file" || return 1
    [[ ! -s "$TASKS" && ! -e "$log" && -e "$DL/100%_X_-_Tập_1.mp4" ]] || { echo "^X must forget the row and keep the file" >&2; return 1; }

    # Rows of earlier versions, and a pid that now belongs to someone else.
    : > "$CACHE/downloads/old.log"; echo "Cũ|c.mp4|$CACHE/downloads/old.log" > "$TASKS"
    assert_eq running "$(download_state "$CACHE/downloads/old.log")" "old row: log just moved" || return 1
    echo "$BASHPID 1" > "$CACHE/downloads/old.log.pid"
    assert_eq stopped "$(download_state "$CACHE/downloads/old.log")" "reused pid is not the download" || return 1
}

test_download_queue_waiting() {
    local bin a b c
    bin=$(fake_bin yt-dlp 'echo "${@: -1}" >> "$HOME/started"; while [[ -d "$HOME" && ! -e "$HOME/go" ]]; do sleep 0.05; done')
    local PATH="$bin:$PATH"
    stream_url() { STREAM_URL="https://cdn.test/a"; STREAM_HEADERS=(); }
    notify-send() { :; }
    download_episode "kkphim:x:1" "X - Tập 1" "kkphim:x:2" "X - Tập 2" "kkphim:x:3" "X - Tập 3" >/dev/null
    wait_until listed 3 || { echo "the whole queue must be listed at once" >&2; touch "$HOME/go"; return 1; }
    { read -r a; read -r b; read -r c; } < <(cut -d'|' -f3 "$TASKS")
    wait_until state_is running "$a"
    assert_eq "running waiting waiting" "$(download_state "$a") $(download_state "$b") $(download_state "$c")" "states" || return 1
    if cancel_download "$b"; then echo "a waiting row has no yt-dlp to kill: that pid is the queue" >&2; return 1; fi

    forget_download "$b"
    clear_cache >/dev/null
    assert_eq 2 "$(wc -l < "$TASKS")" "Xóa cache keeps running and waiting ones" || return 1
    touch "$HOME/go"
    wait
    assert_eq $'X_-_Tập_1.mp4\nX_-_Tập_3.mp4' "$(sed 's|.*/||' "$HOME/started")" "a removed one is skipped" || return 1
    assert_eq "finished finished" "$(download_state "$a") $(download_state "$c")" "the rest finished" || return 1
}

test_auto_next() {
    local bin
    meta() { echo '{"videos":[{"id":"kkphim:x:1","title":"1"},{"id":"kkphim:x:2","title":"2"},{"id":"kkphim:x:3","title":"3"}]}'; }
    streams() { printf 'KKPhim · Vietsub\thttps://c/%s-v.m3u8\nKKPhim · Lồng Tiếng\thttps://c/%s-l.m3u8\n' "${1##*:}" "${1##*:}"; }
    kkphim_playlist() { return 1; }
    # The user picks the second version, once.
    fzf() { echo ask >> "$TEST_HOME/asked"; tail -1; }
    bin=$(fake_bin mpv 'echo "$1" >> "$HOME/played"
if [[ "$1" == *"$(cat "$HOME/quit-at")"* ]]; then printf "POS 95\nExiting... (Quit)\n"; else echo "Exiting... (End of file)"; fi')
    local PATH="$bin:$PATH"

    echo none > "$HOME/quit-at"
    play_episode "kkphim:x" "X" "1" "kkphim:x:1" >/dev/null || return 1
    assert_eq 1 "$(wc -l < "$HOME/played")" "off by default" || return 1

    AUTO_NEXT=1
    save_settings; AUTO_NEXT=""; load_settings
    assert_eq 1 "$AUTO_NEXT" "setting saved" || return 1
    : > "$HOME/played"; : > "$TEST_HOME/asked"
    play_episode "kkphim:x" "X" "1" "kkphim:x:1" >/dev/null || return 1
    assert_eq $'https://c/1-l.m3u8\nhttps://c/2-l.m3u8\nhttps://c/3-l.m3u8' "$(cat "$HOME/played")" "to the last episode, same version" || return 1
    assert_eq 1 "$(wc -l < "$TEST_HOME/asked")" "version asked once" || return 1
    assert_eq "kkphim:x|3" "$(cat "$PROGRESS")" "each one recorded" || return 1
    assert_eq "" "$VERSION_PREF" "the preference itself is unchanged" || return 1

    echo /2- > "$HOME/quit-at"; : > "$HOME/played"
    play_episode "kkphim:x" "X" "1" "kkphim:x:1" >/dev/null
    assert_eq 2 "$(wc -l < "$HOME/played")" "quitting stops it, in the credits too" || return 1
}

test_new_episodes() {
    show_error() { :; }
    fzf() { printf '%s\n' "$@" > "$TEST_HOME/args"; cat > "$TEST_HOME/rows"; return 130; }
    meta() {
        echo "$1" >> "$TEST_HOME/asked"
        jq -nc --argjson n "$(cat "$TEST_HOME/n")" '{videos: [range($n) | {id: "x:\(.)", title: "\(.)"}]}'
    }
    echo 3 > "$TEST_HOME/n"
    add_favorite "A" "kkphim:a"; add_favorite "B" "nguonc:b"
    check_favorites; wait
    assert_eq $'kkphim:a|3|3\nnguonc:b|3|3' "$(cat "$NEW_EPS")" "the first check only counts" || return 1

    echo 5 > "$TEST_HOME/n"
    check_favorites; wait
    assert_eq 2 "$(wc -l < "$TEST_HOME/asked")" "at most once a day" || return 1
    touch -d "2 days ago" "$CACHE/favorites-check"
    check_favorites; wait
    favorites
    assert_contains "$(grep '|A|' "$TEST_HOME/rows")" "2 tập mới" "favorites say so" || return 1
    home </dev/null
    assert_contains "$(cat "$TEST_HOME/args")" "2 phim yêu thích có tập mới" "home too" || return 1

    watch_episode "kkphim:a" "A" >/dev/null
    favorites
    if grep '|A|' "$TEST_HOME/rows" | grep "tập mới"; then echo "opening the title must clear it" >&2; return 1; fi
    watch_episode "kkphim:zz" "Z" >/dev/null
    if grep -q zz "$NEW_EPS"; then echo "only favorites are counted" >&2; return 1; fi

    # A title that does not answer keeps its row; a removed one loses it.
    meta() { return 1; }
    touch -d "2 days ago" "$CACHE/favorites-check"
    check_favorites; wait
    assert_eq "nguonc:b|3|5" "$(grep nguonc:b "$NEW_EPS")" "no answer: unchanged" || return 1
    remove_favorite "nguonc:b"
    assert_eq "kkphim:a|5|5" "$(cat "$NEW_EPS")" "removed with the favorite" || return 1
}

test_nguonc_playlist_untrusted() {
    fetch() {
        case "${@: -1}" in
            *embed.php*) jq -nc --arg p "$(cat "$TEST_HOME/playlist")" '{preissued: {playlistFormat: "hls", playlist: $p}}' ;;
            *) echo '{"movie":{"episodes":[{"server_name":"V","items":[{"slug":"tap-1","embed":"https://e.test/embed.php?hash=ab"}]}]}}' ;;
        esac
    }
    printf 'https://cdn.test/a.m3u8' > "$TEST_HOME/playlist"
    assert_contains "$(streams "nguonc:a:tap-1")" $'\thttps://cdn.test/a.m3u8\tOrigin: https://e.test' "a plain link passes" || return 1
    # A tab would start a header column, and curl reads "-H @file" from that file.
    printf 'https://cdn.test/a.m3u8\t@/etc/passwd' > "$TEST_HOME/playlist"
    assert_eq "" "$(streams "nguonc:a:tap-1")" "no header out of the link" || return 1
    printf 'https://cdn.test/a.m3u8\nX\thttps://cdn.test/b.m3u8\t@/etc/passwd' > "$TEST_HOME/playlist"
    assert_eq "" "$(streams "nguonc:a:tap-1")" "nor a second version" || return 1
}

test_nguonc_meta_missing_list() {
    # As NguonC sends it for "conan-nguoi-hung-barbarian": a group without its list.
    get() { echo '{"movie":{"name":"C","category":{"2":{"group":{"name":"Thể loại"},"list":[{"name":"Hành động"}]},"4":{"group":{"name":"Quốc gia"}}},"episodes":[{"items":[{"name":"Full","slug":"tap-full","embed":"https://e/x"}]}]}}'; }
    assert_eq "Full|nguonc:c:tap-full" "$(episode_rows "nguonc:c")" "the title opens" || return 1
    assert_eq '[[],["Hành động"]]' "$(meta "nguonc:c" | jq -c '[.country, .genres]')" "the other groups stay" || return 1
}

test_api_names_untrusted() {
    local out want=$'A|kkphim:a\n|kkphim:b\nC-x-]52;c;aGk=--|kkphim:c'
    get() { echo '{"items":[{"name":"A","slug":"a"},{"name":null,"slug":"b"},{"name":"C\tx\u001b]52;c;aGk=\u0007\r","slug":"c","origin_name":"O\tP","original_name":"O\tP"}]}'; }
    out=$(kkphim_list x 1 2>&1)
    assert_eq "$want" "$(cut -d'|' -f1,4 <<< "$out")" "a title without a name keeps the rest; no control characters" || return 1
    assert_eq "O/P" "$(tail -1 <<< "$out" | cut -d'|' -f6)" "original name too" || return 1
    out=$(nguonc_list x 1 2>&1)
    assert_eq "${want//kkphim/nguonc}" "$(cut -d'|' -f1,4 <<< "$out")" "NguonC" || return 1
    meta() { echo '{"videos":[{"id":"kkphim:a:1","title":"1\u001b[2J\t"}]}'; }
    assert_eq "1-[2J-|kkphim:a:1" "$(episode_rows "kkphim:a")" "episode names" || return 1
}

test_kkphim_playlist_locale() {
    local bin real
    # mawk (Debian, Ubuntu) reads and prints decimals as the locale does: under vi_VN
    # "3.84" is 3, and the EDL cuts the end off every part.
    real=$(type -P awk)
    bin=$(fake_bin awk "echo \"\${LC_ALL:-unset}\" >> \"\$HOME/locales\"; exec '$real' \"\$@\"")
    curl() { printf '#EXTM3U\n#EXTINF:3.84,\na.ts\n#EXT-X-DISCONTINUITY\n#EXTINF:2.5,\nb.ts\n#EXT-X-ENDLIST\n'; }
    PATH="$bin:$PATH" LC_ALL="" kkphim_playlist "https://cdn.test/v/index.m3u8" >/dev/null || return 1
    assert_eq $'C\nC' "$(cat "$HOME/locales")" "both awks count in the C locale" || return 1
    assert_contains "$(cat "$CACHE"/playlists/*.edl)" "length=3.840" "part length" || return 1
}

test_connection_lost() {
    local bin
    meta() { echo '{"videos":[{"id":"kkphim:x:1","title":"1"},{"id":"kkphim:x:2","title":"2"}]}'; }
    stream_url() { STREAM_URL="https://cdn.test/p.m3u8"; STREAM_HEADERS=(); }
    # mpv skips the segments it cannot get and reports a normal end.
    bin=$(fake_bin mpv 'echo "$1" >> "$HOME/played"; printf "POS 39.558056\n"; cat "$HOME/warn" 2>/dev/null; echo "Exiting... (End of file)"')
    echo "[ffmpeg/demuxer] hls: Failed to open segment 9 of playlist 0" > "$HOME/warn"
    AUTO_NEXT=1
    PATH="$bin:$PATH" play_episode "kkphim:x" "X" "1" "kkphim:x:1" >/dev/null || return 1
    assert_eq "kkphim:x|1|39" "$(cat "$PROGRESS")" "left unfinished, not watched" || return 1
    assert_eq 1 "$(wc -l < "$HOME/played")" "and the next episode does not start" || return 1

    # Seeking past the end leaves the same percent, but no failed segment.
    rm "$HOME/warn"
    PATH="$bin:$PATH" play_episode "kkphim:x" "X" "1" "kkphim:x:1" >/dev/null || return 1
    assert_eq "kkphim:x|2" "$(cat "$PROGRESS")" "skipped to the end: watched, and the next one plays" || return 1
}

test_download_missing_fragment() {
    local bin log
    bin=$(fake_bin yt-dlp 'echo video > "${@: -1}"; [[ -e "$HOME/ok" ]] || echo "[download] fragment not found; Skipping fragment 8 ..."')
    local PATH="$bin:$PATH"
    stream_url() { STREAM_URL="https://cdn.test/a"; STREAM_HEADERS=(); }
    notify-send() { echo "$*" >> "$TEST_HOME/notices"; }
    download_episode "kkphim:x:1" "X - Tập 1" >/dev/null; wait
    log=$(cut -d'|' -f3 "$TASKS")
    assert_eq failed "$(download_state "$log")" "a film with a hole is not finished" || return 1
    assert_contains "$(cat "$TEST_HOME/notices")" "Lỗi khi tải: X - Tập 1" "and says so" || return 1
    assert_eq "X_-_Tập_1_thiếu_đoạn.mp4" "$(ls "$DL")" "kept aside, so yt-dlp does not take it for the whole file" || return 1
    touch "$HOME/ok"
    download_episode "kkphim:x:1" "X - Tập 1" >/dev/null; wait
    assert_eq finished "$(download_state "$(tail -1 "$TASKS" | cut -d'|' -f3)")" "a retry gets it all" || return 1
    [[ -e "$DL/X_-_Tập_1.mp4" ]] || { echo "whole file missing" >&2; return 1; }

    # Stopped after a skip, by ^X or (no .rc) with the computer: the parts already
    # lack that fragment, and yt-dlp would go on behind it.
    local out="$DL/Y_-_Tập_1.mp4" old="$CACHE/downloads/0_Y.log"
    fake_bin yt-dlp 'out="${@: -1}"; ls "$out".* > "$HOME/parts" 2>/dev/null; touch "$out.part" "$out.ytdl" "$out.part-Frag9"
[[ -e "$HOME/ok" ]] || echo "[download] fragment not found; Skipping fragment 8 ..."; exit 143' >/dev/null
    rm "$HOME/ok"
    download_episode "kkphim:y:1" "Y - Tập 1" >/dev/null; wait
    assert_eq cancelled "$(download_state "$(tail -1 "$TASKS" | cut -d'|' -f3)")" "cancelled" || return 1
    assert_eq "" "$(find "$DL" -name 'Y_*')" "parts with a hole are dropped" || return 1

    touch "$HOME/ok" "$out.part" "$out.ytdl"
    echo "[download] fragment not found; Skipping fragment 8 ..." > "$old"
    echo "1 1" > "$old.pid"
    echo "Y - Tập 1|Y_-_Tập_1.mp4|$old|kkphim:y:1" > "$TASKS"
    echo unset > "$HOME/parts"
    download_episode "kkphim:y:1" "Y - Tập 1" >/dev/null; wait
    assert_eq "" "$(cat "$HOME/parts")" "also when the last run was killed" || return 1
    : > "$old"
    download_episode "kkphim:y:1" "Y - Tập 1" >/dev/null; wait
    assert_eq 3 "$(wc -l < "$HOME/parts")" "whole parts are resumed" || return 1
}

test_download_twice() {
    local bin
    # Two at once on one file leave a line in $HOME/clash.
    bin=$(fake_bin yt-dlp 'out="${@: -1}"; mkdir "$out.busy" 2>/dev/null || { echo "$out" >> "$HOME/clash"; exit 1; }
echo "$out" >> "$HOME/started"; for _ in {1..80}; do [[ -e "$HOME/go" ]] && break; sleep 0.05; done; touch "$out"; rmdir "$out.busy"')
    local PATH="$bin:$PATH"
    stream_url() { STREAM_URL="https://cdn.test/a"; STREAM_HEADERS=(); }
    notify-send() { :; }
    show_error() { echo "$1" >> "$TEST_HOME/errors"; }
    started() { [[ "$(wc -l < "$HOME/started")" == "$1" ]]; } 2>/dev/null
    download_episode "kkphim:x:1" "X - Tập 1" "kkphim:x:2" "X - Tập 2" >/dev/null
    wait_until started 1
    if download_episode "kkphim:x:1" "X - Tập 1" >/dev/null; then echo "a running episode was started again" >&2; return 1; fi
    assert_contains "$(cat "$TEST_HOME/errors")" "đang tải" "and it says why" || return 1
    assert_eq 2 "$(wc -l < "$TASKS")" "nor listed twice" || return 1
    # Episode 2 only waits: it starts here, and the first queue must not start it beside this one.
    download_episode "kkphim:x:1" "X - Tập 1" "kkphim:x:2" "X - Tập 2" >/dev/null
    wait_until started 2
    assert_eq $'X_-_Tập_1.mp4\nX_-_Tập_2.mp4' "$(sed 's|.*/||' "$HOME/started")" "the running one is left out, the waiting one starts" || return 1
    touch "$HOME/go"; wait
    [[ ! -e "$HOME/clash" ]] || { echo "two yt-dlp on $(cat "$HOME/clash")" >&2; return 1; }
    while IFS='|' read -r _ _ log _; do assert_eq finished "$(download_state "$log")" "$log" || return 1; done < "$TASKS"
    download_episode "kkphim:x:1" "X - Tập 1" >/dev/null || { echo "a finished one may be asked for again" >&2; return 1; }
    wait
}

test_download_long_name() {
    local bin long file log
    assert_eq "X_-_Tập_1.mp4" "$(download_file "X - Tập 1")" "a short name stays as it is" || return 1
    long=$(printf 'Chuyển Sinh Thành Đệ Thất Hoàng Tử %.0s' {1..8})
    file=$(download_file "$long- Tập 12")
    (( $(printf '%s' "$file" | wc -c) <= 204 )) || { echo "too long for the disk: $file" >&2; return 1; }
    assert_eq "_-_Tập_12.mp4" "${file: -13}" "the episode stays at the end" || return 1
    printf '%s' "$file" | jq -Rse 'contains("\ufffd") | not' >/dev/null || { echo "a letter was cut in half: $file" >&2; return 1; }
    (( $(download_file "$(printf 'Ậ%.0s' {1..300})" | wc -c) <= 204 )) || { echo "no episode: still too long" >&2; return 1; }

    bin=$(fake_bin yt-dlp ':')
    stream_url() { STREAM_URL="https://cdn.test/a"; STREAM_HEADERS=(); }
    notify-send() { :; }
    PATH="$bin:$PATH" download_episode "kkphim:x:12" "$long- Tập 12" >/dev/null; wait
    log=$(cut -d'|' -f3 "$TASKS")
    assert_eq finished "$(download_state "$log")" "it downloads" || return 1
}

test_nguonc_proxy_orphan() {
    command -v python3 >/dev/null || return 0
    local pid
    dead() { ! kill -0 "$1" 2>/dev/null; }
    start='source "$0"; STREAM_URL=https://cdn.test/a.m3u8; STREAM_HEADERS=(); nguonc_proxy_start || exit; echo "$NGUONC_PROXY_PID" > "$HOME/pid"'

    # Killed (not closed) while playing: no trap runs, and the proxy ignores SIGHUP.
    bash -c "$start"'; kill -KILL $$' "$LIB" >/dev/null 2>&1
    pid=$(cat "$HOME/pid")
    [[ -n "$pid" ]] || { echo "proxy did not start" >&2; return 1; }
    wait_until dead "$pid" || { kill "$pid"; echo "proxy outlived its killed owner" >&2; return 1; }

    # Handed to a download: lives on without the window, and ends with the download.
    bash -c "$start"'; ( for _ in {1..80}; do [[ -e "$HOME/go" ]] && break; sleep 0.05; done ) & nguonc_proxy_release; kill -KILL $$' "$LIB" >/dev/null 2>&1
    pid=$(cat "$HOME/pid")
    sleep 0.5
    kill -0 "$pid" 2>/dev/null || { echo "the download lost its proxy" >&2; return 1; }
    touch "$HOME/go"
    wait_until dead "$pid" || { kill "$pid"; echo "proxy outlived the download" >&2; return 1; }
}

test_download_hole_once() {
    local out="$DL/X_-_Tập_1.mp4" log
    # $HOME/do says how the run goes; the parts it found are listed in $HOME/parts.
    local bin
    bin=$(fake_bin yt-dlp 'out="${@: -1}"; ls "$out".* > "$HOME/parts" 2>/dev/null; . "$HOME/do"')
    local PATH="$bin:$PATH"
    stream_url() { STREAM_URL="https://cdn.test/a"; STREAM_HEADERS=(); }
    notify-send() { :; }
    run() { echo "$1" > "$HOME/do"; download_episode "kkphim:x:1" "X - Tập 1" >/dev/null; wait; log=$(tail -1 "$TASKS" | cut -d'|' -f3); }
    local skip='echo "[download] fragment not found; Skipping fragment 8 ..."; '

    # ^X while yt-dlp fixes up the renamed film.
    run "$skip"'touch "$out"; exit 143'
    assert_eq cancelled "$(download_state "$log")" "cancelled" || return 1
    [[ ! -e "$out" && -e "${out%.mp4}_thiếu_đoạn.mp4" ]] || { echo "a holed film kept the name of a whole one" >&2; return 1; }

    # That row stays listed: it must not cost a later run its good parts.
    run 'touch "$out.part" "$out.ytdl"; exit 143'
    run 'exit 143'
    assert_eq 2 "$(wc -l < "$HOME/parts")" "good parts are resumed" || return 1

    # Killed after a skip (no .rc), then removed from the list with its log.
    echo "[download] fragment not found; Skipping fragment 8 ..." > "$log"
    rm "$log.rc"; echo "1 1" > "$log.pid"
    forget_download "$log"
    assert_eq "" "$(find "$DL" -name '*.mp4.*')" "the parts go with the only record of the hole" || return 1

    # A film finished before this was noticed is the user's: removing its row leaves it.
    touch "$out"
    run "$skip"'touch "$out"; exit 0'
    echo "[download] Skipping fragment 8 ..." > "$log"; echo 0 > "$log.rc"; touch "$out"
    forget_download "$log"
    [[ -e "$out" ]] || { echo "^X on a finished row moved the film" >&2; return 1; }
}

test_download_disk_full() {
    local bin log
    bin=$(fake_bin yt-dlp 'out="${@: -1}"; ls "$out".* > "$HOME/parts" 2>/dev/null; touch "$out.part" "$out.ytdl"
[[ -e "$HOME/ok" ]] || { echo "ERROR: Unable to download video: [Errno 28] No space left on device"; exit 1; }')
    local PATH="$bin:$PATH"
    stream_url() { STREAM_URL="https://cdn.test/a"; STREAM_HEADERS=(); }
    notify-send() { :; }
    download_episode "kkphim:x:1" "X" >/dev/null; wait
    log=$(cut -d'|' -f3 "$TASKS")
    assert_eq failed "$(download_state "$log")" "failed" || return 1
    # yt-dlp counted the fragment it could not write: resuming would leave it out.
    assert_eq "" "$(find "$DL" -name 'X.mp4*')" "half-written parts are dropped" || return 1
    touch "$HOME/ok"
    download_episode "kkphim:x:1" "X" >/dev/null; wait
    assert_eq "" "$(cat "$HOME/parts")" "the retry starts over" || return 1
}

test_download_removed_while_resolving() {
    local bin
    bin=$(fake_bin yt-dlp 'echo "${@: -1}" >> "$HOME/started"')
    local PATH="$bin:$PATH"
    # The user presses ^X on episode 2 while its link is being asked for.
    stream_url() {
        STREAM_URL="https://cdn.test/a"; STREAM_HEADERS=()
        [[ "$1" != *:2 ]] || forget_download "$(awk -F'|' '$4 == "kkphim:x:2" {print $3}' "$TASKS")"
    }
    nguonc_proxy_stop() { echo stop >> "$HOME/stops"; }
    notify-send() { :; }
    download_episode "kkphim:x:1" "X - Tập 1" "kkphim:x:2" "X - Tập 2" "kkphim:x:3" "X - Tập 3" >/dev/null; wait
    assert_eq $'X_-_Tập_1.mp4\nX_-_Tập_3.mp4' "$(sed 's|.*/||' "$HOME/started")" "not downloaded behind the list" || return 1
    assert_eq 3 "$(wc -l < "$HOME/stops")" "its proxy is stopped too" || return 1
    assert_eq "" "$(find "$CACHE/downloads" -name '*Tập_2*')" "no files left of it" || return 1
}

test_download_own_file() {
    local bin log
    # The film holds the URLs written to it, one per run that did not find it finished.
    bin=$(fake_bin yt-dlp 'out="${@: -1}"; [[ -e "$out" ]] || { cat "$out.part" 2>/dev/null; echo "$1"; } > "$out.new" && mv "$out.new" "$out"; rm -f "$out.part"')
    local PATH="$bin:$PATH"
    stream_url() { STREAM_URL="$1 ${VERSION_PREF:-Vietsub}"; STREAM_HEADERS=(); STREAM_LABEL="KKPhim · ${VERSION_PREF:-Vietsub}"; }
    meta() { [[ "$1" == kkphim:b:* ]] && echo '{"year":2011}' || echo '{"year":1996}'; }
    notify-send() { :; }
    show_error() { :; }
    get_ep() { download_episode "$@" >/dev/null; wait; }
    films() { ( cd "$DL" && ls ); }

    get_ep "kkphim:a:full" "X - Full"
    assert_eq "X_-_Full.mp4" "$(films)" "a free name stays as it is" || return 1
    get_ep "kkphim:b:full" "X - Full"
    assert_eq "kkphim:b:full Vietsub" "$(cat "$DL/X_-_Full_(2011).mp4")" "another film: its year" || return 1
    VERSION_PREF="Lồng Tiếng" get_ep "kkphim:a:full" "X - Full"
    assert_eq "kkphim:a:full Lồng Tiếng" "$(cat "$DL/X_-_Full_(Lồng_Tiếng).mp4")" "another version: its name" || return 1
    assert_eq "kkphim:a:full Vietsub" "$(cat "$DL/X_-_Full.mp4")" "the first one is untouched" || return 1
    assert_contains "$(cut -d'|' -f2 "$TASKS")" "X_-_Full_(2011).mp4" "Tải về plays the right file" || return 1

    # The same again, also after the list was emptied: each finds its own file.
    while IFS='|' read -r _ _ log _; do forget_download "$log"; done < <(cat "$TASKS")
    get_ep "kkphim:b:full" "X - Full"
    get_ep "kkphim:a:full" "X - Full"
    assert_eq 3 "$(films | wc -l)" "no second copies" || return 1

    # Episodes and versions of one name, waiting in one queue.
    get_ep "kkphim:c:tap-1" "Y" "kkphim:c:tap-2" "Y" "kkphim:b:1" "Y"
    assert_eq "kkphim:c:tap-1 Vietsub/kkphim:c:tap-2 Vietsub/kkphim:b:1 Vietsub" \
        "$(cat "$DL/Y.mp4")/$(cat "$DL/Y_(tap-2).mp4")/$(cat "$DL/Y_(2011).mp4")" "one file each" || return 1
    assert_eq 3 "$(cut -d'|' -f3 "$TASKS" | tail -3 | sort -u | wc -l)" "one log each" || return 1

    # A deleted film gives its name back; a file nobody knows about is never taken.
    rm "$DL/Y.mp4"
    get_ep "kkphim:b:1" "Z" "kkphim:c:tap-3" "Y"
    assert_eq "kkphim:c:tap-3 Vietsub" "$(cat "$DL/Y.mp4")" "name free again" || return 1
    echo mine > "$DL/W.mp4"
    get_ep "kkphim:a:1" "W"
    assert_eq "mine/kkphim:a:1 Vietsub" "$(cat "$DL/W.mp4")/$(cat "$DL/W_(1996).mp4")" "unknown file kept" || return 1
}

test_download_old_rows() {
    local bin old="$CACHE/downloads/1_X.log" other="$CACHE/downloads/1_V.log"
    bin=$(fake_bin yt-dlp 'out="${@: -1}"; { cat "$out.part" 2>/dev/null; echo "$1"; } > "$out"; rm -f "$out.part"')
    local PATH="$bin:$PATH"
    stream_url() { STREAM_URL="$1"; STREAM_HEADERS=(); STREAM_LABEL="KKPhim · Vietsub"; }
    meta() { echo '{"year":2011}'; }
    notify-send() { :; }
    # As the last version left them: a cancelled download, and parts under another film's name.
    mkdir -p "$CACHE/downloads"
    echo "Bản: KKPhim · Vietsub" | tee "$old" > "$other"
    echo 143 | tee "$old.rc" > "$other.rc"
    echo part1 | tee "$DL/X.mp4.part" > "$DL/V.mp4.part"
    printf '%s\n' "X|X.mp4|$old|kkphim:x:1" "V|V.mp4|$other|kkphim:v:1" > "$TASKS"
    fzf() {
        [[ -e "$TEST_HOME/pressed" ]] && return 130
        touch "$TEST_HOME/pressed"; echo ctrl-r; grep '|X.mp4|'
    }
    view_downloads >/dev/null; wait
    assert_eq $'part1\nkkphim:x:1' "$(cat "$DL/X.mp4")" "^R goes on from the parts of the old row" || return 1
    download_episode "kkphim:other:1" "V" >/dev/null; wait
    assert_eq "part1/kkphim:other:1" "$(cat "$DL/V.mp4.part")/$(cat "$DL/V_(2011).mp4")" "another film does not" || return 1
}

test_claim_file() {
    local other
    command sleep 20 & other=$!
    assert_eq "X.mp4" "$(claim_file "X" "kkphim:a:1" "KKPhim · Vietsub" "$other")" "first come" || return 1
    claim_file "X" "kkphim:a:1" "KKPhim · Vietsub" "$BASHPID" >/dev/null
    assert_eq 2 "$?" "the same content is being downloaded elsewhere" || return 1
    assert_eq "X_(Lồng_Tiếng).mp4" "$(claim_file "X" "kkphim:a:1" "KKPhim · Lồng Tiếng" "$BASHPID")" "held before any file exists" || return 1
    kill "$other"; wait "$other" 2>/dev/null
    assert_eq "X.mp4" "$(claim_file "X" "kkphim:a:1" "KKPhim · Vietsub" "$BASHPID")" "a dead holder holds nothing" || return 1

    # Many queues asking at the same moment.
    command -v flock >/dev/null || return 0
    meta() { :; }
    local i
    for i in {1..12}; do claim_file "Y" "kkphim:t$i:1" "V$i" "$$" > "$TEST_HOME/n$i" & done; wait
    assert_eq 12 "$(for i in {1..12}; do cat "$TEST_HOME/n$i"; echo; done | sort -u | wc -l)" "never the same name" || return 1
    local long
    long=$(printf 'Chuyển Sinh Thành Đệ Thất Hoàng Tử %.0s' {1..8})
    claim_file "$long - 01 - Full" "kkphim:l:tap-1" "V" "$$" > "$TEST_HOME/a"
    claim_file "$long - 02 - Full" "kkphim:l:tap-2" "V" "$$" > "$TEST_HOME/b"
    assert_contains "$(cat "$TEST_HOME/b")" "_-_Full_(tap-2).mp4" "shortened names stay apart: $(cat "$TEST_HOME/a")" || return 1
}

test_packaged_copy() {
    # Outside $HOME, where packages install.
    local self="$TESTS_TMP/pkg/sudachi" manual="$TEST_HOME/manual" net pm bin out
    mkdir -p "$TESTS_TMP/pkg"
    echo '#!/bin/bash' | tee "$self" > "$manual"
    ln -s "$self" "$TEST_HOME/link"
    net=$(fake_bin curl 'echo x >> "$HOME/calls"; while [[ $# -gt 0 ]]; do [[ $1 == -o ]] && { printf "#!/bin/bash\necho new\n" > "$2"; exit; }; shift; done; echo new')
    # Each package manager alone; it owns only $self.
    for pm in pacman dpkg rpm; do
        bin=$(fake_bin "$pm" 'echo x >> "$HOME/asked"; [[ "${@: -1}" == */pkg/sudachi ]] && echo sudachi-git')
        if out=$(PATH="$bin:$net:$PATH" self_update "$TEST_HOME/link"); then echo "$pm: -u must fail" >&2; return 1; fi
        assert_contains "$out" "$pm" "names the package manager" || return 1
        assert_eq '#!/bin/bash' "$(cat "$self")" "$pm: packaged file untouched" || return 1
        [[ ! -e "$HOME/calls" ]] || { echo "$pm: nothing to download" >&2; return 1; }

        # "new" may come from an earlier version, or from a manual copy sharing the cache.
        echo new > "$CACHE/update-check"
        PATH="$bin:$net:$PATH" check_update "$self"; wait
        assert_eq ok "$(cat "$CACHE/update-check")" "$pm: no hint left" || return 1
        touch -d "2 days ago" "$CACHE/update-check"
        PATH="$bin:$net:$PATH" check_update "$self"; wait
        assert_eq ok "$(cat "$CACHE/update-check")" "$pm: nor a new one" || return 1
        [[ ! -e "$HOME/calls" ]] || { echo "$pm: nothing to ask main" >&2; return 1; }

        # Every start comes by here until the update: no package manager for a file in $HOME.
        echo new > "$CACHE/update-check"; rm "$HOME/asked"
        PATH="$bin:$net:$PATH" check_update "$manual"; wait
        assert_eq new "$(cat "$CACHE/update-check")" "$pm: the hint stays for a manual copy" || return 1
        [[ ! -e "$HOME/asked" ]] || { echo "$pm: asked at every start" >&2; return 1; }

        PATH="$bin:$net:$PATH" self_update "$manual" >/dev/null || return 1
        assert_contains "$(cat "$manual")" "echo new" "$pm: a manual copy still updates" || return 1
        rm "$bin/$pm" "$HOME/calls" "$HOME/asked"; echo '#!/bin/bash' > "$manual"
    done
}

test_download_after_upgrade() {
    local bin old
    bin=$(fake_bin yt-dlp 'out="${@: -1}"; [[ -e "$out" ]] && exit; { cat "$out.part" 2>/dev/null; echo "$1"; } > "$out.new"; mv "$out.new" "$out"; rm -f "$out.part"')
    local PATH="$bin:$PATH"
    stream_url() { STREAM_URL="$1 ${VERSION_PREF:-Vietsub}"; STREAM_HEADERS=(); STREAM_LABEL="KKPhim · ${VERSION_PREF:-Vietsub}"; }
    meta() { echo '{"year":2011}'; }
    notify-send() { :; }
    show_error() { :; }
    mkdir -p "$CACHE/downloads"
    # old_row <n> <file> <episode id> <version> <rc> [log line] -- as the last version left it.
    old_row() {
        local log="$CACHE/downloads/$1_$2.log"
        printf 'Bản: KKPhim · %s\n%s\n' "$4" "${6:-}" > "$log"
        echo "$5" > "$log.rc"
        echo "${2%.mp4}|$2|$log|$3" >> "$TASKS"
    }

    # An old row with the same version says nothing about files nobody knows.
    old_row 1 O.mp4 kkphim:o:1 Vietsub 0
    echo other | tee "$DL/B.mp4" > "$DL/C.mp4.part"
    download_episode "kkphim:x:1" "A" "kkphim:x:2" "B" "kkphim:x:3" "C" >/dev/null; wait
    assert_eq "other/other" "$(cat "$DL/B.mp4")/$(cat "$DL/C.mp4.part")" "unknown files kept" || return 1
    assert_eq "kkphim:x:2 Vietsub/kkphim:x:3 Vietsub" "$(cat "$DL/B_(2011).mp4")/$(cat "$DL/C_(2011).mp4")" "in the queue too" || return 1

    # Two old rows on one file: the parts are of the one that wrote them.
    old_row 2 X.mp4 kkphim:p:1 Vietsub 1 "ERROR: HTTP Error 403"
    old_row 3 X.mp4 kkphim:p:1 "Lồng Tiếng" 143 "[download]   3.0% of ~ 10.00MiB at 1.00MiB/s (frag 3/99)"
    old_row 4 X.mp4 kkphim:p:1 "Thuyết Minh" 1 "ERROR: HTTP Error 403"
    echo dubbed > "$DL/X.mp4.part"
    download_episode "kkphim:p:1" "X" >/dev/null; wait
    assert_eq "kkphim:p:1 Vietsub" "$(cat "$DL/X_(Vietsub).mp4")" "not resumed by another version" || return 1
    VERSION_PREF="Lồng Tiếng" download_episode "kkphim:p:1" "X" >/dev/null; wait
    assert_eq $'dubbed\nkkphim:p:1 Lồng Tiếng' "$(cat "$DL/X.mp4")" "but by its own" || return 1

    # Taken off the list, an old download is still known.
    old_row 5 F.mp4 kkphim:f:1 Vietsub 143 "[download]   3.0% of ~ 10.00MiB"
    echo part > "$DL/F.mp4.part"
    forget_download "$CACHE/downloads/5_F.mp4.log"
    download_episode "kkphim:f:1" "F" >/dev/null; wait
    assert_eq $'part\nkkphim:f:1 Vietsub' "$(cat "$DL/F.mp4")" "resumed after ^X" || return 1

    # A queue of the last version still at work: one episode running, one waiting.
    command sleep 20 & old=$!
    old_row 6 R.mp4 kkphim:r:1 Vietsub 0; rm "$CACHE/downloads/6_R.mp4.log.rc"
    proc_id "$old" > "$CACHE/downloads/6_R.mp4.log.pid"
    echo "R2|R2.mp4|$CACHE/downloads/6_R2.mp4.log|kkphim:r:2" >> "$TASKS"
    echo "$(proc_id "$old") queue" > "$CACHE/downloads/6_R2.mp4.log.pid"
    if download_episode "kkphim:r:1" "R" "kkphim:r:2" "R2" >/dev/null; then
        kill "$old"; echo "started beside the old queue" >&2; return 1
    fi
    kill "$old"
    assert_eq "" "$(find "$DL" -name 'R*')" "nothing downloaded" || return 1
}

test_download_removed_while_naming() {
    local bin long
    bin=$(fake_bin yt-dlp 'echo "${@: -1}" >> "$HOME/started"; touch "${@: -1}"')
    local PATH="$bin:$PATH"
    stream_url() { STREAM_URL="https://cdn.test/a"; STREAM_HEADERS=(); STREAM_LABEL="V"; }
    # The user presses ^X on episode 2 while its year is being asked for.
    meta() {
        [[ "$1" == *:gone:* ]] && forget_download "$(awk -F'|' '$4 ~ /:gone:/ {print $3}' "$TASKS")"
        echo '{"year":"2011\nx"}'
    }
    notify-send() { :; }
    echo mine | tee "$DL/B.mp4" > "$DL/C.mp4"
    download_episode "kkphim:a:1" "A" "kkphim:gone:1" "B" "kkphim:c:1" "C" >/dev/null; wait
    assert_eq $'A.mp4\nC_(2011).mp4' "$(sed 's|.*/||' "$HOME/started")" "not started, and a clean year" || return 1
    assert_eq "A C" "$(cut -d'|' -f1 "$TASKS" | paste -sd' ')" "its row stays away" || return 1
    long=$(printf 'x%.0s' {1..250})
    echo mine > "$DL/$(download_file "$long")"
    download_episode "kkphim:l:a-slug-of-22-letters-x" "$long" >/dev/null; wait
    assert_eq finished "$(download_state "$(tail -1 "$TASKS" | cut -d'|' -f3)")" "log names fit too" || return 1
}

# ---------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------
build_lib

echo "sudachi.sh regression tests"
echo "  library: $LIB"
echo ""

TESTS=(
    sanitize_field
    format_movie_items
    group_results
    group_original_names
    open_choice_source_picker
    lists
    resolve_stream
    kkphim_playlist
    stream_url_kkphim
    meta_streams_kkphim
    meta_streams_nguonc
    kkphim_streams_cached
    nguonc_proxy
    stream_url_nguonc
    nguonc_fixed_path
    play_video_mpv
    play_video_vlc
    preview_script
    temp_files
    preview_partial_poster
    preview_tmux
    download_episode
    download_queue
    download_local_playlist
    view_downloads_status
    manage_downloads
    download_queue_waiting
    vlc_plugin_check
    vlc_notice
    select_player
    watch_episode_list
    watch_episode_records_after_play
    browse_catalog
    search_script
    source_down
    search_slow_source
    handle_cli_args
    self_update
    check_update
    continue_plays_latest
    continue_next_episode
    get_cache
    migrate_k20_rows
    record_history
    home
    watch_episode_cursor
    unfinished_episode
    auto_next
    rewrite_rows_keeps_dir_clean
    rewrite_rows_two_windows
    record_progress
    favorites
    load_settings
    save_settings
    stream_url_ids
    new_episodes
    clear_cache
    check_dependencies_fzf_version
    check_dependencies_missing
    check_player
    nguonc_playlist_untrusted
    nguonc_meta_missing_list
    api_names_untrusted
    kkphim_playlist_locale
    connection_lost
    download_missing_fragment
    download_twice
    download_long_name
    nguonc_proxy_orphan
    download_hole_once
    download_disk_full
    download_removed_while_resolving
    download_own_file
    download_old_rows
    claim_file
    packaged_copy
    download_after_upgrade
    download_removed_while_naming
)

for t in "${TESTS[@]}"; do
    run_test "$t"
done

echo ""
echo "Results: $PASS passed, $FAIL failed"
if [[ $FAIL -gt 0 ]]; then
    printf 'Failed: %s\n' "${FAILED_TESTS[*]}"
    exit 1
fi
exit 0
