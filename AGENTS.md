# Sudachi — AGENTS.md

## What this is

A single Bash script (`sudachi.sh`) — Vietnamese-subtitled movie/TV/anime player using `fzf` (UI) and `mpv`/`vlc` (playback). Content comes from the KKPhim and NguonC APIs.

## Running

```bash
bash sudachi.sh [options]
```

CLI options:
- `-s, --search [KEYWORD]` — open the home screen with this query
- `-c, --continue` — play the latest history entry again if it was left unfinished (or is the
  last episode), else the one after it; recorded like a play from the list
- `-l, --latest` — open new releases
- `-a, --anime` — open anime mode (KKPhim Japanese animation)
- `-d, --downloads` — view downloads progress
- `-u, --update` — `self_update`: download main's `sudachi.sh` next to the running file and
  move it over only when it downloaded whole, starts with `#!/bin/bash` and passes `bash -n`
  (runs before `check_dependencies`, like `-h`; under `bash -c "$(curl …)"` there is no file).
  `check_update` compares main's file with the running one at most once a day, in the
  background, and writes `new`/`ok` to `$CACHE/update-check`; home adds "có bản mới:
  sudachi -u" to its header on the next start. It never replaces the file itself.
  A file that pacman, dpkg or rpm owns (`packaged_by`) gets neither: `-u` refuses, also as root, and
  there is no hint.
- `-h, --help` — show CLI help

No build step. Validate: `bash -n sudachi.sh`, `shellcheck -S warning sudachi.sh tests/run_tests.sh`, `bash tests/run_tests.sh`.

## Dependencies

Linux only (GNU `stat -c`, `md5sum`, `sort -V`), bash >= 4.3, fzf >= 0.60 (`--with-nth='{1}'` templates; `check_dependencies` refuses older fzf and adds
`--wrap=word` on fzf >= 0.68, `--wrap` below, so long titles wrap instead of ending in "…";
the preview window uses `noinfo` so its scroll counter does not cover the title).

| Required | Purpose |
|----------|---------|
| `fzf` | TUI menus |
| `jq` | JSON parsing |
| `curl` | API calls |
| `mpv` or `vlc` | Video playback; on Arch/CachyOS VLC also needs `vlc-plugin-dvb` (TS demuxer) and `vlc-plugin-ffmpeg` (decoder): `vlc_plays_hls` checks `vlc --list`, `check_player` falls back to mpv and says so in home's header (`NOTICE`), or warns when there is no mpv |

| Optional | Purpose |
|----------|---------|
| `chafa` (+ `magick`) | Terminal poster preview |
| `yt-dlp` | Downloads (`-N 8` concurrent HLS fragments) |
| `notify-send` | Desktop notifications |
| `flock` | Locks the logs while `rewrite_rows` replaces them (two windows) |
| `python3` | Local proxy for NguonC only (stdlib; see below) |

## Sources: KKPhim and NguonC APIs

KKPhim (`https://phimapi.com`, `API_KKPHIM`) and NguonC (`https://phim.nguonc.com/api`,
`API_NGUONC`) are asked directly. Titles are `kkphim:<slug>` / `nguonc:<slug>`, episodes add
`:<episode slug>`. Per source: `<src>_list <api path> <page>` (list rows), `<src>_meta <slug>`
(`{name, year, description, runtime, poster, country, genres, videos: [{id, title}]}`) and
`<src>_streams <slug> [ep]` (one line per version: `label<TAB>playlist[<TAB>header]...`;
KKPhim's reads the answer `meta` cached, and a failed rebuild drops it so the next try asks again);
`meta <id>` and `streams <id>` dispatch on the prefix. A title id without an episode plays the
first episode. Anime is `v1/api/danh-sach/hoat-hinh?country=nhat-ban`. Paging: past the last
page KKPhim answers page 1 again (`kkphim_list` checks `currentPage`), NguonC answers 422.
A NguonC stream is the playlist its embed page hands out (`embed.php` POST "bootstrap", valid
~3 minutes, never cached); it needs the embed's Origin/Referer and a non-curl User-Agent,
which `nguonc_streams` puts in the header columns for `nguonc_proxy_start`.

Until December 2026 Sudachi read both through the K20 Stremio addons, and rows saved then name
titles `series/kkphim:x` and episodes `https://sc.k-20.xyz/stream/series/kkphim:x:tap-1.json`
(or `sudachi://local/...`). Startup rewrites such rows in history, favorites and progress to
the plain ids once (a `sed -i` guarded by a grep). Other K20 ids (VSMov, AnimeVietsub, ...)
fail in `meta`/`streams`.

Search queries both in parallel (KKPhim `limit=64`, its most; NguonC pages 1-3, 10 titles
each); once one has rows the other gets two more seconds, and a later answer only fills the
cache (home's header says who is missing). Then `group_results` merges one title found on both into one
row (same year + any `" / "` part of the name, lowercased, without
`(Vietsub)`/`(Lồng Tiếng)`/`(Thuyết Minh)` and punctuation; else, across sources only, same
year + season ("Phần N", "Season N", "2nd Season") + any part of the original name). `open_choice` asks for the
provider when a row has several.

Every request sends `-A Sudachi` (`UA`); NguonC's player refuses curl's default.
KKPhim's CDN playlists carry ads. `stream_url` rebuilds KKPhim
playlists (`kkphim_playlist`): it keeps segments in the playlist's own directory plus `convertv*/`, drops everything else
(standalone ads such as `/v9/<hash>/segment_*.ts`) with their tags, absolutizes URIs and
writes `$CACHE/playlists/kkphim-<md5>.m3u8`. Any failure falls back to the CDN playlist, ads included, as do
a rebuild that drops more seconds than it keeps (the CDN moved the movie elsewhere) and an
encrypted playlist (`#EXT-X-KEY` other than `METHOD=NONE`: dropping segments breaks the IVs;
every playlist sampled in December 2026 said NONE).
convertv clips restart their timestamps, so in a plain playlist mpv's clock reads 0:0x
inside them and a relative seek there lands near the start of the episode. Hence
`kkphim_playlist` also writes `kkphim-<md5>.edl` (mpv's timeline file): one part playlist
per run between `#EXT-X-DISCONTINUITY` tags, each with its EXTINF length, relative ASCII
names (resolved next to the EDL, so the `%bytes%` prefix is exact). mpv plays the EDL
(continuous clock; seeks inside and across convertv verified; opening takes a few seconds
more because mpv opens every part), with `--demuxer-lavf-format=hls` and a widened
`protocol_whitelist` (ffmpeg's file default refuses https segments). Do NOT use
`--demuxer-lavf-linearize-timestamps` instead: it fixes seeks inside convertv but breaks
absolute seeks (3:20 lands at 6:42). VLC plays the `.m3u8` (no EDL support; seeking inside
convertv can misbehave there); yt-dlp gets `file://` + `--enable-file-urls`.
NguonC's CDN answers 403 to HTTP/1.1 (all that ffmpeg/mpv and yt-dlp
speak) and its segments are TS named `.png`, which ffmpeg >= 7 refuses
(`allowed_segment_extensions`). `stream_url` therefore starts `nguonc_proxy_start` for
`nguonc:*`: an embedded stdlib Python server on 127.0.0.1 (random port) that fetches with
curl (HTTP/2) using the embed headers, rewrites playlists to `/p.m3u8?u=…&f=.m3u8` and `/s.ts?u=…&f=.ts` (ffmpeg reads the
format from the URL's end, query included: `?u=…seg.png` was taken for an image), and
only serves URLs it wrote itself (no open proxy). mpv keys its saved positions by path, so
`stream_url` plays a copy of the proxy's playlist, `$CACHE/playlists/nguonc-<md5 of the episode
id>.m3u8` (with the KKPhim options for local playlists). play_video stops it after the player; a
download owns it (the parent calls `nguonc_proxy_release`) and stops it after yt-dlp; it ignores
SIGHUP like downloads, and exits by itself when the last process holding its stdin pipe
(`NGUONC_PROXY_FD`, inherited by the download) is gone, SIGKILL included. Without python3 NguonC shows an error.
Every API request goes through `fetch` (`--retry 2`: timeouts and 5xx only; preview and search pass `--retry 0`); lists and meta go
through `get` (fails with curl's exit code, which the list functions pass on), which caches them for an hour.
All sources are third-party and can disappear.

Data flow:
- List rows: `name|year|provider|id|poster|original name`; in search rows `group_results`
  puts the alternatives `id~name^id~name` in the last field. `format_movie_items` prepends the display column.
- `watch_episode` turns `meta`'s `videos` into `title|<episode id>`; a movie without videos
  uses the title id. Episode ids are what history stores.
- `resolve_stream` reads `streams` (several versions: the first whose label holds
  `VERSION_PREF`, case-insensitively, else fzf; `NO_ASK=1` takes the first) and sets
  `STREAM_URL` and `STREAM_HEADERS`. mpv gets the headers via
  `--http-header-fields-append` (one header verbatim — UA values contain commas), VLC via
  `--http-referrer`/`--http-user-agent`, yt-dlp via `--add-header`. `stream_url` plays
  `.m3u8` links from pre-K20 history rows as they are and refuses other old links (player pages).

## Key bindings (episode picker)

- `Enter` → play (blocks until the player exits; Ctrl+C quits the player, not Sudachi)
- `Tab` → download; `Ctrl+Space` marks several episodes (`--multi`), then Tab queues them:
  `download_episode url title [url title]...` resolves the first link in the foreground (it may
  ask for a version) and the rest only when their turn comes in one background subshell
  (NguonC links expire); `download_one` runs yt-dlp per episode, so episodes download one
  after another; all are in `tasks.log` from the start ("đang chờ"; removing one there takes it
  off the queue), and a later link that fails gets rc 1.
  `claim_file` gives each content (episode id + version) its own file, so nothing resumes or overwrites
  another's: the plain `download_file` name while it is free, else with `_(version)` (same episode),
  `_(episode slug)` (same title), `_(year)`, or 8 hex digits. `$DL/.sudachi-files` keeps
  `file|episode id|version|proc_id of the shell downloading it`; `note_files` fills in
  older files from `tasks.log` rows and their logs, and a file with no known owner is never touched. An episode another shell
  is downloading is refused, or dropped from the queue when its turn comes.
  A full disk ("No space left on device" in the log) also leaves parts that must not be resumed.
  yt-dlp exits 0 after "Skipping fragment": `download_one` records rc 1, and `settle_hole` renames
  the film to `..._thiếu_đoạn.mp4` and drops the parts (yt-dlp would resume behind the hole). A killed
  run is settled by the next download of that file, or when its row is removed. Do NOT use `--abort-on-unavailable-fragments`: with `-N` a worker closes
  the file while another fragment is written, and resuming loses it (seen with yt-dlp 2026.12.12)
- `Ctrl+F` → favorite
- `Esc` → back to the list it was opened from (home keeps its query via `--print-query`,
  paginated lists keep their page, Yêu thích reloads); Esc there goes one level up, and Esc on
  the home screen quits
- The episode list opens with the cursor on the episode left unfinished, else on the one after
  the last in `progress.log` (`--bind load:pos(N)`); the header says `đang xem dở: <ep> (N%)`,
  `tiếp: <ep>` or `đã xem hết, tập cuối`. `read_play_result` takes this from mpv's output
  (`--term-status-msg` percent, `Exiting... (End of file)` or `(Quit)`); from 90% on an episode
  counts as watched. mpv also says "End of file" when the network drops (it skips the segments it
  cannot get), so an end before 90% with "Failed to open segment" in its log is unfinished and stops
  Tự phát tập kế; without it the user seeked past the end: watched. VLC tells nothing: always watched

## Screens

Plain fzf, full screen, `--layout=reverse`, no borders, labels or icons; the only colors are
dim secondary text and fzf's own highlights. fzf >= 0.66 gets `--gutter= ` (else a `▌` column).
- Home (`home`, also `-s`): one `--phony` list fed by the search script. Under two letters it
  prints the history (one row per title, newest first, "Tập N · N phút/giờ/ngày trước"; pre-K20
  rows have no id, their playlist URL stands in and plays directly), from two letters
  on the search results. The script writes failures ("không kết nối được NguonC") to
  `$RUN/notice`, which the `load` event appends to the header. Enter opens (`open_choice`); `--expect` keys open the rest:
  ^L `new_releases` (also `-l`), ^A `anime_mode` (also `-a`), ^B `kham_pha` (the KKPhim and
  NguonC catalogs, `browse_catalog`, ←/→ pages), ^S `favorites` (rows go through
  `format_movie_items`, so the preview works; "N tập mới" stands in the year column; ^X removes), ^D `view_downloads` (also `-d`),
  ^O `settings`, ^X removes a history row (`rewrite_rows`). Esc (130) or an fzf error (2, no terminal) quits.
- Cài đặt: Trình phát, Bản phát ưu tiên (`select_version_pref`), Tự phát tập kế (`AUTO_NEXT`, off by
  default: `play_episode` goes on while mpv reaches the end of the file, keeping the version), Mở
  thư mục tải về, Xóa cache.
- Tải về: Enter plays a finished file, ^R downloads again (same version, so yt-dlp continues from
  its parts), ^X cancels a running download (SIGTERM, rc 143) and forgets any other (a waiting one is
  skipped); files stay.
- Preview: title, poster (chafa; text blocks inside tmux/screen, which swallow images), one line "year · providers · country · runtime", genres dim,
  then the synopsis with HTML tags and common entities removed.
- No list shows row numbers; hidden columns carry what a choice needs (e.g. the stream
  playlist and headers after the label in `resolve_stream`).

## Runtime config

`~/.config/sudachi/`:
- `config` — `PLAYER_DEFAULT` (mpv/vlc), `VERSION_PREF` (Vietsub / Lồng Tiếng / Thuyết Minh,
  written only when set), `AUTO_NEXT=1`. Keys from older versions (`K20_URL`, ...) are ignored.
- `history.log` (`timestamp|title|id|episode id|ep`), `favorites.log` (`timestamp|title|id`;
  older rows carry two empty columns and `k20`, which nothing reads), `progress.log` (`id|ep`, plus `|percent` when left unfinished) — pipe-delimited; `sanitize_field` cleans display fields.
- `new-episodes.log` (`id|episodes when last opened|episodes at the last check`), favorites only:
  `check_favorites` counts them at most once a day in the background, opening the episode list
  (`mark_seen`) clears it, and home's header says how many titles have new ones.

`${XDG_CACHE_HOME:-~/.cache}/sudachi/`: `get` JSON per URL md5 (one hour; startup deletes
older ones; `{"status":false}` and `{"error":…}` answers are never cached), `desc/` posters
and `playlists/` (deleted at startup after 30 days unused), `downloads/`
(`tasks.log` rows `title|file|log|episode id`, older ones end at the log; the log's first line names the version,
`<log>.rc` holds the exit status, `<log>.pid` yt-dlp's pid and start time, or those of the queue's
shell plus `queue` while the episode waits; `download_state` reads them; yt-dlp ignores SIGHUP so
closing the terminal keeps it running). Xóa cache empties it,
drops finished/dead downloads with their logs, and removes the old
`~/.config/sudachi/cache` of earlier versions.

## Architecture notes

- **No `set -euo pipefail`**; `trap cleanup EXIT` removes `$RUN`, INT/TERM exit 130.
- **FZF_OPTS** global array — all fzf calls reuse it.
- **Temp scripts**: `create_preview_script` / `create_search_script` write standalone scripts
  under `$RUN` (`$CACHE/run/<pid>`; startup removes those of dead processes) with values baked in at creation time; helpers are embedded with
  `declare -f` (`get`, `kkphim_list`, `meta`, ...) and must stay self-contained.
- **All UI text is Vietnamese**; English only in code comments.
- **Single branch (`main`)**, single contributor. Tests: `bash tests/run_tests.sh` (77 cases,
  stubs via `fake_bin`). CI runs `bash -n`, `shellcheck -S warning` (both files) and the suite.
