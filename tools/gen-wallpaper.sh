#!/bin/sh
# usage: gen-wallpaper.sh OUTPUT.mp4  — seamless 12 s loop: two soft glows drifting over a dark background
set -e
P="2*PI*T/12"
D1="exp(-(pow(X-W*(0.30+0.10*sin($P)),2)+pow(Y-H*(0.35+0.08*cos($P)),2))/pow(W*0.28,2))"
D2="exp(-(pow(X-W*(0.72+0.09*cos($P)),2)+pow(Y-H*(0.68+0.10*sin($P)),2))/pow(W*0.32,2))"
ffmpeg -v error -y -f lavfi -i "color=c=black:s=480x270:r=24:d=12" \
  -vf "format=gbrp,geq=r='20+34*$D1+14*$D2':g='20+66*$D1+34*$D2':b='24+30*$D1+72*$D2',scale=1920:1080:flags=bicubic,format=yuv420p" \
  -c:v libx264 -preset slow -crf 18 -movflags +faststart -an "$1"
