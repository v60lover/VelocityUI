#!/usr/bin/env bash
# Downloads the post-feed video clips once and extracts a poster JPEG from each,
# into Resources/PostVideos (gitignored). Runs are then fully local: no video
# bytes cross the network while a benchmark is measuring.
set -euo pipefail

HOST_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$HOST_DIR/Resources/PostVideos"
mkdir -p "$OUT"

CLIPS=(
  "clip0 https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/360/Big_Buck_Bunny_360_10s_1MB.mp4"
  "clip1 https://test-videos.co.uk/vids/jellyfish/mp4/h264/360/Jellyfish_360_10s_1MB.mp4"
  "clip2 https://test-videos.co.uk/vids/sintel/mp4/h264/360/Sintel_360_10s_1MB.mp4"
  "clip3 https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.mp4"
  "clip4 https://interactive-examples.mdn.mozilla.net/media/cc0-videos/friday.mp4"
)

for entry in "${CLIPS[@]}"; do
  name="${entry%% *}"; url="${entry#* }"
  if [[ ! -s "$OUT/$name.mp4" ]]; then
    echo "downloading $name"
    curl -fsSL "$url" -o "$OUT/$name.mp4"
  fi
done

xcrun swift "$HOST_DIR/scripts/PostVideos/posters.swift" "$OUT"
ls -la "$OUT"
