#!/bin/bash
# Lance les tests dans un simulateur et diffuse vers un serveur RTMP local, avec une coupure provoquée.
# Demande Xcode 26, mediamtx, ffmpeg et jq (brew install mediamtx ffmpeg jq). Résultats dans ./resultats.
set -uo pipefail
cd "$(dirname "$0")/.."
out="$PWD/resultats"
rm -rf "$out" && mkdir -p "$out"

mediamtx outils/mediamtx.yml > "$out/serveur.log" 2>&1 &
server=$!
trap 'kill $server $watch 2>/dev/null' EXIT

watch_stream() {
  until curl -sf http://127.0.0.1:9997/v3/paths/list | jq -e '.items[] | select(.name == "live/essai" and .ready)' > /dev/null; do sleep 1; done
  ffmpeg -nostdin -loglevel error -y -rtsp_transport tcp -i rtsp://127.0.0.1:8554/live/essai -t 15 -c copy "$out/recu.mp4"
  sleep 5
  curl -s http://127.0.0.1:9997/v3/rtmpconns/list | jq -r '.items[].id' | while read -r id; do
    echo "Coupure de $id"
    curl -s -X POST "http://127.0.0.1:9997/v3/rtmpconns/kick/$id"
  done
}
watch_stream &
watch=$!

device=$(xcrun simctl list devices available -j | jq -r '[.devices | to_entries[] | select(.key | contains("iOS")) | .value[] | select(.name | startswith("iPhone"))][0].udid')
# Un Mac de GitHub est parfois si lent que la connexion RTMP expire : un seul nouvel essai, visible dans le journal.
TEST_RUNNER_RTMP_SERVER=rtmp://127.0.0.1:1935/live TEST_RUNNER_OUTPUT_DIR="$out" \
  xcodebuild test -project DiffusionVolley.xcodeproj -scheme DiffusionVolley -destination "id=$device" \
  -parallel-testing-enabled NO -retry-tests-on-failure -test-iterations 2 > "$out/xcodebuild.log" 2>&1
status=$?
grep -E "error:|Diffusion interrompue|Test Case .*(passed|failed)|TEST (SUCCEEDED|FAILED)" "$out/xcodebuild.log" | awk "!seen[\$0]++"
tail -40 "$out/serveur.log"
# Copie réduite des images dans le journal, pour les voir sans télécharger les résultats.
montrer() {
  for image in "$out"/*.png; do
    [ -f "$image" ] || continue
    echo "IMAGE $(basename "$image" .png) $(ffmpeg -loglevel error -i "$image" -vf "scale='min(1000,iw)':-2" -q:v 6 -f mjpeg - < /dev/null | base64 | tr -d '\n')"
  done
}
for clip in "$out"/temps-fort-*.mp4; do
  [ -f "$clip" ] || continue
  echo "$(basename "$clip") : $(ffprobe -v error -show_entries stream=codec_name,width,height,nb_frames,duration:format=duration,size -of csv=p=0 "$clip" | tr '\n' ' ')"
  ffmpeg -loglevel error -y -ss 3 -i "$clip" -frames:v 1 "${clip%.mp4}.png" < /dev/null
done
[ $status -eq 0 ] || { montrer; exit $status; }

ffprobe -v error -show_entries stream=codec_name,width,height,avg_frame_rate,sample_rate:format=duration,bit_rate -of default=nw=1 "$out/recu.mp4" | tee "$out/recu.txt"
grep -q codec_name=h264 "$out/recu.txt" && grep -q codec_name=aac "$out/recu.txt" && grep -q width=1280 "$out/recu.txt" || status=1
ffmpeg -loglevel error -y -ss 8 -i "$out/recu.mp4" -frames:v 1 "$out/recu.png"
montrer
exit $status
