#!/bin/bash
#
#  build-video-index.sh — make Resources/video-index.json, the video index
#  the app bundles when it is there (VideoIndex.swift): the song videos of
#  the app's worship channels (WorshipChannelList.swift), read once here so
#  no device has to.
#
#    1. the channel list, printed from the app's own
#       (Tools/print-worship-channels.swift);
#    2. their new uploads (collect-album-tracks.swift --uploads-only: down
#       to the newest already read, quota-capped) — unless --no-network;
#    3. the index (Tools/build-video-index.swift): the uploads read to
#       songs by the app's own code, and kept where the song catalog knows
#       the song or two channels sing it — so build the catalog first.
#
#  A channel new to the list is read as far back as --upload-pages goes on
#  its first run (50 uploads a page, 2 units a page with their lengths):
#  give it enough to reach the channel's first upload, since later runs
#  stop at what was read.
#
#  The index is gitignored, and the uploads are kept outside the repository
#  (catalog/uploads-all.jsonl, with its own state): they are made from the
#  channels' own listings. Not catalog/uploads.jsonl, which the catalog
#  builder reads into the catalog — every upload of every channel there
#  joined songs by their second titles that are not one song (audit,
#  2026-11-25), so the two are kept apart until the builder can take them.
#
#  Usage (from the repository root):
#      Tools/build-video-index.sh                      # new uploads, then the index
#      Tools/build-video-index.sh --no-network         # the index from what was read
#      UPLOAD_PAGES=100 Tools/build-video-index.sh     # a new channel's whole history
#
#  Env: SOLAPRAISE_TESTDATA, MAX_UNITS (YouTube, default 600),
#  UPLOAD_PAGES (default 4).
#

set -eu
cd "$(dirname "$0")/.."
DATA="${SOLAPRAISE_TESTDATA:-$HOME/Documents/Project/SolaPraise-testdata}"
WORK="${TMPDIR:-/tmp}/video-index"
mkdir -p "$WORK"
[ -d "$DATA/catalog" ] || { echo "no kept data at $DATA/catalog"; exit 2; }

network=1
for arg in "$@"; do
    case "$arg" in
        --no-network) network=0 ;;
        *) echo "unknown option $arg"; exit 2 ;;
    esac
done

swiftc -O -o "$WORK/worship-channels" Sources/Feed/WorshipChannelList.swift Tools/print-worship-channels.swift
"$WORK/worship-channels" > "$DATA/catalog/worship-channels.tsv"

if [ "$network" = 1 ]; then
    swiftc -O -o "$WORK/collect-albums" Sources/Feed/SongSearchSuggestions.swift \
        Sources/Feed/PlanSongTitle.swift Tools/collect-album-tracks.swift
    "$WORK/collect-albums" "$DATA/catalog/worship-channels.tsv" --uploads-only \
        --state "$DATA/catalog/uploads-all-state.json" --uploads "$DATA/catalog/uploads-all.jsonl" \
        --max-units "${MAX_UNITS:-600}" --upload-pages "${UPLOAD_PAGES:-4}"
fi

[ -s Resources/song-catalog.json ] || { echo "no Resources/song-catalog.json: build the catalog first"; exit 2; }
swiftc -O -o "$WORK/build-video-index" \
    Sources/Feed/SongSearchSuggestions.swift Sources/Feed/PlanSongTitle.swift \
    Sources/Feed/SongKey.swift Sources/Feed/SongNote.swift \
    Sources/Feed/SongThemes.swift Sources/Feed/SongIndex.swift Sources/Feed/SongQuery.swift \
    Sources/Feed/SongFlowMap.swift Sources/Feed/PassageThemes.swift \
    Sources/Chords/WorshipSetParser.swift Sources/Player/FeedFilter.swift \
    Sources/Bible/ScriptureReference.swift Sources/Feed/SongCatalog.swift \
    Sources/Feed/SongScripture.swift Sources/Feed/VideoIndex.swift \
    Tools/build-video-index.swift
"$WORK/build-video-index" "$DATA/catalog/uploads-all.jsonl" "$DATA/catalog/worship-channels.tsv" \
    Resources/song-catalog.json Resources/video-index.json
