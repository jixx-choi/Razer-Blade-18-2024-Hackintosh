#!/bin/bash
# Hybrid 모드(60Hz)에서 실행: WhateverXe eDP 링크 진단값 수집
O=~/Downloads/wex-diag-$(date +%m%d-%H%M).txt
{
 echo "== kext"; kextstat 2>/dev/null | grep -iE "whateverxe|lilu"
 echo "== boot-args"; nvram boot-args 2>/dev/null
 echo "== display"; system_profiler SPDisplaysDataType
 echo "== registry root (WEX/WhateverXe/ADLS/TGL/Display13)"
 ioreg -lw0 -d1 -p IOService | grep -E '"(WEX|WhateverXe|ADLS|TGL|Display13|WEG)[A-Za-z0-9]*"'
 echo "== framebuffer"; ioreg -lw0 -c AppleIntelFramebuffer | grep -iE "timing|link|lane|rate|IOFBCurrent|DPCD|edid" | head -80
} > "$O" 2>&1
echo "저장: $O"
