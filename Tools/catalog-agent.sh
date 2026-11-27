#!/bin/bash
#
#  catalog-agent.sh — one run of the weekly catalog agent: the song catalog
#  grows from what the channels and the chart sources published, the chart
#  archive follows it, and a report says what changed and what to buy.
#  Run by a scheduled task on this Mac (Saturdays 06:00); by hand too.
#
#    1. the channels' albums and new uploads (collect-album-tracks.swift,
#       incremental, quota-capped) — when its state file says it can;
#    2. the hymnal and translations again, once a month (--refacts);
#    3. the chart sources' new posts and their answer keys — the kept
#       data's own hook (catalog/tools/agent-charts.sh: it names the
#       sources, so it lives outside the repository);
#    4. the catalog built (ids stay: catalog/ids.json), and then its
#       videos — the worship channels' new uploads read to songs against
#       it and put into it (Tools/build-video-index.sh);
#    5. the archive written again where something changed
#       (catalog/tools/make-personal-copies.py);
#    6. Tools/run-checks.sh;
#    7. the report (Tools/catalog-report.py) → catalog/reports/<date-time>.md.
#
#  One run at a time (a lock in catalog/); every step's failure is named in
#  the report and makes the run exit 1.
#
#  Nothing here commits, pushes or writes to a team sheet. Everything it
#  writes is outside the repository but the gitignored catalog.
#
#  Usage (from the repository root):
#      Tools/catalog-agent.sh              # the whole run
#      Tools/catalog-agent.sh --no-network # build, archive and report only
#
#  Env: SOLAPRAISE_TESTDATA, MAX_UNITS (YouTube, default 1000),
#  VIDEO_INDEX_UNITS (YouTube, the videos' own cap, default 600),
#  DRAFT_LIMIT (Claude drafts a run, default 20).
#

set -u -o pipefail
cd "$(dirname "$0")/.."
# python.org Python has no certificates of its own: the system's.
export SSL_CERT_FILE="${SSL_CERT_FILE:-/etc/ssl/cert.pem}"
DATA="${SOLAPRAISE_TESTDATA:-$HOME/Documents/Project/SolaPraise-testdata}"
CONFIG="$DATA/catalog/sources.json"
REPORTS="$DATA/catalog/reports"
# One name for everything this run writes: a second run the same day
# writes beside the first, never over it.
STAMP=$(date +%F-%H%M)
LOG="$REPORTS/agent-$STAMP.log"
NETWORK=1
for arg in "$@"; do
    case "$arg" in
        --no-network) NETWORK=0 ;;
        *) echo "unknown option $arg"; exit 2 ;;
    esac
done
mkdir -p "$REPORTS"
# One run at a time: two would share the chart lists (song groups are what
# sealing is by), catalog/ids.json and the archive's work folder.
LOCK="$DATA/catalog/.agent-lock"
if ! mkdir "$LOCK" 2>/dev/null; then
    holder=$(cat "$LOCK/pid" 2>/dev/null)
    if [ -n "$holder" ] && kill -0 "$holder" 2>/dev/null; then
        echo "another catalog agent is running (pid $holder)"; exit 75
    fi
    echo "taking over a lock left by pid ${holder:-?}, which is gone"
    rm -rf "$LOCK"; mkdir "$LOCK" || exit 75
fi
echo $$ > "$LOCK/pid"
trap 'rm -rf "$LOCK"' EXIT
exec > >(tee -a "$LOG") 2>&1
echo "catalog agent $(date)"
[ -f "$CONFIG" ] || { echo "no config at $CONFIG"; exit 2; }
export STAMP

PREVIOUS="$REPORTS/.catalog-before-$STAMP.json"
cp Resources/song-catalog.json "$PREVIOUS" 2>/dev/null || echo '{"songs":[]}' > "$PREVIOUS"
failures=()

if [ "$NETWORK" = 1 ]; then
    # 1. Albums and uploads — incremental only: a full read costs ~630 units.
    if grep -q -- "--state" Tools/collect-album-tracks.swift && [ -s "$DATA/catalog/channels.tsv" ]; then
        echo "== albums and uploads"
        WORK="${TMPDIR:-/tmp}/catalog-agent"; mkdir -p "$WORK"
        if swiftc -O -o "$WORK/collect-albums" Sources/Feed/SongSearchSuggestions.swift \
                Sources/Feed/PlanSongTitle.swift Tools/collect-album-tracks.swift; then
            # In place with --out (never `>`: the shell would empty --previous
            # first); exit 3 is the unit cap reached with nothing to carry over.
            "$WORK/collect-albums" "$DATA/catalog/channels.tsv" --previous "$DATA/catalog/albums.jsonl" \
                --out "$DATA/catalog/albums.jsonl" --state "$DATA/catalog/albums-state.json" \
                --uploads "$DATA/catalog/uploads.jsonl" --max-units "${MAX_UNITS:-1000}" \
                || failures+=("albums (exit $?)")
        else
            failures+=("albums: does not build")
        fi
    else
        echo "== albums: skipped (the collector has no incremental mode yet, or no channels.tsv)"
    fi

    # 2. Hymnal and translations, monthly.
    if [ -n "$(find "$DATA/catalog/hymnal.jsonl" -mtime +30 2>/dev/null)" ]; then
        echo "== hymnal and translations (monthly)"
        for kind in hymnal translations; do
            python3 -I Tools/collect-song-facts.py "$CONFIG" "$kind" || failures+=("$kind")
        done
    fi

    # The scripture index: a chapter an earlier sweep failed to get (one
    # timeout keeps the whole index unused) is asked again — seconds when
    # none is; a sweep never started is left to be started by hand (hours).
    python3 -I Tools/collect-song-facts.py "$CONFIG" scripture --resume-only || failures+=("scripture index")

    # 3. Chart sources: the kept data's own hook.
    if [ -x "$DATA/catalog/tools/agent-charts.sh" ]; then
        echo "== chart sources"
        REPORT_DIR="$REPORTS" DRAFT_LIMIT="${DRAFT_LIMIT:-20}" "$DATA/catalog/tools/agent-charts.sh" \
            || failures+=("charts")
    fi
fi

# Claude's judgement of which passages a song is built on: last run's
# batch collected before the build, this run's new songs sent after it
# (a batch takes up to an hour, at half price).
JUDGE_PYTHON="$DATA/ml/.venv-claude/bin/python"
if [ "$NETWORK" = 1 ] && [ -x "$JUDGE_PYTHON" ]; then
    echo "== scripture judgements: collect"
    "$JUDGE_PYTHON" -I Tools/judge-song-scripture.py collect || failures+=("scripture collect")
fi

# 4. The catalog — its passage rules checked first (they fail quietly).
echo "== catalog"
python3 -I Tools/build-song-catalog.py check-bible || failures+=("bible check")
python3 -I Tools/build-song-catalog.py check-releases || failures+=("releases check")
python3 -I Tools/build-song-catalog.py check-joins || failures+=("joins check")
python3 -I Tools/build-song-catalog.py check-videos || failures+=("videos check")
python3 -I Tools/build-song-catalog.py build "$CONFIG" Resources/song-catalog.json || failures+=("catalog build")

# 4b. The catalog's videos: every worship channel's new uploads
# (a unit or two a channel — the channels are the app's own list, more than
# the ones read for albums), read to songs against the catalog just built.
echo "== videos"
if [ "$NETWORK" = 1 ]; then
    MAX_UNITS="${VIDEO_INDEX_UNITS:-600}" Tools/build-video-index.sh || failures+=("videos (exit $?)")
else
    Tools/build-video-index.sh --no-network || failures+=("videos (exit $?)")
fi

if [ "$NETWORK" = 1 ] && [ -x "$JUDGE_PYTHON" ]; then
    echo "== scripture judgements: new songs"
    "$JUDGE_PYTHON" -I Tools/judge-song-scripture.py submit || failures+=("scripture submit")
    # Close titles across songbooks the build could not settle: judged now,
    # joined by next run's build.
    echo "== same-song judgements"
    "$JUDGE_PYTHON" -I Tools/judge-same-songs.py || failures+=("same-song judgements")
fi

# 5. The archive.
if [ -f "$DATA/catalog/tools/make-personal-copies.py" ]; then
    echo "== archive"
    python3 -I "$DATA/catalog/tools/make-personal-copies.py" || failures+=("archive")
fi

# 6. Checks, before the report so it can say how they went.
echo "== checks"
Tools/run-checks.sh > "$REPORTS/checks-$STAMP.log" 2>&1 || failures+=("checks")
tail -3 "$REPORTS/checks-$STAMP.log"

# 7. The report.
ARCHIVE_INDEX="${CHART_ARCHIVE:-$HOME/Library/Mobile Documents/com~apple~CloudDocs/찬양 악보}/archive-index.json"
python3 -I Tools/catalog-report.py "$PREVIOUS" Resources/song-catalog.json "$ARCHIVE_INDEX" \
    "$REPORTS" "${failures[*]:-}" > "$REPORTS/$STAMP.md.part" \
    && mv "$REPORTS/$STAMP.md.part" "$REPORTS/$STAMP.md" || failures+=("report")
rm -f "$PREVIOUS"

echo "report: $REPORTS/$STAMP.md"
if [ ${#failures[@]} -gt 0 ]; then
    echo "steps that failed: ${failures[*]}"
    exit 1
fi
