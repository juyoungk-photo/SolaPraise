#!/bin/bash
#
#  build-song-catalog.sh — make Resources/song-catalog.json, the song
#  catalog the app bundles when it is there (SongCatalog.swift).
#
#  It reads what is kept outside the repository, beside the pages collected
#  for the chord reader: a config naming the sources, their lists and
#  pages, and what was read once and kept — the text at the head of each
#  page (Vision), the worship channels' albums (the YouTube API), and the
#  facts of the hymnal and of a publisher's translated songs
#  (collect-song-facts.py, one page every few seconds). Each is read
#  again only when asked, since each costs minutes or quota.
#
#  Last, the channels' videos are read to the catalog's songs and put into
#  it (Tools/build-video-index.sh --no-network: the uploads already read;
#  run that script by itself for the channels' new ones).
#
#  The catalog it writes is gitignored. Nothing it reads or writes may be
#  committed: the repository is public, and these name songs, songbooks
#  and blogs.
#
#  Usage (from the repository root):
#      Tools/build-song-catalog.sh                 # build from what was read
#      Tools/build-song-catalog.sh --reread-pages  # OCR the page heads again
#      Tools/build-song-catalog.sh --recollect     # read the channels' albums again
#      Tools/build-song-catalog.sh --refacts       # read the hymnal and the translations again
#
#  SOLAPRAISE_TESTDATA points at the kept data (default
#  ~/Documents/Project/SolaPraise-testdata); its catalog/sources.json is
#  the config, catalog/channels.tsv the channels (id, title).
#

set -eu
cd "$(dirname "$0")/.."
DATA="${SOLAPRAISE_TESTDATA:-$HOME/Documents/Project/SolaPraise-testdata}"
CONFIG="$DATA/catalog/sources.json"
WORK="${TMPDIR:-/tmp}/song-catalog"
mkdir -p "$WORK"
[ -f "$CONFIG" ] || { echo "no config at $CONFIG"; exit 2; }

reread=0; recollect=0; refacts=0
for arg in "$@"; do
    case "$arg" in
        --reread-pages) reread=1 ;;
        --recollect) recollect=1 ;;
        --refacts) refacts=1 ;;
        *) echo "unknown option $arg"; exit 2 ;;
    esac
done

if [ "$reread" = 1 ] || [ ! -s "$DATA/catalog/heads.jsonl" ]; then
    echo "reading page heads…"
    python3 -I Tools/build-song-catalog.py pages "$CONFIG" > "$WORK/pages.tsv"
    swiftc -O -o "$WORK/catalog-heads" Tools/catalog-page-heads.swift
    "$WORK/catalog-heads" "$WORK/pages.tsv" > "$DATA/catalog/heads.jsonl"
fi

if [ "$recollect" = 1 ] || [ ! -s "$DATA/catalog/albums.jsonl" ]; then
    if [ -s "$DATA/catalog/channels.tsv" ]; then
        echo "collecting the channels' albums…"
        swiftc -O -o "$WORK/collect-albums" \
            Sources/Feed/SongSearchSuggestions.swift Sources/Feed/PlanSongTitle.swift \
            Tools/collect-album-tracks.swift
        "$WORK/collect-albums" "$DATA/catalog/channels.tsv" > "$WORK/albums.jsonl"
        mv "$WORK/albums.jsonl" "$DATA/catalog/albums.jsonl"
    fi
fi

for kind in hymnal translations; do
    file=$(python3 -I -c "import json,sys; c=json.load(open(sys.argv[1])); print(c.get(sys.argv[2], {}).get('file', ''))" "$CONFIG" "$kind")
    [ -n "$file" ] || continue
    if [ "$refacts" = 1 ] || [ ! -s "$DATA/$file" ]; then
        echo "reading $kind (a few seconds a page)…"
        if [ "$refacts" = 1 ]; then
            python3 -I Tools/collect-song-facts.py "$CONFIG" "$kind" --again
        else
            python3 -I Tools/collect-song-facts.py "$CONFIG" "$kind"
        fi
    fi
done

python3 -I Tools/build-song-catalog.py build "$CONFIG" Resources/song-catalog.json
echo "review: $DATA/catalog/review.txt"

# The channels' videos, read again against the catalog just built — it
# went out with the ones last read, which know none of its new songs.
Tools/build-video-index.sh --no-network
