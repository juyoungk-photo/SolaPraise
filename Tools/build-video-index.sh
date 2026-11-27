#!/bin/bash
#
#  build-video-index.sh — the catalog's videos: the song videos of the
#  app's worship channels (WorshipChannelList.swift), read once here so no
#  device has to, and put into Resources/song-catalog.json
#  (VideoIndex.swift reads them there).
#
#    1. the channel list, printed from the app's own
#       (Tools/print-worship-channels.swift);
#    2. their new uploads (collect-album-tracks.swift --uploads-only: down
#       to the newest already read, quota-capped) — unless --no-network;
#    3. the uploads read to songs by the app's own code
#       (Tools/build-video-index.swift), kept where the song catalog knows
#       the song or two channels sing it — so build the catalog first —
#       and written to the kept data: catalog/videos.json;
#    4. the catalog's builder puts them into the catalog as it stands
#       (build-song-catalog.py videos): the list, and under each song its
#       own. No song is added or joined by a video, and no id changes;
#    5. the catalog read back as the app will read it (--verify).
#
#  Run it again whenever the catalog is built or the reading of a title
#  changes (SongSearchSuggestions, PlanSongTitle, SongIndex, FeedFilter):
#  --no-network is a minute. A catalog build by itself keeps the videos
#  last read (step 4 is part of it), so it is never without them — but a
#  song new to it has none until this runs.
#
#  A channel new to the list is read as far back as --upload-pages goes on
#  its first run (50 uploads a page, 2 units a page with their lengths):
#  give it enough to reach the channel's first upload, since later runs
#  stop at what was read.
#
#  The catalog is gitignored, and the uploads and the videos read from
#  them are kept outside the repository (catalog/uploads-all.jsonl with its
#  own state, catalog/videos.json): they are made from the channels' own
#  listings. Not catalog/uploads.jsonl, which the builder reads as
#  mentions of songs — every upload of every channel there joined songs by
#  their second titles that are not one song (audit, 2026-11-25). Here a
#  video is attached to a song and never a reason two are one.
#
#  Usage (from the repository root):
#      Tools/build-video-index.sh                      # new uploads, then the videos
#      Tools/build-video-index.sh --no-network         # the videos from what was read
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
    Sources/Feed/WorshipChannelList.swift Tools/build-video-index.swift
"$WORK/build-video-index" "$DATA/catalog/uploads-all.jsonl" "$DATA/catalog/worship-channels.tsv" \
    Resources/song-catalog.json "$DATA/catalog/videos.json"
python3 -I Tools/build-song-catalog.py videos "$DATA/catalog/sources.json" Resources/song-catalog.json > "$WORK/attached.json" \
    || { cat "$WORK/attached.json"; exit 2; }
"$WORK/build-video-index" --verify Resources/song-catalog.json "$DATA/catalog/videos.json"
# The file the videos were in before they were the catalog's: the app
# bundles all of Resources, and would carry it for nothing.
rm -f Resources/video-index.json
