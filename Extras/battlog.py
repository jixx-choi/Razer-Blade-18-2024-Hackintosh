#!/usr/bin/env python3
"""배터리 소모 기록기 (macOS, SMCBatteryManager/AppleSmartBattery)

사용법:  python3 battlog.py [이름] [간격초]
  예)   python3 battlog.py hybrid-youtube 10
결과:  ~/battery-<이름>.csv  (Ctrl+C로 종료하면 요약 출력)
"""
import csv, os, plistlib, subprocess, sys, time
from datetime import datetime

name = sys.argv[1] if len(sys.argv) > 1 else "test"
interval = float(sys.argv[2]) if len(sys.argv) > 2 else 10.0
path = os.path.expanduser(f"~/battery-{name}.csv")


def signed(v):
    v = int(v)
    return v - (1 << 64) if v >= (1 << 63) else v


def read():
    out = subprocess.run(["ioreg", "-rn", "AppleSmartBattery", "-a"],
                         capture_output=True, check=True).stdout
    b = plistlib.loads(out)[0]
    mv = b.get("Voltage", 0)
    ma = signed(b.get("InstantAmperage", b.get("Amperage", 0)))
    cur = b.get("AppleRawCurrentCapacity", b.get("CurrentCapacity", 0))
    mx = b.get("AppleRawMaxCapacity", b.get("MaxCapacity", 0))
    pct = round(cur * 100 / mx, 1) if mx > 100 else cur  # mAh 또는 %
    return {
        "watts": mv * ma / 1e6,          # 음수 = 방전
        "mv": mv, "ma": ma,
        "cur_mah": cur, "max_mah": mx, "pct": pct,
        "ac": bool(b.get("ExternalConnected", False)),
    }


new = not os.path.exists(path)
f = open(path, "a", newline="")
w = csv.writer(f)
if new:
    w.writerow(["time", "elapsed_s", "watts", "avg_watts", "mv", "ma", "cur_mAh", "max_mAh", "pct", "ac"])

start = time.time()
first = read()
total, n = 0.0, 0
print(f"기록 파일: {path}")
print(f"시작: {first['pct']}%  {first['cur_mah']}/{first['max_mah']} mAh  AC={'연결' if first['ac'] else '분리'}")
if first["ac"]:
    print("※ 충전기가 연결되어 있어요. 소모 측정은 충전기를 뽑고 하세요.")
print("Ctrl+C로 종료\n")
try:
    while True:
        s = read()
        el = time.time() - start
        draw = -s["watts"]  # 방전량(W, 양수)
        if not s["ac"] and draw > 0:
            total += draw
            n += 1
        avg = total / n if n else 0.0
        wh_left = s["cur_mah"] * s["mv"] / 1e6
        eta = wh_left / avg if avg > 0 else 0
        w.writerow([datetime.now().isoformat(timespec="seconds"), int(el), round(draw, 2), round(avg, 2),
                    s["mv"], s["ma"], s["cur_mah"], s["max_mah"], s["pct"], int(s["ac"])])
        f.flush()
        print(f"{datetime.now():%H:%M:%S}  {s['pct']:>5}%  지금 {draw:6.2f} W  평균 {avg:6.2f} W  "
              f"남은 예상 {int(eta)}시간 {int(eta * 60 % 60):02d}분" + ("  [AC]" if s["ac"] else ""))
        time.sleep(interval)
except KeyboardInterrupt:
    s = read()
    el = time.time() - start
    print(f"\n종료: {int(el // 60)}분 측정, {first['pct']}% → {s['pct']}%, 평균 {total / n if n else 0:.2f} W")
    print(f"파일: {path}")
finally:
    f.close()
