#!/bin/bash

CONF="$HOME/.config/sudachi"
DL="$HOME/Downloads/Sudachi-Downloaded"
HIST="$CONF/history.log"
FAV="$CONF/favorites.log"
PROGRESS="$CONF/progress.log"
NEW_EPS="$CONF/new-episodes.log"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/sudachi"
# Scripts and part files of this process; cleanup removes it on exit.
RUN="$CACHE/run/$$"
TASKS="$CACHE/downloads/tasks.log"
# Which episode and version each downloaded file is; next to them, so it goes where they go.
FILES="$DL/.sudachi-files"
CONFIG_FILE="$CONF/config"
PLAYER_DEFAULT="mpv"
# Version picked without asking when an episode has several: "" (ask), Vietsub, Lồng Tiếng, Thuyết Minh.
VERSION_PREF=""
# 1: mpv goes on to the next episode when one plays to its end.
AUTO_NEXT=""

# Titles are "kkphim:<slug>" or "nguonc:<slug>", episodes add ":<episode slug>".
API_KKPHIM="https://phimapi.com"
API_NGUONC="https://phim.nguonc.com/api"
# NguonC's player answers 403 to curl's default User-Agent.
UA="Sudachi"
SELF_URL="https://raw.githubusercontent.com/KabosuNeko/Sudachi/main/sudachi.sh"

mkdir -p "$CONF" "$DL" "$RUN"
touch "$HIST" "$FAV" "$PROGRESS" "$NEW_EPS"
# Rows saved through the K20 addons (until December 2026) name titles "series/<id>"
# and episodes by addon URLs ".../stream/series/<id>.json": reduce both to the id.
if grep -qE '(^|\|)(series|movie)/' "$HIST" "$FAV" "$PROGRESS"; then
    sed -i -E 's#[a-z]+://[^|]*/stream/(series|movie)/([^|]*)\.json#\2#g; s#(^|\|)(series|movie)/#\1#g' "$HIST" "$FAV" "$PROGRESS"
fi
find "$CACHE/desc" "$CACHE/playlists" -type f -mtime +30 -delete 2>/dev/null
find "$CACHE" -maxdepth 1 -name '*.json' -mmin +60 -delete 2>/dev/null
# Earlier versions left their temp scripts in $CACHE itself.
find "$CACHE" -maxdepth 1 \( -name 'preview.*.sh' -o -name 'search.*.sh' \) -mmin +1440 -delete 2>/dev/null
# A killed Sudachi leaves its run directory; the ones of open windows stay.
for run_dir in "$CACHE"/run/*; do
    kill -0 "${run_dir##*/}" 2>/dev/null || rm -rf "$run_dir"
done

C_G='\033[1;32m'
C_Y='\033[1;33m'
C_C='\033[0;36m'
C_R='\033[0m'

load_settings() {
    local line key value

    [[ -f "$CONFIG_FILE" ]] || return

    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ -z "$line" || "${line:0:1}" == "#" || "$line" != *"="* ]] && continue

        key="${line%%=*}"
        value="${line#*=}"
        key="${key//[[:space:]]/}"
        value="${value#"${value%%[![:space:]]*}"}"
        value="${value%"${value##*[![:space:]]}"}"
        value="${value%\"}"
        value="${value#\"}"
        value="${value%\'}"
        value="${value#\'}"

        # Keys from older versions (QUALITY, AD_BLOCK, SOURCE, STREAM_URL, ...) are ignored.
        case "$key" in
            PLAYER_DEFAULT) [[ "$value" == mpv || "$value" == vlc ]] && PLAYER_DEFAULT="$value" ;;
            VERSION_PREF)   [[ "$value" == Vietsub || "$value" == "Lồng Tiếng" || "$value" == "Thuyết Minh" ]] && VERSION_PREF="$value" ;;
            AUTO_NEXT)      [[ "$value" == 1 ]] && AUTO_NEXT=1 ;;
        esac
    done < "$CONFIG_FILE"
}

save_settings() {
    {
        printf 'PLAYER_DEFAULT=%s\n' "$PLAYER_DEFAULT"
        [[ -n "$VERSION_PREF" ]] && printf 'VERSION_PREF=%s\n' "$VERSION_PREF"
        [[ -n "$AUTO_NEXT" ]] && printf 'AUTO_NEXT=1\n'
    } > "$CONFIG_FILE"
}

# List rows are name|year|provider|id|poster|original name (group_results puts the
# alternatives, "id~name^id~name", in the last field), names without "|" and control
# characters (they also reach the terminal outside fzf); this prepends the
# display column, so fzf shows field 1 and hands back the rest.
format_movie_items() {
    awk -F'|' '{
        tag = ($2 == "" ? "" : "  " $2) ($3 == "" ? "" : "  " $3)
        printf "%s%s|%s\n", $1, (tag == "" ? "" : "\033[2m" tag "\033[0m"), $0
    }'
}
FZF_OPTS=(
    "--ansi"
    "--layout=reverse"
    "--info=inline-right"
    "--pointer=>"
    "--marker=*"
    "--ellipsis=…"
    # noinfo keeps the preview's scroll counter off the end of the title line;
    # list wrapping is added by check_dependencies, which knows the fzf version.
    "--preview-window=right,50%,wrap,noinfo,border-left"
    "--color=bg+:-1,gutter:-1,border:8,header:8,info:8,hl:3,hl+:3,pointer:3,marker:2"
)


# ver_ge <min> <version>
ver_ge() { [[ "$(printf '%s\n' "$1" "$2" | sort -V | head -1)" == "$1" ]]; }

check_dependencies() {
    local missing=()
    command -v fzf &>/dev/null  || missing+=("fzf")
    command -v jq &>/dev/null   || missing+=("jq")
    command -v curl &>/dev/null || missing+=("curl")

    if [[ ${#missing[@]} -eq 0 ]]; then
        local fzf_version
        fzf_version=$(fzf --version | cut -d' ' -f1)
        # --with-nth '{1}' templates need fzf 0.60; Debian 12 ships 0.38.
        if ! ver_ge 0.60 "$fzf_version"; then
            echo -e "${C_Y}⚠ fzf ${fzf_version} quá cũ, Sudachi cần fzf >= 0.60.${C_R}"
            echo -e "${C_C}  Tải bản mới: https://github.com/junegunn/fzf/releases${C_R}"
            exit 1
        fi
        # Long titles wrap instead of ending in "…"; whole words since fzf 0.68.
        if ver_ge 0.68 "$fzf_version"; then
            FZF_OPTS+=("--wrap=word")
        else
            FZF_OPTS+=("--wrap")
        fi
        # fzf 0.66 draws a "▌" gutter beside every row unless told otherwise.
        ver_ge 0.66 "$fzf_version" && FZF_OPTS+=("--gutter= ")
        return 0
    fi
    echo -e "${C_Y}⚠ Thiếu các gói bắt buộc: ${missing[*]}${C_R}"
    echo -e "${C_C}Vui lòng cài đặt trước khi chạy Sudachi.${C_R}"
    echo -e "${C_C}  Arch:   sudo pacman -S ${missing[*]}${C_R}"
    echo -e "${C_C}  Debian: sudo apt install ${missing[*]}${C_R}"
    exit 1
}

cleanup() {
    nguonc_proxy_stop
    rm -rf "$RUN"
}
trap cleanup EXIT
trap 'exit 130' INT TERM


hash_url() {
    printf '%s' "$1" | md5sum | cut -d' ' -f1
}

sanitize_field() {
    local value="$1"
    value="${value//$'\n'/ }"
    value="${value//$'\r'/ }"
    value="${value//|/-}"
    printf '%s' "$value"
}

# fetch [curl options] <url> -- every API request; retried because the APIs drop
# requests now and then.
fetch() {
    curl -fsS -A "$UA" --connect-timeout 10 --max-time 20 --retry 2 --retry-delay 1 "$@"
}

# get <url> [curl options] -- fetch, cached for an hour (startup deletes older
# answers). The part file ends in .json so startup also cleans up a killed fetch.
# Fails with curl's exit code (22: the API said no, others: no connection).
get() {
    local f part rc=0
    f="$CACHE/$(hash_url "$1").json"
    if [[ -z "$(find "$f" -mmin -60 2>/dev/null)" ]]; then
        part="${f%.json}-$BASHPID.json"
        fetch "${@:2}" "$1" > "$part" 2>/dev/null || rc=$?
        # Error answers ({"status": false}, {"error": ...}) are not cached.
        (( rc )) || jq -e 'type == "object" and .status != false and (has("error") | not)' "$part" >/dev/null 2>&1 || rc=1
        if (( rc )); then
            rm -f "$part"
            return "$rc"
        fi
        mv "$part" "$f"
    fi
    cat "$f"
}

# kkphim_list <api path> <page> [curl options] -- list rows. Past the last page
# KKPhim answers with page 1 again; nothing is printed then.
kkphim_list() {
    local sep url body
    [[ "$1" == *\?* ]] && sep='&' || sep='?'
    url="$API_KKPHIM/$1${sep}page=$2"
    # A limit in the path (search asks for 64, KKPhim's most) wins over the default.
    [[ "$1" == *limit=* ]] || url+="&limit=24"
    body=$(get "$url" "${@:3}") || return
    jq -r --argjson p "$2" '
        select(((.pagination // .data.params.pagination).currentPage // $p) == $p)
        | (.items // .data.items)[]?
        | "\(.name // "" | gsub("[|[:cntrl:]]"; "-"))|\(.year // "")|kkphim|kkphim:\(.slug)|\(.poster_url // ""
            | if . == "" or startswith("http") then . else "https://phimimg.com/" + . end)|\(
            .origin_name // "" | gsub("[|~^[:cntrl:]]"; "/"))"' <<< "$body"
}

# nguonc_list <api path> <page> [curl options] -- list rows; past the last page
# NguonC answers 422.
nguonc_list() {
    local sep body
    [[ "$1" == *\?* ]] && sep='&' || sep='?'
    body=$(get "$API_NGUONC/$1${sep}page=$2" "${@:3}") || return
    jq -r '.items[]?
        | "\(.name // "" | gsub("[|[:cntrl:]]"; "-"))|\(.year // "")|nguonc|nguonc:\(.slug)|\(
            if (.poster_url // "") != "" then .poster_url else (.thumb_url // "") end)|\(
            .original_name // "" | gsub("[|~^[:cntrl:]]"; "/"))"' <<< "$body"
}

# meta <id> [curl options] -- {name, year, description, runtime, poster, country,
# genres, videos: [{id, title}]}; Vietsub and dubbed servers list the same
# episodes, so each episode slug appears once.
meta() {
    [[ "$1" =~ ^(kkphim|nguonc):([A-Za-z0-9_.-]+) ]] || return 1
    "${BASH_REMATCH[1]}_meta" "${BASH_REMATCH[2]}" "${@:2}"
}

kkphim_meta() {
    get "$API_KKPHIM/phim/$1" "${@:2}" | jq -ce --arg id "kkphim:$1" '
        (reduce (.episodes[]?.server_data[]? | select((.link_m3u8 // "") != "")) as $e ({};
            .[$e.slug] //= $e.name) | to_entries | map({id: "\($id):\(.key)", title: .value})) as $videos
        | .movie | select(.) | {name, year, description: .content, runtime: .time, poster: .poster_url,
            country: [.country[]?.name], genres: [.category[]?.name], videos: $videos}'
}

nguonc_meta() {
    get "$API_NGUONC/film/$1" "${@:2}" | jq -ce --arg id "nguonc:$1" '
        (reduce (.movie.episodes[]?.items[]? | select((.embed // "") != "")) as $e ({};
            .[$e.slug] //= $e.name) | to_entries | map({id: "\($id):\(.key)", title: .value})) as $videos
        | .movie | select(.) | [(.category // {})[]] as $c
        | {name, description, runtime: .time,
            year: [$c[] | select(.group.name == "Năm") | .list[]?.name][0],
            poster: (if (.poster_url // "") != "" then .poster_url else .thumb_url end),
            country: [$c[] | select(.group.name == "Quốc gia") | .list[]?.name],
            genres: [$c[] | select(.group.name == "Thể loại") | .list[]?.name], videos: $videos}'
}

# streams <episode id> -- one line per version: label<TAB>playlist[<TAB>header]...
# KKPhim links are permanent and come from the answer meta cached; NguonC's
# expire within minutes and are always asked for.
streams() {
    [[ "$1" =~ ^(kkphim|nguonc):([A-Za-z0-9_.-]+)(:([A-Za-z0-9_.-]+))?$ ]] || return 1
    "${BASH_REMATCH[1]}_streams" "${BASH_REMATCH[2]}" "${BASH_REMATCH[4]}"
}

kkphim_streams() {
    get "$API_KKPHIM/phim/$1" | jq -r --arg ep "$2" '.episodes[]? | .server_name as $s
        | first(.server_data[]? | select(($ep == "" or .slug == $ep) and (.link_m3u8 // "") != ""))
        | "KKPhim · \($s)\t\(.link_m3u8)"'
}

# A NguonC playlist is handed out by the episode's embed page (POST "bootstrap")
# and needs that page's Origin/Referer; nguonc_proxy_start sends them.
nguonc_streams() {
    local server embed host boot playlist
    while IFS=$'\t' read -r server embed; do
        # The host goes into a URL and headers: only a plain hostname passes.
        [[ "$embed" =~ ^https://([A-Za-z0-9.-]+)/embed\.php\?hash=([A-Za-z0-9]+)$ ]] || continue
        host="https://${BASH_REMATCH[1]}"
        boot=$(fetch -H "Origin: $host" -H "Referer: $host/" -H 'Content-Type: application/json' \
            -d '{"action":"bootstrap","referrer":"https://phim.nguonc.com/","frame_origins":["https://phim.nguonc.com"],"request_grant":true,"playlist_format":"hls","pretty_url":true,"path_chunks":true,"bootstrap_format":"json"}' \
            "$host/embed.php?hash=${BASH_REMATCH[2]}") || continue
        playlist=$(jq -r 'select(.turnstileEnabled != true and .preissued.playlistFormat == "hls") | .preissued.playlist // empty' <<< "$boot" 2>/dev/null)
        # Columns are split at tabs, and curl would send the file named by a header "@file".
        [[ "$playlist" =~ ^https?://[^[:space:]]+$ ]] || continue
        printf 'NguonC · %s\t%s\tOrigin: %s\tReferer: %s/\tUser-Agent: %s\n' "$server" "$playlist" "$host" "$host" "$UA"
    done < <(fetch "$API_NGUONC/film/$1" | jq -r --arg ep "$2" '.movie.episodes[]? | .server_name as $s
        | first(.items[]? | select($ep == "" or .slug == $ep)) | "\($s)\t\(.embed // "")"')
}

# group_results -- merge search rows that are one title on both sources: same
# year and any " / " part of the name, lowercased, without audio tags and
# punctuation. Failing that, a row joins one of the other source with the same
# year, season and original name ("A, B" and "A / B" are several names). Adds the
# alternatives "id~name^id~name" for the source picker.
group_results() {
    local -A group_of=()
    local -a names=() years=() provs=() ids=() posters=() alts=() keys=() okeys=() words=()
    local name year provider id poster origin rest part key g n=0 i season
    while IFS='|' read -r name year provider id poster origin; do
        [[ -n "$id" ]] || continue
        name="${name//[~^]/-}"
        keys=()
        rest="$name / "
        while [[ "$rest" == *" / "* ]]; do
            part="${rest%% / *}"
            rest="${rest#* / }"
            part="${part,,}"
            part="${part//(vietsub)/}"
            part="${part//(lồng tiếng)/}"
            part="${part//(thuyết minh)/}"
            read -ra words <<< "${part//[[:punct:]]/ }"
            [[ ${#words[@]} -gt 0 ]] && keys+=("$year|${words[*]}")
        done
        g=""
        for key in "${keys[@]}"; do
            [[ -n "${group_of[$key]+x}" ]] && { g="${group_of[$key]}"; break; }
        done
        okeys=()
        season=1
        origin="${origin,,}"
        if [[ "${name,,}" =~ phần\ ([0-9]{1,3}) || "$origin" =~ season\ ([0-9]{1,3}) ]]; then
            season=$((10#${BASH_REMATCH[1]}))
        elif [[ "$origin" =~ ([0-9]{1,3})(st|nd|rd|th)\ season ]]; then
            season=$((10#${BASH_REMATCH[1]}))
        fi
        # Without a year too many different titles share a name.
        [[ -n "$year" && -n "$origin" ]] && while IFS= read -r part; do
            read -ra words <<< "${part//[[:punct:]]/ }"
            part="${words[*]}"
            [[ "$part" =~ \ ?(season\ [0-9]+|[0-9]+(st|nd|rd|th)\ season)$ ]] && part="${part%"${BASH_REMATCH[0]}"}"
            [[ ${#part} -gt 2 ]] && okeys+=("original $season|$year|$part")
        done <<< "${origin//[,\/]/$'\n'}"
        [[ -z "$g" ]] && for key in "${okeys[@]}"; do
            [[ -n "${group_of[$key]+x}" ]] || continue
            i="${group_of[$key]}"
            [[ ", ${provs[i]}, " == *", $provider, "* ]] || { g=$i; break; }
        done
        if [[ -z "$g" ]]; then
            g=$n
            n=$((n + 1))
            names[g]="$name"; years[g]="$year"; provs[g]="$provider"
            ids[g]="$id"; posters[g]="$poster"; alts[g]="$id~$name"
        else
            [[ ", ${provs[g]}, " == *", $provider, "* ]] || provs[g]+=", $provider"
            [[ -z "${posters[g]}" ]] && posters[g]="$poster"
            alts[g]+="^$id~$name"
        fi
        for key in "${keys[@]}"; do
            group_of[$key]=$g
        done
        for key in "${okeys[@]}"; do
            [[ -n "${group_of[$key]+x}" ]] || group_of[$key]=$g
        done
    done
    for ((i = 0; i < n; i++)); do
        printf '%s|%s|%s|%s|%s|%s\n' "${names[i]}" "${years[i]}" "${provs[i]}" "${ids[i]}" "${posters[i]}" "${alts[i]}"
    done
}
# resolve_stream <episode id> -- set STREAM_URL/STREAM_HEADERS/STREAM_LABEL. With several
# versions (Vietsub, Lồng Tiếng, ...) takes the first whose label holds
# VERSION_PREF, else asks; NO_ASK=1 (background downloads) takes the first.
STREAM_LABEL=""
resolve_stream() {
    local list line line_label pick=""
    local -a f
    STREAM_URL=""
    STREAM_HEADERS=()
    list=$(streams "$1" 2>/dev/null)
    [[ -n "$list" ]] || return 1
    if [[ -n "$VERSION_PREF" ]]; then
        while IFS= read -r line; do
            line_label="${line%%$'\t'*}"
            # ${,,} lowercases Vietnamese letters too (UTF-8 locale).
            [[ "${line_label,,}" == *"${VERSION_PREF,,}"* ]] && { pick="$line"; break; }
        done <<< "$list"
    fi
    if [[ -z "$pick" && ( "$list" != *$'\n'* || -n "${NO_ASK:-}" ) ]]; then
        pick="${list%%$'\n'*}"
    elif [[ -z "$pick" ]]; then
        pick=$(fzf "${FZF_OPTS[@]}" --delimiter=$'\t' --with-nth=1 --prompt="Bản phát > " <<< "$list") || return 1
    fi
    IFS=$'\t' read -ra f <<< "$pick"
    STREAM_LABEL="${f[0]}"
    STREAM_URL="${f[1]}"
    STREAM_HEADERS=("${f[@]:2}")
    # API data is untrusted: a value like "--exec=..." would become a yt-dlp/mpv option.
    [[ "$STREAM_URL" == http://* || "$STREAM_URL" == https://* ]]
}

# kkphim_playlist <cdn-playlist-url> -- rebuild a KKPhim playlist without its ads:
# segments in the playlist's own directory and convertv clips (real scenes under
# a sponsor text overlay, ~25s per episode) stay, anything else (standalone ads)
# is dropped. Prints the local playlist path; 1 on any failure so the caller
# plays the CDN playlist as it is.
kkphim_playlist() {
    local raw="$1" media body dir host out variant
    body=$(curl -fsS --connect-timeout 10 --max-time 20 "$raw" 2>/dev/null) || return 1
    media="$raw"
    if grep -q '^#EXT-X-STREAM-INF' <<< "$body"; then
        # shortcut: takes the first variant; KKPhim masters carry a single one.
        variant=$(grep -v '^#' <<< "$body" | grep -m1 .)
        case "$variant" in
            http://*|https://*) media="$variant" ;;
            /*) media="$(sed -E 's|^(https?://[^/]+).*|\1|' <<< "$raw")$variant" ;;
            *)  media="${raw%%\?*}"; media="${media%/*}/$variant" ;;
        esac
        body=$(curl -fsS --connect-timeout 10 --max-time 20 "$media" 2>/dev/null) || return 1
    fi
    grep -q '^#EXTM3U' <<< "$body" || return 1
    # Dropping segments of an encrypted playlist would break decryption (IVs follow
    # the sequence number): play it as the CDN serves it.
    grep '^#EXT-X-KEY:' <<< "$body" | grep -qv 'METHOD=NONE' && return 1

    dir="${media%%\?*}"
    dir="${dir%/*}"
    host=$(sed -E 's|^(https?://[^/]+).*|\1|' <<< "$media")
    mkdir -p "$CACHE/playlists" || return 1
    out="$CACHE/playlists/kkphim-$(hash_url "$raw").m3u8"
    # Header tags print at once; per-segment tags wait for their segment and are
    # dropped with an ad, so the marker after the ad block still splits the timeline.
    # LC_ALL=C: mawk takes the decimal sign from the locale, a comma under vi_VN.
    LC_ALL=C awk -v dir="$dir" -v host="$host" '
        function abs(u) {
            if (u ~ /^https?:\/\//) return u
            if (u ~ /^\//) return host u
            return dir "/" u
        }
        /^#EXTM3U|^#EXT-X-(VERSION|TARGETDURATION|MEDIA-SEQUENCE|PLAYLIST-TYPE|ENDLIST|KEY:METHOD=NONE)/ { print; next }
        /^#EXTINF:/ { dur = substr($0, 9) + 0 }
        /^#/ { buf = buf $0 "\n"; next }
        /^[[:space:]]*$/ { next }
        {
            u = abs($0); d = u; sub(/\/[^\/]*$/, "", d)
            if (d == dir || u ~ /\/convertv[0-9]*\//) { printf "%s%s\n", buf, u; kept += dur }
            else dropped += dur
            buf = ""; dur = 0
        }
        # Ads are a minute at most; dropping more than is kept means the CDN moved
        # the movie elsewhere, and the untouched playlist is the safer choice.
        END { exit kept == 0 || dropped > kept }
    ' <<< "$body" > "$out" || { rm -f "$out"; return 1; }

    # For mpv: convertv clips restart their timestamps, so a seek made inside one
    # lands near the start of the episode. An EDL (mpv's timeline file) of parts
    # split at every splice gives one continuous clock. Part names are relative
    # (resolved next to the EDL) and ASCII, so the %byte-length% prefix is exact.
    LC_ALL=C awk -v base="${out%.m3u8}" '
        function flush(   f, name) {
            if (n == 0) return
            f = sprintf("%s-%03d.m3u8", base, ++k)
            printf "%s%s#EXT-X-ENDLIST\n", hdr, seg > f
            close(f)
            name = f
            sub(/.*\//, "", name)
            printf "%%%d%%%s,length=%.3f\n", length(name), name, len >> edl
            seg = ""; len = 0; n = 0
        }
        BEGIN { edl = base ".edl"; print "# mpv EDL v0" > edl }
        /^#EXTM3U|^#EXT-X-(VERSION|TARGETDURATION|PLAYLIST-TYPE)/ { hdr = hdr $0 "\n"; next }
        /^#EXT-X-DISCONTINUITY$/ { flush(); next }
        /^#EXTINF:/ { inf = $0; d = substr($0, 9) + 0; next }
        /^#/ { next }
        { seg = seg inf "\n" $0 "\n"; len += d; n++ }
        END { flush(); close(edl) }
    ' "$out" || rm -f "${out%.m3u8}.edl"
    printf '%s' "$out"
}

# nguonc_proxy_start -- NguonC's CDN answers 403 to
# HTTP/1.1, the only HTTP that ffmpeg (inside mpv) and yt-dlp speak, and ffmpeg
# refuses its .png segment names. A local proxy fetches through curl (HTTP/2)
# and serves .ts names. It only fetches URLs it wrote into a playlist itself, so
# other local programs cannot use it as an open proxy. Points STREAM_URL at it;
# 1 without python3.
NGUONC_PROXY_PID=""
NGUONC_PROXY_FD=""
nguonc_proxy_start() {
    local script="$CACHE/nguonc-proxy.py" portfile port i
    command -v python3 >/dev/null 2>&1 || return 1
    cat > "$script" <<'PROXY'
import os, subprocess, sys, threading, urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

root, headers = sys.argv[1], sys.argv[2:]
allowed = {root}

def fetch(url):
    if not url.startswith(("http://", "https://")):
        return None
    cmd = ["curl", "-fsS", "--retry", "2", "--max-time", "60"]
    for h in headers:
        cmd += ["-H", h]
    r = subprocess.run(cmd + ["--", url], capture_output=True)
    return r.stdout if r.returncode == 0 else None

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        url = urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query).get("u", [""])[0]
        if url not in allowed:
            self.send_error(403)
            return
        body = fetch(url)
        if body is None:
            self.send_error(502)
            return
        if body.lstrip().startswith(b"#EXTM3U"):
            body = self.rewrite(body.decode("utf-8", "replace"), url).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def rewrite(self, text, base):
        prefix = "http://127.0.0.1:%d/" % self.server.server_port
        out = []
        for line in text.splitlines():
            if line.strip() and not line.startswith("#"):
                target = urllib.parse.urljoin(base, line.strip())
                allowed.add(target)
                ext = ".m3u8" if urllib.parse.urlsplit(target).path.endswith(".m3u8") else ".ts"
                # ffmpeg picks the format from the URL's end, query included:
                # "...seg.png" would be read as an image, so the URL ends in ext.
                line = prefix + ("p" if ext == ".m3u8" else "s") + ext + "?u=" + urllib.parse.quote(target, safe="") + "&f=" + ext
            out.append(line)
        return "\n".join(out) + "\n"

server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
print(server.server_port, os.getpid(), flush=True)

# stdin is a pipe that Sudachi, or the download, holds open. It closes when they are
# gone, even killed with no chance to stop this proxy.
def owner_gone():
    sys.stdin.buffer.read()
    os._exit(0)

threading.Thread(target=owner_gone, daemon=True).start()
server.serve_forever()
PROXY
    portfile=$(mktemp "$CACHE/proxy.XXXXXX") || return 1
    # Ignores SIGHUP like downloads do, so a download through it survives the terminal.
    exec {NGUONC_PROXY_FD}> >(trap '' HUP; exec python3 -I "$script" "$STREAM_URL" "${STREAM_HEADERS[@]}" > "$portfile" 2>/dev/null)
    for ((i = 0; i < 50; i++)); do
        read -r port NGUONC_PROXY_PID < "$portfile"
        [[ -n "$port" ]] && break
        sleep 0.1
    done
    rm -f "$portfile"
    if [[ ! "$port" =~ ^[0-9]+$ ]]; then
        nguonc_proxy_stop
        return 1
    fi
    STREAM_URL="http://127.0.0.1:$port/p.m3u8?u=$(jq -rn --arg u "$STREAM_URL" '$u | @uri')"
    STREAM_HEADERS=()
}

nguonc_proxy_stop() {
    [[ -n "$NGUONC_PROXY_PID" ]] && kill "$NGUONC_PROXY_PID" 2>/dev/null
    nguonc_proxy_release
}

# nguonc_proxy_release -- let go of the proxy; it ends with the last process holding it.
nguonc_proxy_release() {
    [[ -n "$NGUONC_PROXY_FD" ]] && exec {NGUONC_PROXY_FD}>&-
    NGUONC_PROXY_PID=""
    NGUONC_PROXY_FD=""
}

# stream_url <episode id | playlist URL> -- set STREAM_URL/STREAM_HEADERS.
# Playlist URLs come from history rows of versions before K20 and play as they
# are; their player pages cannot be played.
stream_url() {
    STREAM_URL=""
    STREAM_LABEL=""
    STREAM_HEADERS=()
    case "$1" in
        kkphim:*)
            resolve_stream "$1" || return 1
            local playlist slug="${1#kkphim:}"
            # If the rebuild fails, the CDN playlist plays as it is, ads included.
            if playlist=$(kkphim_playlist "$STREAM_URL"); then
                STREAM_URL="$playlist"
                STREAM_HEADERS=()
            else
                # Maybe the link moved since it was cached: the next try asks again.
                rm -f "$CACHE/$(hash_url "$API_KKPHIM/phim/${slug%%:*}").json"
            fi
            ;;
        nguonc:*)
            resolve_stream "$1" || return 1
            nguonc_proxy_start || { show_error "Phát NguonC cần python3 (để chạy proxy cục bộ)"; return 1; }
            # mpv remembers positions by path, and the proxy's port and link change
            # every time: play a copy of its playlist under a fixed name.
            local copy
            copy="$CACHE/playlists/nguonc-$(hash_url "$1").m3u8"
            mkdir -p "$CACHE/playlists"
            if curl -fsS --max-time 60 "$STREAM_URL" -o "$copy.$BASHPID" 2>/dev/null && mv "$copy.$BASHPID" "$copy"; then
                STREAM_URL="$copy"
            else
                rm -f "$copy.$BASHPID"
            fi
            ;;
        http*.m3u8*) STREAM_URL="$1" ;;
        *) return 1 ;;
    esac
}
# rewrite_rows <file> <column> <key> [row] -- drop rows whose column equals key,
# append row, and replace the file. The temp file sits next to the target so
# mv stays an atomic rename even when ~/.cache is another filesystem. The lock is
# on the directory, since the file itself is replaced.
# shortcut: without flock (util-linux) two windows saving at once can lose a row.
rewrite_rows() (
    if command -v flock >/dev/null; then flock 9; fi
    tmp=$(mktemp "$1.XXXXXX") || exit 1
    if ! awk -F'|' -v c="$2" -v k="$3" '$c != k' "$1" > "$tmp"; then
        rm -f "$tmp"
        exit 1
    fi
    [[ -n "${4:-}" ]] && printf '%s\n' "$4" >> "$tmp"
    mv "$tmp" "$1"
) 9< "${1%/*}"

# record_history <id> <title> <episode id> [ep] -- rows: timestamp|title|id|episode id|ep.
record_history() {
    local now
    printf -v now '%(%s)T' -1
    rewrite_rows "$HIST" 3 "$1" "$now|$(sanitize_field "$2")|$1|$(sanitize_field "$3")|$(sanitize_field "${4:-}")"
}

# record_progress <id> <ep> [percent] -- rows: id|ep, plus |percent when it was
# left unfinished.
record_progress() {
    rewrite_rows "$PROGRESS" 1 "$1" "$1|$2${3:+|$3}"
}

# add_favorite <title> <id> -- rows: timestamp|title|id.
add_favorite() {
    local ts
    printf -v ts '%(%s)T' -1
    rewrite_rows "$FAV" 3 "$2" "$ts|$(sanitize_field "$1")|$2"
}

remove_favorite() {
    rewrite_rows "$FAV" 3 "$1" && rewrite_rows "$NEW_EPS" 1 "$1"
}

# mark_seen <id> <episodes> -- a favorite's list was opened: nothing new in it. Rows
# of NEW_EPS: id|episodes when last opened|episodes at the last check.
mark_seen() {
    cut -d'|' -f3 "$FAV" | grep -qxF -- "$1" || return 0
    rewrite_rows "$NEW_EPS" 1 "$1" "$1|$2|$2"
}

# check_favorites -- at most once a day, in the background, one title a second:
# count the episodes of every favorite.
check_favorites() {
    local mark="$CACHE/favorites-check"
    [[ -s "$FAV" && -z "$(find "$mark" -mmin -1440 2>/dev/null)" ]] || return 0
    touch "$mark"
    (
        trap '' HUP
        cut -d'|' -f3 "$FAV" | while IFS= read -r id; do
            total=$(episode_rows "$id" | wc -l)
            (( total > 0 )) || continue
            seen=$(awk -F'|' -v s="$id" '$1 == s {print $2}' "$NEW_EPS")
            rewrite_rows "$NEW_EPS" 1 "$id" "$id|${seen:-$total}|$total"
            sleep 1
        done
    ) >/dev/null 2>&1 &
}

# proc_id <pid> -- "pid start-time", which no later process repeats.
proc_id() {
    local stat
    local -a f
    { read -r stat < "/proc/$1/stat"; } 2>/dev/null || return 1
    read -ra f <<< "${stat##*) }"
    printf '%s %s' "$1" "${f[19]}"
}

# download_state <log> -- finished, failed, cancelled, waiting, running or stopped.
# <log>.rc holds the exit status, <log>.pid the proc_id of its yt-dlp or, followed
# by "queue", of the shell that will start it.
download_state() {
    local pid start kind mtime now
    if [[ -f "$1.rc" ]]; then
        case "$(<"$1.rc")" in
            0)   echo finished ;;
            143) echo cancelled ;;  # SIGTERM, from cancel_download
            *)   echo failed ;;
        esac
        return
    fi
    if [[ -f "$1.pid" ]]; then
        read -r pid start kind < "$1.pid"
        if [[ -n "$start" && "$(proc_id "$pid")" == "$pid $start" ]]; then
            [[ "$kind" == queue ]] && echo waiting || echo running
            return
        fi
    elif mtime=$(stat -c %Y "$1" 2>/dev/null); then
        # Rows of earlier versions have no .pid: running if the log moved lately.
        printf -v now '%(%s)T' -1
        (( now - mtime < 600 )) && { echo running; return; }
    fi
    echo stopped
}

# cancel_download <log> -- stop its yt-dlp; the parts stay for a retry, unless one is
# missing (settle_hole).
cancel_download() {
    local pid kind i
    read -r pid _ kind 2>/dev/null < "$1.pid"
    [[ -n "$pid" && "$kind" != queue ]] || return 1
    kill "$pid" 2>/dev/null || return 1
    for ((i = 0; i < 20; i++)); do
        [[ -f "$1.rc" ]] && return 0
        sleep 0.1
    done
    return 1
}

# forget_download <log> -- drop it from the list; the video file stays. The log may be
# the only record of a hole in the parts of a killed run.
forget_download() {
    local file
    if [[ "$(download_state "$1")" != finished ]]; then
        file=$(awk -F'|' -v l="$1" '$3 == l {print $2}' "$TASKS")
        [[ -n "$file" ]] && settle_hole "$1" "$DL/$file"
    fi
    # Its row may be all that tells whose file it is. Whoever holds the lock notes it too.
    ( if command -v flock >/dev/null; then flock -n 9 || exit; fi; note_files ) 9< "$CACHE"
    rewrite_rows "$TASKS" 3 "$1" && rm -f "$1" "$1.rc" "$1.pid"
}

# note_files -- add the downloads of versions without $FILES to it, from their rows and
# logs. Several may name one file: it is of the last one that wrote to it.
note_files() {
    local file log id version
    local -A owner=()
    touch "$FILES"
    while IFS='|' read -r file _; do
        [[ -n "$file" ]] && owner[$file]=known
    done < "$FILES"
    while IFS='|' read -r _ file log id; do
        [[ -n "$file" && -n "$id" && "${owner[$file]:-}" != known ]] || continue
        version=""
        { IFS= read -r version < "$log"; } 2>/dev/null
        [[ "$version" == "Bản: "* ]] || continue
        if [[ -z "${owner[$file]:-}" ]] || { grep -qE '^\[download\] +[0-9.]+%' "$log" &&
            ! grep -q 'has already been downloaded' "$log"; }; then
            owner[$file]="$id|$(sanitize_field "${version#Bản: }")"
        fi
    done < "$TASKS"
    for file in "${!owner[@]}"; do
        [[ "${owner[$file]}" == known ]] || rewrite_rows "$FILES" 1 "$file" "$file|${owner[$file]}"
    done
}

# claim_file <title> <episode id> <version> <pid> -- print the file name for this content
# and note it in $FILES (rows: file|episode id|version|proc_id of the shell downloading it),
# so no other film, episode or version is saved over it or resumes its parts. The plain
# name goes to whoever comes first; the others add what tells them apart. 2 when another
# shell is downloading the same content. Locked, since two queues may ask at once.
claim_file() (
    declare -A owner=() holder=()
    if command -v flock >/dev/null; then flock 9; fi
    note_files
    mine="$2|$(sanitize_field "$3")"
    while IFS='|' read -r file id version proc; do
        [[ -n "$file" ]] || continue
        owner[$file]="$id|$version"
        [[ -n "$proc" && "$(proc_id "${proc%% *}")" == "$proc" ]] && holder[$file]="${proc%% *}"
    done < "$FILES"
    # A queue started by a version without $FILES (its logs are <time>_<file>.log) may
    # still be at work; what waits there has no version yet.
    while IFS='|' read -r _ file log id; do
        [[ "${log##*/}" =~ ^[0-9]+_ && "$(download_state "$log")" == @(running|waiting) ]] || continue
        read -r proc _ 2>/dev/null < "$log.pid"
        holder[$file]="${proc:-old}"
        [[ "$id" == "$2" && -z "${owner[$file]:-}" ]] && owner[$file]="$mine"
    done < "$TASKS"
    taken() {
        [[ -n "${holder[$1]:-}" || -e "$DL/$1" || -e "$DL/$1.part" || -e "$DL/$1.ytdl" || -e "$DL/${1%.mp4}_thiếu_đoạn.mp4" ]]
    }

    base=$(download_file "$1")
    name=""
    for file in "$base" "${!owner[@]}"; do
        [[ "${owner[$file]:-}" == "$mine" ]] && taken "$file" && { name="$file"; break; }
    done
    if [[ -n "$name" ]]; then
        # $$ claims for the download it is about to start.
        [[ -z "${holder[$name]:-}" || "${holder[$name]}" == "$4" || "${holder[$name]}" == "$$" ]] || exit 2
    elif ! taken "$base"; then
        name="$base"
    else
        id="${owner[$base]:-}"
        id="${id%%|*}"
        if [[ "$id" == "$2" ]]; then
            tags=("${3#* · }")
        elif [[ "$2" == *:*:* && "${id%:*}" == "${2%:*}" ]]; then
            tags=("${2##*:}")
        else
            tags=("$(meta "$2" --max-time 5 --retry 0 2>/dev/null | jq -r '.year // empty' | grep -oE -m1 '[0-9]{4}')" "${3#* · }")
        fi
        for tag in "${tags[@]}" "$(hash_url "$mine")"; do
            [[ -n "$tag" ]] || continue
            tag=$(download_file "$tag")
            tag="${tag%.mp4}"
            # Room for the suffixes of logs and parts; the hash always fits.
            (( ${#tag} == 32 )) && tag="${tag:0:8}"
            (( $(printf '%s' "$tag" | wc -c) <= 24 )) || continue
            name="${base%.mp4}_($tag).mp4"
            taken "$name" || break
        done
    fi
    rewrite_rows "$FILES" 1 "$name" "$name|$mine|$(proc_id "$4")"
    printf '%s' "$name"
) 9< "$CACHE"

# download_episode <url> <title> [<url> <title>]... -- download in the background,
# one episode after another. The first link is resolved here (it may ask for a
# version); later ones only when their turn comes, since NguonC links expire in
# minutes.
download_episode() {
    local -a items=("$@")
    local first
    if ! command -v yt-dlp >/dev/null 2>&1; then
        show_error "Thiếu yt-dlp để tải phim"
        return 1
    fi
    mkdir -p "$CACHE/downloads"
    touch "$TASKS"
    while (( ${#items[@]} )); do
        stream_url "${items[0]}" || { show_error "Không lấy được link tải"; return 1; }
        # Two yt-dlp on one file take each other's fragments, and both fail.
        first=$(claim_file "${items[1]}" "${items[0]}" "$STREAM_LABEL" "$$") && break
        nguonc_proxy_stop
        items=("${items[@]:2}")
    done
    (( ${#items[@]} )) || { show_error "Tập này đang tải"; return 1; }
    (
        # Closing the terminal must not kill the downloads; yt-dlp inherits this.
        trap '' HUP
        NO_ASK=1
        local i ok now file self=$BASHPID  # read here: inside $( ) it is another shell
        local -a logs
        printf -v now '%(%s)T' -1
        for ((i = 0; i < ${#items[@]}; i += 2)); do
            # The others get theirs when their version is known, in download_one.
            file=$(download_file "${items[i + 1]}")
            logs[i]="$CACHE/downloads/${now}-$self-${i}_$file.log"
            (( i == 0 )) && file="$first"
            printf '%s queue' "$(proc_id "$self")" > "${logs[i]}.pid"
            rewrite_rows "$TASKS" 3 "${logs[i]}" "$(sanitize_field "${items[i + 1]}")|$file|${logs[i]}|${items[i]}"
        done
        for ((i = 0; i < ${#items[@]}; i += 2)); do
            ok=1
            if (( i > 0 )) && [[ -f "${logs[i]}.pid" ]]; then
                stream_url "${items[i]}" >/dev/null 2>&1 || ok=""
            fi
            # Removed from the list while it waited or its link was asked for.
            [[ -f "${logs[i]}.pid" ]] || { nguonc_proxy_stop; continue; }
            download_one "${items[i + 1]}" "$ok" "${logs[i]}" "${items[i]}" "$self"
        done
    ) &
    # The downloads own the NguonC proxy now; this shell must not stop it.
    nguonc_proxy_release

    command -v notify-send >/dev/null 2>&1 && notify-send "Sudachi" "⬇ Đang tải: ${items[1]}"
    # Titles come from the API: print them with %s so "\033" or "\c" stay text.
    printf "${C_G}  Đang tải: %s${C_R}\n" "${items[1]}"
    (( ${#items[@]} > 2 )) && printf "${C_G}  và %d tập nữa, lần lượt từng tập${C_R}\n" $(( ${#items[@]} / 2 - 1 ))
    printf "${C_C}  Lưu tại: %s${C_R}\n" "$DL"
    sleep 1
}

# download_file <title> -- the plain file name for it (see claim_file). File systems take 255
# bytes, and the logs and yt-dlp's parts add to it: longer titles lose their end,
# not the episode.
download_file() {
    local name ep
    name=$(printf '%s' "$1" | sed 's|[/\\:*?"<>|]| - |g' | tr -s ' ' | sed 's/^ *//;s/ *$//' | tr ' ' '_')
    local LC_ALL=C  # lengths in bytes
    if (( ${#name} > 200 )); then
        ep="_-_${name##*_-_}"
        (( ${#ep} < 100 )) || ep=""
        name="${name:0:200 - ${#ep}}"
        # Drop the last letter, which may be cut in half.
        while [[ "$name" == *[$'\x80'-$'\xbf'] ]]; do name="${name%?}"; done
        name="${name%?}$ep"
    fi
    printf '%s.mp4' "${name:-sudachi_$(date +%s)}"
}

# settle_hole <log> <film> -- when yt-dlp skipped a fragment, or counted one that the
# full disk did not take: 1 if it did not. Its parts
# go, since it would resume behind the hole and report success, and a film already
# renamed moves aside, else a retry finds it "already downloaded". The log is marked, so
# it is held against a run only once.
settle_hole() {
    local holed="${2%.mp4}_thiếu_đoạn.mp4"
    grep -qE 'Skipping fragment|No space left on device|Disk quota exceeded' "$1" 2>/dev/null || return 1
    rm -f "$2.part" "$2.ytdl" "$2".part-Frag*
    sed -i 's/Skipping fragment/Skipped fragment/; s/No space left/No space was left/; s/quota exceeded/quota was exceeded/' "$1"
    echo "Có đoạn không tải hoặc không ghi được. ^R để tải lại từ đầu." >> "$1"
    [[ -f "$2" ]] && mv -f "$2" "$holed" && echo "Bản thiếu lưu ở $holed" >> "$1"
    return 0
}

# download_one <title> <resolved> <log> <episode id> <pid> -- run yt-dlp on STREAM_URL (set by
# stream_url) in the shell <pid>; an empty <resolved> records a failed link instead. The log starts
# with the version, for a retry.
download_one() {
    local title="$1" log_file="$3" h rc out file old_log
    local -a hdr=()
    for h in "${STREAM_HEADERS[@]}"; do
        hdr+=(--add-header "$h")
    done
    local src_url="$STREAM_URL"
    if [[ "$STREAM_URL" == /* ]]; then
        src_url="file://$STREAM_URL"
        hdr+=(--enable-file-urls)
    fi

    if [[ -n "$2" ]]; then
        file=$(claim_file "$title" "$4" "$STREAM_LABEL" "$5")
        if (( $? == 2 )); then
            # Another queue is at it: once is enough.
            nguonc_proxy_stop
            forget_download "$log_file"
            return
        fi
        # -o is a template: a "%" in the path is written "%%".
        out="$DL/$file"
        # Removed from the list while the name was looked for.
        if [[ ! -f "$log_file.pid" ]]; then
            nguonc_proxy_stop
            rewrite_rows "$FILES" 1 "$file" "$file|$4|$(sanitize_field "$STREAM_LABEL")"
            return
        fi
        # It was queued under its plain name.
        grep -qF "|$file|$log_file|" "$TASKS" || rewrite_rows "$TASKS" 3 "$log_file" "$(sanitize_field "$title")|$file|$log_file|$4"
        # A run killed after a skip could not settle it itself.
        [[ -s "$TASKS" ]] && while IFS='|' read -r _ file old_log _; do
            [[ "$file" == "${out##*/}" ]] && settle_hole "$old_log" "$out"
        done < "$TASKS"
        printf 'Bản: %s\n' "$STREAM_LABEL" > "$log_file"
        yt-dlp "$src_url" "${hdr[@]}" -N 8 --newline -o "${out//%/%%}" >> "$log_file" 2>&1 &
        proc_id $! > "$log_file.pid"
        wait $!
        rc=$?
        # yt-dlp skips a fragment it cannot get and still exits 0. Not
        # --abort-on-unavailable-fragments: with -N it loses fragments when it resumes.
        settle_hole "$log_file" "$out" && (( rc == 0 )) && rc=1
        # Done with it: the row stays, without a holder.
        rewrite_rows "$FILES" 1 "${out##*/}" "${out##*/}|$4|$(sanitize_field "$STREAM_LABEL")"
    else
        echo "Không lấy được link tải" > "$log_file"
        rc=1
    fi
    nguonc_proxy_stop
    printf '%s\n' "$rc" > "$log_file.rc"
    if command -v notify-send >/dev/null 2>&1; then
        if [[ $rc -eq 0 ]]; then
            notify-send "Sudachi" "✅ Tải xong: $title"
        elif [[ $rc -ne 143 ]]; then
            notify-send -u critical "Sudachi" "❌ Lỗi khi tải: $title"
        fi
    fi
}

# play_file <path> -- a finished download.
play_file() {
    local -a args=("$1")
    [[ -f "$1" ]] || { show_error "Không thấy file $1"; return 1; }
    [[ "$PLAYER_DEFAULT" == mpv ]] && args+=("--force-window" "--save-position-on-quit")
    trap '' INT
    "$PLAYER_DEFAULT" "${args[@]}" >/dev/null 2>&1
    trap 'exit 130' INT TERM
}

view_downloads() {
    local list title file log id label status output key
    while true; do
        list=""
        [[ -s "$TASKS" ]] && while IFS='|' read -r title file log id; do
            [[ -z "$title" ]] && continue
            case "$(download_state "$log")" in
                finished)  status=$'\033[32mxong    \033[0m' ;;
                failed)    status=$'\033[31mlỗi     \033[0m' ;;
                cancelled) status=$'\033[2mđã hủy  \033[0m' ;;
                running)   status=$'\033[33mđang tải\033[0m' ;;
                waiting)   status=$'\033[33mđang chờ\033[0m' ;;
                *)         status=$'\033[2mđã dừng \033[0m' ;;
            esac
            list="$status $title|$log|$file|$id|$title"$'\n'"$list"
        done < "$TASKS"
        [[ -n "$list" ]] || { show_error "Chưa có lượt tải nào"; return; }

        output=$(printf '%s' "$list" | fzf "${FZF_OPTS[@]}" \
            --delimiter='|' --with-nth='{1}' --prompt="Tải về > " \
            --header="Enter xem phim đã tải · ^R tải lại · ^X hủy, rồi xóa khỏi danh sách" \
            --expect=enter,ctrl-r,ctrl-x \
            --preview='tail -n 25 {2} 2>/dev/null || echo "Không có log"' --preview-window=down,55%,wrap,border-top)
        [[ "$output" == *$'\n'* ]] || return
        key="${output%%$'\n'*}"
        IFS='|' read -r _ log file id title <<< "${output#*$'\n'}"
        status=$(download_state "$log")
        case "$key:$status" in
            enter:finished) play_file "$DL/$file" ;;
            enter:*)        show_error "Tập này chưa tải xong" ;;
            ctrl-r:running) show_error "Tập này đang tải" ;;
            ctrl-r:waiting) show_error "Tập này đang chờ đến lượt" ;;
            ctrl-r:*)
                if [[ -z "$id" ]]; then
                    show_error "Lượt tải cũ không ghi lại tập phim, hãy tải từ danh sách tập"
                else
                    # Same version as before: the parts already there are of that one.
                    label=$(sed -n '1s/^Bản: //p' "$log" 2>/dev/null)
                    VERSION_PREF="${label:-$VERSION_PREF}" download_episode "$id" "$title" && forget_download "$log"
                fi
                ;;
            ctrl-x:running) cancel_download "$log" || show_error "Không hủy được" ;;
            ctrl-x:*)       forget_download "$log" || show_error "Không xóa được" ;;
        esac
    done
}

# vlc_plays_hls -- Arch/CachyOS split VLC into plugin packages; without the TS
# demuxer (vlc-plugin-dvb) and the ffmpeg decoder (vlc-plugin-ffmpeg) it opens
# every stream and silently plays nothing.
vlc_plays_hls() {
    local mods
    mods=$(vlc --list 2>/dev/null)
    grep -qE '^[[:space:]]+ts[[:space:]]' <<< "$mods" && grep -qE '^[[:space:]]+avcodec[[:space:]]' <<< "$mods"
}

vlc_warning() {
    show_error "VLC thiếu plugin phát phim: sudo pacman -S vlc-plugin-dvb vlc-plugin-ffmpeg"
}

# A line for home's header, instead of a pause at every start.
NOTICE=""
check_player() {
    if [[ "$PLAYER_DEFAULT" == vlc ]] && command -v vlc &>/dev/null && ! vlc_plays_hls; then
        if command -v mpv &>/dev/null; then
            PLAYER_DEFAULT="mpv"
            NOTICE="VLC thiếu plugin, đang dùng mpv"$'\n'"(cài vlc-plugin-dvb vlc-plugin-ffmpeg)"
        else
            vlc_warning
        fi
    fi
    command -v "$PLAYER_DEFAULT" &>/dev/null && return 0
    if command -v mpv &>/dev/null; then
        PLAYER_DEFAULT="mpv"
    elif command -v vlc &>/dev/null; then
        PLAYER_DEFAULT="vlc"
    else
        echo -e "${C_Y}⚠ Không tìm thấy MPV hoặc VLC!${C_R}"
        echo -e "${C_C}Vui lòng cài đặt: sudo pacman -S mpv${C_R}"
        exit 1
    fi
}

# read_play_result <mpv log> -- PLAY_PCT is how far in mpv stopped; empty when the
# episode counts as watched: played to the end, quit in the last 10%
# (credits), or not known (VLC, or a mpv.conf that turns the terminal off).
# PLAY_EOF is 1 when it played to the end.
PLAY_PCT=""
PLAY_EOF=""
read_play_result() {
    PLAY_PCT=""
    grep -q 'Exiting\.\.\. (' "$1" || return 0
    PLAY_PCT=$(sed -n 's/^POS \([0-9]\{1,3\}\).*/\1/p' "$1" | tail -1)
    if grep -q 'Exiting\.\.\. (End of file)' "$1"; then
        # Without network mpv skips the rest and ends "normally" halfway: not watched.
        # A seek past the end stops at a low percent too, but fails no segment.
        (( ${PLAY_PCT:-100} < 90 )) && grep -q 'Failed to open segment' "$1" || { PLAY_EOF=1; PLAY_PCT=""; }
    else
        PLAY_PCT="${PLAY_PCT:-0}"
        (( PLAY_PCT < 90 )) || PLAY_PCT=""
    fi
}

# play_video <url> <title> -- blocks until the player exits, then sets PLAY_PCT.
# Ctrl+C reaches the player (it quits on its own) but not this script.
play_video() {
    local url="$1" title="$2" h rc=0
    local -a args=()

    if ! stream_url "$url"; then
        show_error "Không lấy được link phát"
        return 1
    fi

    PLAY_PCT=""
    PLAY_EOF=""
    trap '' INT
    case "$PLAYER_DEFAULT" in
        vlc)
            args=("$STREAM_URL" "--meta-title=$title" "--no-video-title-show" "--no-input-fast-seek" "--network-caching=3000")
            for h in "${STREAM_HEADERS[@]}"; do
                case "${h%%:*}" in
                    Referer)    args+=("--http-referrer=${h#*: }") ;;
                    User-Agent) args+=("--http-user-agent=${h#*: }") ;;
                esac
            done
            vlc "${args[@]}" >/dev/null 2>&1
            ;;
        *)
            # Playlists keep discontinuities where ads were cut; the RAM cache
            # serves backward seeks across them.
            local media="$STREAM_URL"
            # KKPhim rebuilt locally: mpv plays the EDL next to it (see kkphim_playlist).
            [[ "$STREAM_URL" == /*.m3u8 && -s "${STREAM_URL%.m3u8}.edl" ]] && media="${STREAM_URL%.m3u8}.edl"
            args=("$media" "--title=$title" "--force-window" "--save-position-on-quit"
                "--cache=yes" "--demuxer-seekable-cache=yes" "--demuxer-max-bytes=150M" "--demuxer-max-back-bytes=100M"
                # What read_play_result reads.
                '--term-status-msg=POS ${=percent-pos}' "--no-quiet" "--msg-level=all=no,cplayer=info,statusline=status,ffmpeg/demuxer=warn")
            for h in "${STREAM_HEADERS[@]}"; do
                # -append takes one header verbatim; User-Agent values contain commas.
                args+=("--http-header-fields-append=$h")
            done
            # A local playlist with https segments needs the hls demuxer and more
            # protocols than ffmpeg allows for files by default (else it stalls).
            if [[ "$STREAM_URL" == /* ]]; then
                args+=("--demuxer-lavf-format=hls" '--demuxer-lavf-o=protocol_whitelist="https,http,file,tcp,tls,crypto,data"')
            fi
            mpv "${args[@]}" > "$RUN/mpv.log" 2>&1
            rc=$?
            read_play_result "$RUN/mpv.log"
            ;;
    esac
    trap 'exit 130' INT TERM
    nguonc_proxy_stop
    # mpv exits 1 when it cannot start and 2 when nothing could be played: not watched.
    (( rc == 1 || rc == 2 )) && { show_error "mpv không phát được tập này"; return 1; }
    return 0
}

show_error() { printf "${C_Y}%s${C_R}\n" "$1"; sleep 1; }


create_preview_script() {
    local script="$RUN/preview.sh"
    cat > "$script" << EOF || return 1
#!/bin/bash
UA="$UA"
CACHE="$CACHE"
API_KKPHIM="$API_KKPHIM"
API_NGUONC="$API_NGUONC"
$(declare -f hash_url fetch get meta kkphim_meta nguonc_meta)
IFS='|' read -r _ ten nam nguon id anh _ <<< "\$1"

time_dur="" cats="" quocgia="" clean_content=""
if detail=\$(meta "\$id" --max-time 3 --retry 0 2>/dev/null); then
    { IFS= read -r time_dur; IFS= read -r cats; IFS= read -r quocgia; IFS= read -r poster; IFS= read -r clean_content; } < <(
        jq -r '(.runtime // ""), ([.genres[]?] | join(", ")), ([.country[]?] | join(", ")), (.poster // ""),
            (.description // "" | gsub("<[^>]+>"; " ") | gsub("&quot;"; "\"") | gsub("&#0?39;"; "'"'"'")
                | gsub("&lt;"; "<") | gsub("&gt;"; ">") | gsub("&nbsp;"; " ") | gsub("&amp;"; "&") | gsub("[[:space:]]+"; " ") | ltrimstr(" ") | rtrimstr(" "))' <<< "\$detail")
    [[ -z "\$anh" ]] && anh="\$poster"
fi

cols="\${FZF_PREVIEW_COLUMNS:-80}"
wrap_w=\$(( cols - 2 ))
[[ \$wrap_w -lt 35 ]] && wrap_w=35

poster_h=\$(( cols * 18 / 100 ))
[[ \$poster_h -lt 12 ]] && poster_h=12
[[ \$poster_h -gt 17 ]] && poster_h=17

# API values are printed with %s so their backslashes stay text.
printf '\033[1m%s\033[0m\n' "\$ten"

chafa_fmt="symbols"
case "\$TERM" in
    xterm-kitty|kitty*) chafa_fmt="kitty" ;;
    foot*|contour|mlterm*|yaft*) chafa_fmt="sixel" ;;
esac
[[ -n "\$KITTY_WINDOW_ID" || -n "\$GHOSTTY_RESOURCES_DIR" ]] && chafa_fmt="kitty"
# tmux and screen inherit those variables but swallow the images.
[[ -n "\$TMUX\$STY" ]] && chafa_fmt="symbols"
# kitty images outlive the text fzf clears: drop the last poster first, even for a row without one.
[[ "\$chafa_fmt" == "kitty" ]] && printf '\033_Ga=d,d=A\033\\\\'

# Only http(s) posters: anything else would reach curl as an option.
if [[ "\$anh" == http* ]] && command -v chafa &>/dev/null; then

    mkdir -p "$CACHE/desc"
    img_cache="$CACHE/desc/\$(hash_url "\$anh").img"
    if [[ ! -s "\$img_cache" ]]; then
        # A poster cut off by the timeout (or by fzf) must not stay in the cache.
        curl -fsS --max-time 4 "\$anh" -o "$RUN/poster.\$\$" 2>/dev/null \
            && mv "$RUN/poster.\$\$" "\$img_cache"
    fi

    if [[ -s "\$img_cache" ]]; then
        im=\$(command -v magick || command -v convert)
        if [[ -n "\$im" ]]; then
            # Pad into a fixed box so every poster is centered at the same size.
            "\$im" "\$img_cache[0]" -resize "x\$(( poster_h * 20 ))>" -background none -gravity center \
                -extent "\$(( cols * 10 ))x\$(( poster_h * 20 ))" png:- 2>/dev/null \
                | chafa -f "\$chafa_fmt" --probe off -s "\${cols}x\${poster_h}" - 2>/dev/null
        else
            chafa -f "\$chafa_fmt" --probe off -s "\${wrap_w}x\${poster_h}" --align center "\$img_cache" 2>/dev/null
        fi
        if [[ "\$chafa_fmt" == "kitty" ]]; then
            for ((i=1; i<poster_h; i++)); do
                echo ""
            done
        fi
    fi
fi

facts=""
for f in "\$nam" "\$nguon" "\$quocgia" "\$time_dur"; do
    [[ -n "\$f" ]] && facts="\${facts:+\$facts · }\$f"
done
echo
[[ -n "\$facts" ]] && printf '%s\n' "\$facts"
[[ -n "\$cats" ]] && printf '\033[2m%s\033[0m\n' "\$cats"
[[ -n "\$clean_content" ]] && printf '\n%s\n' "\$clean_content" | fold -s -w "\$wrap_w"
EOF
    chmod +x "$script"
    echo "$script"
}


# episode_title <name> <episode>
episode_title() {
    if [[ "$2" =~ ^[0-9]+$ ]]; then printf '%s - Tập %s' "$1" "$2"; else printf '%s - %s' "$1" "$2"; fi
}

# play_episode <id> <name> <episode> <episode id> -- play it and record it; with
# AUTO_NEXT the following ones too, until one is quit.
play_episode() {
    local next ep="$3" VERSION_PREF="$VERSION_PREF"
    play_one "$@" || return 1
    while [[ -n "$AUTO_NEXT" && -n "$PLAY_EOF" ]]; do
        next=$(next_episode "$1" "$ep")
        [[ -n "$next" ]] || break
        ep="${next%%|*}"
        # The version just watched, without asking again.
        VERSION_PREF="${STREAM_LABEL:-$VERSION_PREF}"
        printf "${C_G}▶ Tập kế: %s${C_R}\n" "$(episode_title "$2" "$ep")"
        play_one "$1" "$2" "$ep" "${next#*|}" || break
    done
    return 0
}

# play_one <same arguments> -- a single episode.
play_one() {
    local title
    title=$(episode_title "$2" "$3")
    play_video "$4" "$title" || return 1
    # Quit before the first frame: mpv keeps its saved position, so keep the percent.
    [[ "$PLAY_PCT" == 0 ]] && PLAY_PCT=$(awk -F'|' -v s="$1" -v e="$3" '$1 == s && $2 == e {p = $3} END {print p + 0}' "$PROGRESS")
    record_history "$1" "$title" "$4" "$3" || show_error "Không ghi được lịch sử"
    record_progress "$1" "$3" "$PLAY_PCT" || show_error "Không ghi được tiến độ"
}

# episode_rows <title id> -- "name|episode id" per line. A movie without an episode
# list plays the title id: its first episode.
episode_rows() {
    local res
    res=$(meta "$1") || return 1
    jq -r --arg id "$1" 'if (.videos | length) == 0 then "Full|\($id)"
        else .videos[] | "\((.title // "") | gsub("[|[:cntrl:]]"; "-"))|\(.id)" end' <<< "$res"
}

# next_episode <title id> <episode> -- the row after it; empty when it was left
# unfinished, is the last one or is not listed.
next_episode() {
    awk -F'|' -v s="$1" -v e="$2" '$1 == s && $2 == e && $3 != "" {found = 1} END {exit !found}' "$PROGRESS" && return
    episode_rows "$1" | awk -F'|' -v e="$2" 'hit {print; exit} $1 == e {hit = 1}'
}

# watch_episode <id> <name> -- the episode list, cursor on the episode left
# unfinished, else on the one after the last watched.
watch_episode() {
    local id="$1" ten="$2" ds_tap
    printf '\033[2mĐang tải...\033[0m\n'

    ds_tap=$(episode_rows "$id") || { show_error "Không lấy được thông tin"; return; }
    [[ -z "$ds_tap" ]] && { show_error "Không có tập phim"; return; }

    local chon phim data marked tap url last_ep pct pos total next continue_header
    local -a dl
    total=$(wc -l <<< "$ds_tap")
    mark_seen "$id" "$total"
    while true; do
        pos=1
        continue_header=""
        IFS='|' read -r last_ep pct < <(awk -F'|' -v s="$id" '$1 == s {row = $2 "|" $3} END {print row}' "$PROGRESS")
        if [[ -n "$last_ep" ]]; then
            pos=$(awk -F'|' -v e="$last_ep" '$1 == e {n = NR} END {print n + 0}' <<< "$ds_tap")
            if (( pos == 0 )); then
                # The saved episode name is no longer listed (renamed): no claim.
                pos=1
            else
                if [[ -n "$pct" ]]; then
                    next="đang xem dở"
                    pct=" ($pct%)"
                elif (( pos < total )); then
                    pos=$((pos + 1))
                    next="tiếp"
                else
                    next="đã xem hết, tập cuối"
                fi
                tap=$(sed -n "${pos}p" <<< "$ds_tap")
                tap="${tap%%|*}"
                [[ "$tap" =~ ^[0-9]+$ ]] && tap="Tập $tap"
                continue_header=" · $next: $tap$pct"
            fi
        fi
        chon=$(fzf "${FZF_OPTS[@]}" \
            --header="$ten$continue_header"$'\n'"Enter xem · Tab tải · ^Space đánh dấu nhiều tập · ^F yêu thích" \
            --prompt="Tập > " --multi --bind "ctrl-space:toggle+down" \
            --delimiter='|' --with-nth='{1}' --bind "load:pos($pos)" \
            --expect=enter,tab,ctrl-f <<< "$ds_tap")
        [[ "$chon" == *$'\n'* ]] || break

        phim="${chon%%$'\n'*}"
        marked="${chon#*$'\n'}"
        # Several lines when episodes were marked; only Tab uses more than the first.
        data="${marked%%$'\n'*}"
        tap="${data%%|*}"
        url="${data#*|}"
        case "$phim" in
            enter)
                play_episode "$id" "$ten" "$tap" "$url"
                ;;
            tab)
                dl=()
                while IFS='|' read -r tap url; do
                    dl+=("$url" "$(episode_title "$ten" "$tap")")
                done <<< "$marked"
                download_episode "${dl[@]}"
                ;;
            ctrl-f)
                add_favorite "$ten" "$id" && mark_seen "$id" "$total" || show_error "Không lưu được yêu thích"
                ;;
        esac
    done
}

# open_choice <fzf line> -- open the title from a formatted list row; asks for
# the source when search found it on several providers.
open_choice() {
    local -a arr=()
    local id ten pick
    [[ -n "$1" ]] || return
    IFS='|' read -ra arr <<< "$1"
    id="${arr[4]}"
    ten="${arr[1]}"
    # History rows from before K20 hold a playlist URL instead of an id.
    if [[ "$id" == *://* ]]; then
        play_video "$id" "$ten"
        return
    fi
    if [[ "${arr[6]:-}" == *"^"* ]]; then
        pick=$(tr '^' '\n' <<< "${arr[6]}" \
            | awk -F'~' '{ p = $1; sub(/:.*/, "", p); printf "[%s] %s~%s~%s\n", p, $2, $2, $1 }' \
            | fzf "${FZF_OPTS[@]}" --delimiter='~' --with-nth='{1}' --prompt="Nguồn > ") || return
        IFS='~' read -r _ ten id <<< "$pick"
    fi
    watch_episode "$id" "$ten"
}
# browse_catalog <prompt> <list function> <api path> -- a catalog page by page.
# Esc in the episode list comes back here.
browse_catalog() {
    local prompt="$1" list_fn="$2" path="$3" page=1
    local items output key chon rc source=KKPhim
    [[ "$list_fn" == nguonc_list ]] && source=NguonC

    while true; do
        items=$("$list_fn" "$path" "$page")
        rc=$?
        # NguonC answers 422 (curl: 22) past the last page: that is not an error.
        if (( rc != 0 && !(rc == 22 && page > 1) )); then
            show_error "Không kết nối được $source"
            (( page > 1 )) || break
        fi
        if [[ -z "$items" ]]; then
            if [[ $page -gt 1 ]]; then
                ((page--))
                continue
            fi
            show_error "Không có kết quả"
            break
        fi

        output=$(format_movie_items <<< "$items" | fzf "${FZF_OPTS[@]}" \
            --delimiter='|' --with-nth='{1}' \
            --preview="'$PREVIEW' {}" \
            --header="trang $page · ←/→ đổi trang" \
            --prompt="$prompt > " \
            --expect="right,left,enter")

        key="${output%%$'\n'*}"
        chon=""
        [[ "$output" == *$'\n'* ]] && chon="${output#*$'\n'}"
        case "$key" in
            right) ((page++)) ;;
            left)  [[ $page -gt 1 ]] && ((page--)) ;;
            *)
                [[ -n "$chon" ]] || break
                # Back from the episode list: same page again.
                open_choice "$chon"
                ;;
        esac
    done
}


create_search_script() {
    local script="$RUN/search.sh"
    cat > "$script" << EOF || return 1
#!/bin/bash
UA="$UA"
API_KKPHIM="$API_KKPHIM"
API_NGUONC="$API_NGUONC"
CACHE="$CACHE"
$(declare -f hash_url fetch get kkphim_list nguonc_list group_results format_movie_items)

rm -f "$RUN/notice"
# Under two letters: the history, one row per title, newest first. Rows from
# before K20 have no id (column 3 has no ":"); their playlist URL stands in.
if [[ \${#1} -lt 2 ]]; then
    [[ -s "$HIST" ]] || exit 0
    printf -v now '%(%s)T' -1
    sort -t'|' -k1,1rn "$HIST" | awk -F'|' -v now="\$now" '!seen[\$3]++ {
        name = \$2; last = 0; off = 0
        # Titles are "<name> - <episode>": cut at the last " - ".
        while ((i = index(substr(name, off + 1), " - ")) > 0) { last = off + i; off += i + 2 }
        id = (\$3 ~ /:/) ? \$3 : \$4
        prov = (\$3 ~ /:/) ? substr(\$3, 1, index(\$3, ":") - 1) : ""
        if (last && prov != "") name = substr(name, 1, last - 1)
        ep = \$5; if (ep ~ /^[0-9]+\$/) ep = "Tập " ep
        ep = (prov != "") ? ep " · " : ""
        d = now - \$1
        if (d < 3600) ago = int(d / 60) " phút trước"
        else if (d < 86400) ago = int(d / 3600) " giờ trước"
        else ago = int(d / 86400) " ngày trước"
        printf "%s\033[2m  %s%s\033[0m|%s||%s|%s||\n", name, ep, ago, name, prov, id
    }'
    exit 0
fi
q=\$(jq -rn --arg q "\$1" '\$q|@uri')
# fzf kills this script and its fetches (SIGKILL to the group) on every
# keystroke, so no trap would run: cleanup removes the directory with \$RUN.
tmp=\$(mktemp -d "$RUN/q.XXXXXX") || exit 0
trap 'rm -rf "\$tmp"' EXIT

# Both sources in parallel; one title on both becomes one row. A <source>.rc file
# says that source is done. Everything is redirected: fzf waits for whoever holds
# its pipe, and a late source goes on alone to fill the cache.
{
    kkphim_list "v1/api/tim-kiem?keyword=\$q&limit=64" 1 --max-time 6 --retry 0 > "\$tmp/k"
    echo \$? > "\$tmp/k.rc"
} >/dev/null 2>&1 &
{
    # NguonC answers 10 titles a page: ask for three.
    for p in 1 2 3; do
        nguonc_list "films/search?keyword=\$q" "\$p" --max-time 6 --retry 0 > "\$tmp/n\$p" &
        [[ \$p == 1 ]] && first=\$!
    done
    wait "\$first"
    rc=\$?
    wait
    echo \$rc > "\$tmp/n.rc"
} >/dev/null 2>&1 &

# Once one source has rows to show, the other gets two more seconds.
wait -n
for ((i = 0; i < 20; i++)); do
    [[ -e "\$tmp/k.rc" && -e "\$tmp/n.rc" ]] && break
    [[ ( -e "\$tmp/k.rc" && -s "\$tmp/k" ) || ( -e "\$tmp/n.rc" && -s "\$tmp/n1" ) ]] || { wait; break; }
    sleep 0.1
done

# home shows the notice under its keys: an empty list may also mean no network.
rows=()
for s in k:KKPhim n:NguonC; do
    if ! rc=\$(cat "\$tmp/\${s%%:*}.rc" 2>/dev/null); then
        printf '\n%s chưa trả lời, gõ lại để thử' "\${s#*:}"
    elif [[ "\$rc" != 0 ]]; then
        printf '\nkhông kết nối được %s' "\${s#*:}"
    fi
done > "$RUN/notice"
[[ -e "\$tmp/k.rc" ]] && rows+=("\$tmp/k")
[[ -e "\$tmp/n.rc" ]] && rows+=("\$tmp/n1" "\$tmp/n2" "\$tmp/n3")
cat /dev/null "\${rows[@]}" | group_results | format_movie_items
EOF
    chmod +x "$script"
    echo "$script"
}


# home [query] -- the main screen: history until two letters are typed, then
# search results; other screens hang off keys. Esc quits Sudachi.
home() {
    local query="${1:-}" search output rc key chon col header new
    local -a arr
    search=$(create_search_script) || { show_error "Không tạo được script tìm kiếm"; return; }

    # --print-query puts the query on the first line, so coming back from the
    # episode list reopens the same search.
    while true; do
        header="^L mới · ^A anime · ^B khám phá · ^S yêu thích"$'\n'"^D tải về · ^O cài đặt · ^X xóa khỏi lịch sử"
        [[ "$(cat "$CACHE/update-check" 2>/dev/null)" == new ]] && header+=$'\n'"có bản mới: sudachi -u"
        new=$(awk -F'|' '$3 > $2 + 0' "$NEW_EPS" | wc -l)
        (( new > 0 )) && header+=$'\n'"$new phim yêu thích có tập mới (^S)"
        [[ -n "$NOTICE" ]] && header+=$'\n'"$NOTICE"
        printf '%s' "$header" > "$RUN/header"
        output=$("$search" "$query" 2>/dev/null | fzf "${FZF_OPTS[@]}" \
            --query="$query" --print-query --phony --prompt="> " \
            --header="$header" \
            --delimiter='|' --with-nth='{1}' \
            --bind "change:reload:sleep 0.2; '$search' {q} || true" \
            --bind "load:transform-header:cat '$RUN/header' '$RUN/notice' 2>/dev/null" \
            --expect=ctrl-l,ctrl-a,ctrl-b,ctrl-s,ctrl-d,ctrl-o,ctrl-x \
            --preview="'$PREVIEW' {}")
        rc=$?
        # 130 is Esc; 2 is an fzf error (no terminal), which would loop forever.
        (( rc > 1 )) && break
        query="${output%%$'\n'*}"
        output="${output#*$'\n'}"
        key="${output%%$'\n'*}"
        chon=""
        [[ "$output" == *$'\n'* ]] && chon="${output#*$'\n'}"
        case "$key" in
            ctrl-l) new_releases ;;
            ctrl-a) anime_mode ;;
            ctrl-b) kham_pha ;;
            ctrl-s) favorites ;;
            ctrl-d) view_downloads ;;
            ctrl-o) settings ;;
            ctrl-x)
                IFS='|' read -ra arr <<< "$chon"
                # Rows from before K20 are found by their URL (column 4).
                col=3
                [[ "${arr[4]:-}" == *://* ]] && col=4
                [[ -n "${arr[4]:-}" ]] && { rewrite_rows "$HIST" "$col" "${arr[4]}" || show_error "Không xóa được"; }
                ;;
            *) open_choice "$chon" ;;
        esac
    done
}
new_releases() { browse_catalog "Phim mới" kkphim_list danh-sach/phim-moi-cap-nhat-v3; }
anime_mode() { browse_catalog "Anime" kkphim_list "v1/api/danh-sach/hoat-hinh?country=nhat-ban"; }

# kham_pha -- every catalog of both sources. Esc in a list comes back here.
kham_pha() {
    local chon name fn path
    while true; do
        chon=$(printf '%s\n' "KKPhim · Phim bộ|kkphim_list|v1/api/danh-sach/phim-bo" \
            "KKPhim · Phim lẻ|kkphim_list|v1/api/danh-sach/phim-le" \
            "KKPhim · Hoạt hình|kkphim_list|v1/api/danh-sach/hoat-hinh" \
            "KKPhim · TV shows|kkphim_list|v1/api/danh-sach/tv-shows" \
            "NguonC · Phim mới|nguonc_list|films/phim-moi-cap-nhat" \
            "NguonC · Phim bộ|nguonc_list|films/danh-sach/phim-bo" \
            "NguonC · Phim lẻ|nguonc_list|films/danh-sach/phim-le" \
            "NguonC · Hoạt hình|nguonc_list|films/the-loai/hoat-hinh" \
            | fzf "${FZF_OPTS[@]}" --delimiter='|' --with-nth='{1}' --prompt="Khám phá > ") || return
        IFS='|' read -r name fn path <<< "$chon"
        browse_catalog "$name" "$fn" "$path"
    done
}
favorites() {
    local rows output key
    local -a arr
    # Loops so Esc in the episode list (or a ^X) comes back to this list.
    while true; do
        # The year column says how many episodes are new.
        rows=$(sort -t'|' -k1,1rn "$FAV" | awk -F'|' 'FILENAME == ARGV[1] { new[$1] = $3 - $2; next }
            $3 != "" { p = $3; sub(/:.*/, "", p); print $2 "|" (new[$3] > 0 ? new[$3] " tập mới" : "") "|" p "|" $3 "|" }' "$NEW_EPS" -)
        [[ -n "$rows" ]] || { show_error "Chưa có yêu thích"; break; }
        output=$(format_movie_items <<< "$rows" | fzf "${FZF_OPTS[@]}" --delimiter='|' --with-nth='{1}' \
            --prompt="Yêu thích > " --header="^X xóa" --expect=enter,ctrl-x --preview="'$PREVIEW' {}")
        [[ "$output" == *$'\n'* ]] || break
        key="${output%%$'\n'*}"
        IFS='|' read -ra arr <<< "${output#*$'\n'}"
        case "$key" in
            enter)  open_choice "${output#*$'\n'}" ;;
            ctrl-x) remove_favorite "${arr[4]}" || show_error "Không xóa được yêu thích" ;;
        esac
    done
}

select_player() {
    local mpv_mark="" vlc_mark="" menu="" chon
    [[ "$PLAYER_DEFAULT" == "mpv" ]] && mpv_mark=" (đang dùng)"
    [[ "$PLAYER_DEFAULT" == "vlc" ]] && vlc_mark=" (đang dùng)"
    command -v mpv &>/dev/null && menu+="mpv${mpv_mark}|mpv\n"
    command -v vlc &>/dev/null && menu+="vlc${vlc_mark}|vlc"
    [[ -z "$menu" ]] && { show_error "Không có trình phát"; return; }

    chon=$(echo -e "$menu" | fzf "${FZF_OPTS[@]}" \
        --delimiter='|' --with-nth='{1}' --prompt="Trình phát > ")
    [[ -z "$chon" ]] && return

    PLAYER_DEFAULT="${chon#*|}"
    NOTICE=""
    [[ "$PLAYER_DEFAULT" == vlc ]] && ! vlc_plays_hls && vlc_warning
    save_settings
}

clear_cache() {
    local count
    count=$(find "$CACHE" -maxdepth 1 -name '*.json' | wc -l)
    [[ -d "$CACHE/desc" ]] && count=$((count + $(find "$CACHE/desc" -type f | wc -l)))
    rm -f "$CACHE"/*.json
    rm -rf "$CACHE/desc" "$CACHE/playlists"
    rm -f "$CACHE/debug.log"
    # Older versions kept their cache (and ad-filter segments) under the config dir.
    rm -rf "$CONF/cache"

    # Finished or dead downloads leave the list together with their logs.
    local log
    [[ -s "$TASKS" ]] && while IFS='|' read -r _ _ log _; do
        [[ "$(download_state "$log")" == @(running|waiting) ]] || forget_download "$log"
    done < "$TASKS"
    echo -e "${C_G}Đã xóa ${count} file cache.${C_R}"
    sleep 1
}

select_version_pref() {
    local chon
    chon=$(printf '%s\n' "Hỏi mỗi lần" "Vietsub" "Lồng Tiếng" "Thuyết Minh" | fzf "${FZF_OPTS[@]}" \
        --prompt="Bản phát ưu tiên > " --header="tập có nhiều bản thì mở thẳng bản này") || return
    [[ "$chon" == "Hỏi mỗi lần" ]] && chon=""
    VERSION_PREF="$chon"
    save_settings
}

settings() {
    local chon
    chon=$(printf '%s\n' "Trình phát: $PLAYER_DEFAULT|player" \
        "Bản phát ưu tiên: ${VERSION_PREF:-Hỏi mỗi lần}|version" \
        "Tự phát tập kế: $([[ -n "$AUTO_NEXT" ]] && echo Bật || echo Tắt)|next" \
        "Mở thư mục tải về|folder" "Xóa cache|cache" \
        | fzf "${FZF_OPTS[@]}" --delimiter='|' --with-nth='{1}' --prompt="Cài đặt > ")
    [[ -z "$chon" ]] && return

    case "${chon#*|}" in
        player)        select_player ;;
        version)       select_version_pref ;;
        next)
            [[ -n "$AUTO_NEXT" ]] && AUTO_NEXT="" || AUTO_NEXT=1
            save_settings
            [[ -n "$AUTO_NEXT" && "$PLAYER_DEFAULT" == vlc ]] && show_error "Chỉ có tác dụng với mpv"
            ;;
        folder)        xdg-open "$DL" >/dev/null 2>&1 & ;;
        cache)         clear_cache ;;
    esac
}

# packaged_by <file> -- the package manager that installed it; 1 for a manual copy.
packaged_by() {
    if pacman -Qqo "$1"; then echo pacman >&3
    elif dpkg -S "$1"; then echo dpkg >&3
    elif rpm -qf "$1"; then echo rpm >&3
    else return 1
    fi
} 3>&1 >/dev/null 2>&1

# self_update <file> -- replace the installed script with the latest one on main.
# The new copy is written next to it and moved over it only once it downloaded
# whole and parses, so a failed update leaves the old one working.
self_update() {
    local self tmp pm
    self=$(readlink -f "$1")
    if [[ ! -f "$self" ]]; then
        echo "Sudachi đang chạy thẳng từ mạng, luôn là bản mới nhất."
        return 0
    fi
    # Root could overwrite it, and the next package update would undo or refuse that.
    if pm=$(packaged_by "$self"); then
        echo "$self do $pm quản lý: hãy cập nhật bằng trình quản lý gói của máy."
        return 1
    fi
    tmp=$(mktemp "$self.XXXXXX" 2>/dev/null) || { echo "Không ghi được vào $(dirname "$self")."; return 1; }
    if ! curl -fsSL -A "$UA" --connect-timeout 10 --max-time 60 -o "$tmp" "$SELF_URL" \
        || [[ "$(head -1 "$tmp")" != '#!/bin/bash' ]] || ! bash -n "$tmp"; then
        rm -f "$tmp"
        echo "Không tải được bản mới, bản đang dùng vẫn giữ nguyên."
        return 1
    fi
    echo ok > "$CACHE/update-check"
    if cmp -s "$tmp" "$self"; then
        rm -f "$tmp"
        echo "Đã là bản mới nhất."
        return 0
    fi
    chmod --reference="$self" "$tmp" && mv "$tmp" "$self" && echo "Đã cập nhật $self."
}

# check_update <file> -- at most once a day, in the background, write "new" or
# "ok" to $CACHE/update-check: whether main has another sudachi.sh. home reads it
# on its next start. Only checks; sudachi -u replaces the file.
check_update() {
    local self mark="$CACHE/update-check"
    self=$(readlink -f "$1")
    [[ -f "$self" ]] || return 0
    # A packaged copy never hints at -u, even when a manual one sharing the cache found "new".
    if [[ "$(cat "$mark" 2>/dev/null)" == new ]] && packaged_by "$self" >/dev/null; then
        echo ok > "$mark"
    fi
    [[ -z "$(find "$mark" -mmin -1440 2>/dev/null)" ]] || return 0
    # Marked before the fetch, so a failed one waits a day like a good one.
    touch "$mark"
    (
        packaged_by "$self" >/dev/null && exit
        latest=$(curl -fsSL -A "$UA" --connect-timeout 10 --max-time 30 "$SELF_URL" 2>/dev/null) || exit
        [[ "$latest" == "$(<"$self")" ]] && echo ok > "$mark" || echo new > "$mark"
    ) &
}

show_help() {
    echo "Sudachi: xem phim, anime phụ đề Việt trong terminal"
    echo ""
    echo "Cách dùng: sudachi [tùy chọn]"
    echo ""
    echo "Tùy chọn:"
    echo "  -s, --search [TỪ_KHÓA]    Tìm kiếm phim trực tiếp"
    echo "  -c, --continue            Xem tiếp tập phim đang xem dở gần nhất"
    echo "  -l, --latest              Mở danh sách Phim Mới"
    echo "  -a, --anime               Mở danh mục Anime"
    echo "  -d, --downloads           Xem tiến độ và danh sách tải phim"
    echo "  -u, --update              Cập nhật Sudachi lên bản mới nhất"
    echo "  -h, --help                Hiển thị trợ giúp này"
    echo ""
    echo "Màn hình chính: gõ để tìm, Enter mở. ^L phim mới, ^A anime, ^B khám phá,"
    echo "^S yêu thích, ^D tải về, ^O cài đặt, ^X xóa khỏi lịch sử, Esc thoát."
}

handle_cli_args() {
    [[ $# -eq 0 ]] && return 0

    case "$1" in
        -h|--help)
            show_help
            exit 0
            ;;
        -s|--search)
            shift
            home "$*"
            exit 0
            ;;
        -c|--continue)
            local title id url ep next
            IFS='|' read -r _ title id url ep < <(sort -rn "$HIST" | head -1)
            if [[ -n "$url" ]]; then
                # Rows from before K20 have no id: only their link can be played.
                if [[ "$id" == *:* ]]; then
                    title="${title% - *}"
                    next=$(next_episode "$id" "$ep")
                    [[ -n "$next" ]] && { ep="${next%%|*}"; url="${next#*|}"; }
                    printf "${C_G}▶ Tiếp tục xem: %s${C_R}\n" "$(episode_title "$title" "$ep")"
                    play_episode "$id" "$title" "$ep" "$url"
                else
                    printf "${C_G}▶ Tiếp tục xem: %s${C_R}\n" "$title"
                    play_video "$url" "$title"
                fi
                exit 0
            fi
            echo -e "${C_Y}Chưa có lịch sử xem phim nào.${C_R}"
            exit 1
            ;;
        -l|--latest)
            new_releases
            exit 0
            ;;
        -a|--anime)
            anime_mode
            exit 0
            ;;
        -d|--downloads)
            view_downloads
            exit 0
            ;;
        *)
            echo -e "${C_Y}Tùy chọn không hợp lệ: $1${C_R}"
            echo "Chạy 'sudachi --help' để xem danh sách tùy chọn."
            exit 1
            ;;
    esac
}


load_settings
# Help and update must work on a machine without fzf or a player.
case "${1:-}" in
    -h|--help)   show_help; exit 0 ;;
    -u|--update) self_update "${BASH_SOURCE[0]}"; exit ;;
esac
check_dependencies
check_player
check_update "${BASH_SOURCE[0]}"
check_favorites
# An empty list runs no preview, so the last kitty poster would stay on screen.
[[ "$TERM" == *kitty* || -n "${KITTY_WINDOW_ID:-}${GHOSTTY_RESOURCES_DIR:-}" ]] \
    && FZF_OPTS+=("--bind=zero:execute-silent(printf '\033_Ga=d,d=A\033\\\\' > /dev/tty)")
# One preview script for every list.
PREVIEW=$(create_preview_script) || { show_error "Không tạo được preview"; exit 1; }
handle_cli_args "$@"

home
