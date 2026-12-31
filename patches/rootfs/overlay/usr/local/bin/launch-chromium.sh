#!/bin/sh

GPU_FLAGS="\
  --ozone-platform=wayland \
  --use-gl=angle \
  --use-angle=gles \
  --enable-gpu-rasterization \
  --enable-zero-copy \
  --ignore-gpu-blocklist \
  --disable-features=UseChromeOSDirectVideoDecoder,WebRtcAllowWgcDesktopCapturer,RTCUseVP9,RTCUseAV1 \
  --force-fieldtrials=WebRTC-VP8ConferenceTemporalLayers/1/"

if [ "$(id -u)" -eq 0 ]; then
    exec /usr/bin/chromium $GPU_FLAGS --no-sandbox --test-type "$@"
else
    exec /usr/bin/chromium $GPU_FLAGS "$@"
fi