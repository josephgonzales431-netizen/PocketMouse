#!/usr/bin/env bash
# Source: https://commons.wikimedia.org/wiki/File:Sunset_in_Pantai_Kukup.webm
# Joaquim Baeta, CC BY 4.0: https://creativecommons.org/licenses/by/4.0/
# Adaptation: portrait crop, shorten, muted, crossfade loop, H.264 compression.
set -euo pipefail
output="${1:-.build/BeachAssets}"
mkdir -p "$output"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
command -v ffmpeg >/dev/null || brew install ffmpeg
curl --fail --location --retry 3 --retry-delay 2 --connect-timeout 15 --max-time 180 \
  --user-agent "PocketMouse/0.5.4 (open source app; https://github.com/josephgonzales431-netizen/PocketMouse)" \
  "https://upload.wikimedia.org/wikipedia/commons/c/c6/Sunset_in_Pantai_Kukup.webm" -o "$work/source.webm"
# Crop the left-of-center sunset and water rather than the darker rock at right.
# Use 15 seconds; crossfade the last second into the first, then remove the
# duplicate first second. Output is a small 540x960, 24 fps muted H.264 loop.
ffmpeg -hide_banner -loglevel error -y -i "$work/source.webm" -t 15 -an \
  -vf "crop=608:1080:300:0,scale=540:960:flags=lanczos,setsar=1,fps=24,format=yuv420p" \
  -c:v libx264 -preset fast -crf 22 -movflags +faststart "$work/cropped.mp4"
ffmpeg -hide_banner -loglevel error -y -i "$work/cropped.mp4" \
  -filter_complex "[0:v]split=2[a][b];[a]trim=start=1:end=15,setpts=PTS-STARTPTS[body];[b]trim=start=0:end=1,setpts=PTS-STARTPTS[head];[body][head]xfade=transition=fade:duration=1:offset=13,format=yuv420p[out]" \
  -map "[out]" -an -c:v libx264 -preset fast -crf 23 -maxrate 1500k -bufsize 3000k \
  -movflags +faststart "$output/SunsetBeach.mp4"
ffmpeg -hide_banner -loglevel error -y -ss 2 -i "$output/SunsetBeach.mp4" -frames:v 1 -q:v 3 "$output/SunsetBeachPoster.jpg"
test -s "$output/SunsetBeach.mp4"
test -s "$output/SunsetBeachPoster.jpg"
ls -lh "$output"
