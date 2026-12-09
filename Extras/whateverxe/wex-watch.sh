#!/bin/bash
# 120Hz 시험 직전에 백그라운드로 실행: 0.5초마다 WhateverXe 기록을 저장 (멈춰도 마지막 기록이 남음)
D=~/Downloads/wexwatch; mkdir -p "$D"; i=0
while true; do
  i=$((i+1))
  { date "+%T"; ioreg -lw0 -d1 -p IOService | grep -E '"(WEXBlade18SetupTimingLast|WEXBlade18SetupTimingReady|TGLPanelDepthLast|WhateverXeDPCDLast|WhateverXeDPCDCount|TGLWEGPort0LastModeSet)"'; } > "$D/snap-$((i%2)).txt"
  sync; sleep 0.5
done
