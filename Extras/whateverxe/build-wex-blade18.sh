#!/bin/bash
# WhateverXe 0.8.6 + 블레이드 18 패치 v4 빌드 (macOS에서 실행)
#  - 패널 프로필 0 폴백 (VBT 0xFF + 교체 패널)
#  - G614JVR eDP 복구 이식: -wex-edp-fix-training 부트 인자로 켬
#  - 점등 후 백라이트 듀티가 0이면 75%로 설정 + 밝기 경로 진단
#  - PWM 쓰기 조건에서 FUSE_STATUS bit24 검사 제외 (전원 우물 상태만 확인)
# 결과: ~/Downloads/WhateverXe-0.8.6-blade18/WhateverXe.kext
set -euo pipefail
W=~/wex-build
OUT=~/Downloads/WhateverXe-0.8.6-blade18
LILU=1.7.2

xcode-select -p >/dev/null 2>&1 || { echo "Xcode Command Line Tools가 없어요: xcode-select --install 후 다시 실행"; exit 1; }

rm -rf "$W" && mkdir -p "$W" && cd "$W"
git clone -q --depth 1 --branch 0.8.6 https://github.com/b00t0x/WhateverXe src
git clone -q --depth 1 https://github.com/acidanthera/MacKernelSDK src/MacKernelSDK
curl -fsSL -o lilu.zip "https://github.com/acidanthera/Lilu/releases/download/$LILU/Lilu-$LILU-DEBUG.zip"
unzip -q lilu.zip -d lilu && cp -R lilu/Lilu.kext src/Lilu.kext
[ -d src/Lilu.kext/Contents/Resources/Headers ] || { echo "Lilu DEBUG 헤더가 없어요"; exit 1; }

cd src
cat > ../blade18.patch <<'PATCH'
diff --git a/WhateverXe/kern_vbt.hpp b/WhateverXe/kern_vbt.hpp
index 5153dd6..4335c03 100644
--- a/WhateverXe/kern_vbt.hpp
+++ b/WhateverXe/kern_vbt.hpp
@@ -181,6 +181,11 @@ inline void panelFacts(const uint8_t *b,size_t header,size_t size,Ports &ports,c
     // the same equivalence rule; UINT32_MAX reports that no index was selected.
     uint16_t candidates=requested<16?uint16_t(1U<<requested):
         identityDuplicate?0:panelMatches(b,ptr,ptrSize,data,dataSize,identity);
+    // Local test patch (Razer Blade 18, A788): the firmware leaves the panel
+    // type at 0xFF and the replaced panel's PnP identity is not in BDB 42.
+    // Use profile 0, like Linux i915's fallback panel type (and the G614JVR
+    // report's clamp), instead of discarding the panel when profiles disagree.
+    if(!candidates && requested==0xff)candidates=1;
     if(!candidates)candidates=0xffff;
     bool found=false;unsigned count=0;
     for(unsigned type=0;type<16;++type)if(candidates&(1U<<type)) {
diff --git a/WhateverXe/kern_xe.cpp b/WhateverXe/kern_xe.cpp
index 7385f27..c0d9654 100644
--- a/WhateverXe/kern_xe.cpp
+++ b/WhateverXe/kern_xe.cpp
@@ -14646,6 +14646,32 @@ void XE::processNativePanel(KernelPatcher &patcher,size_t index,mach_vm_address_
     if(display13FramebufferRequested){display13PanelPWMReady=adlsPanelPWMReady;adlsPanelPWMReady=false;}
     IORegistryEntry::getRegistryRoot()->setProperty("ADLSPanelPWMReady",adlsPanelPWMReady);
     patcher.clearError();
+    // ADLS_EDP_FIX_INSTALL (local test patch, opt-in: -wex-edp-fix-training)
+    if(adlsPanelPWMReady && adlsDisplaySelected && !display13FramebufferRequested &&
+       checkKernelArgument("-wex-edp-fix-training")) {
+     auto root=IORegistryEntry::getRegistryRoot();
+     const char *pps="__ZN31AppleIntelFramebufferController15hwSetPanelPowerEj";
+     const uint8_t ppsEntry[]={0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x53,0x48,0x83,0xec,0x28,0x89,0xf3,0x49,0x89,0xff};
+     const uint8_t ppsConfig[]={0x8b,0xb7,0x48,0x0d,0x00,0x00,0xe8,0x30,0xb1,0xff,0xff,0x83,0xfb,0x02};
+     const auto ppsFn=patcher.solveSymbol(index,pps,address,size);patcher.clearError();
+     const bool ppsOK=ppsFn==address+0x48652 && size>0x48B88 &&
+      !memcmp(reinterpret_cast<void *>(ppsFn),ppsEntry,sizeof(ppsEntry)) &&
+      !memcmp(reinterpret_cast<void *>(address+0x4866b),ppsConfig,sizeof(ppsConfig));
+     const auto auxOn=patcher.solveSymbol(index,"__ZN19AppleIntelPowerWell18enablePowerWellAuxEj",address,size);patcher.clearError();
+     const auto auxOff=patcher.solveSymbol(index,"__ZN19AppleIntelPowerWell19disablePowerWellAuxEj",address,size);patcher.clearError();
+     const auto ddiOn=patcher.solveSymbol(index,"__ZN19AppleIntelPowerWell18enablePowerWellDDIEj",address,size);patcher.clearError();
+     const auto ddiOff=patcher.solveSymbol(index,"__ZN19AppleIntelPowerWell19disablePowerWellDDIEj",address,size);patcher.clearError();
+     const auto engine=patcher.solveSymbol(index,"__ZN19AppleIntelPowerWell19enableDisplayEngineEv",address,size);patcher.clearError();
+     const bool wellsOK=auxOn==address+0x5C4BA && auxOff==address+0x5AE0A &&
+      ddiOn==address+0x5BFA8 && ddiOff==address+0x5AA86 && engine==address+0x5A6A8 && size>0x5CA12;
+     if(ppsOK && wellsOK) {
+      adlsPanelPowerFn=ppsFn;adlsPWEnableAux=auxOn;adlsPWDisableAux=auxOff;
+      adlsPWEnableDDI=ddiOn;adlsPWDisableDDI=ddiOff;adlsPWEngine=engine;adlsEDPFixReady=true;
+     }
+     uint32_t rec[]={1,ppsOK,wellsOK,adlsEDPFixReady};
+     root->setProperty("WEXADLSEDPFixInstall",rec,sizeof(rec));
+    }
+    // ADLS_EDP_FIX_INSTALL_END
     // ADLS_PANEL_PWM_INSTALL_END
    }
 
@@ -14805,14 +14831,109 @@ bool XE::adlsCapturePanelPWM(void *controller) {
  }
  f.putPG(power,1);return s->adlsPanelPWM.valid();
 }
+// Local test patch (Razer Blade 18, A788), ported from the G614JVR report
+// (Mochen-wu/WhateverXe-G614JVR, report/g614jvr-edp): before the native
+// internal LightUpEDP, cycle the panel supply through the donor's own
+// hwSetPanelPower (off, T12, on), then drain and re-enable the panel DDI/AUX
+// power-well references after the display engine/PG enable sequence.
+void XE::adlsEDPSinkReset(void *controller,void *fb,void *path) {
+ auto s=callbackXE;auto ctl=static_cast<uint8_t *>(controller);
+ auto pb=path?*reinterpret_cast<uint8_t **>(static_cast<uint8_t *>(path)+0x3648):nullptr;
+ auto cfg=pb?*reinterpret_cast<uint32_t **>(pb+0x548):nullptr;
+ auto access=ctl?*reinterpret_cast<void **>(ctl+0xC40):nullptr;
+ auto root=IORegistryEntry::getRegistryRoot();
+ if(!s->adlsEDPFixReady || !s->orgTGLRegisterRead || !ctl || ctl!=s->tglObservationController || !access ||
+    fb!=*reinterpret_cast<void **>(ctl+0xD60) || !cfg || cfg[0]!=0 || cfg[2]!=0 || cfg[3]!=0) {
+  uint32_t skip[]={1,ctl==s->tglObservationController,access!=nullptr,
+   ctl && fb==*reinterpret_cast<void **>(ctl+0xD60),cfg!=nullptr,cfg?cfg[0]:~0U,cfg?cfg[2]:~0U,cfg?cfg[3]:~0U};
+  root->setProperty("WEXADLSEDPFixSkipped",skip,sizeof(skip));
+  return;
+ }
+ const auto read=[&](uint32_t reg)->uint32_t {return FunctionCast(wrapTGLRegisterRead,s->orgTGLRegisterRead)(access,reg);};
+ // 1. Panel supply cycle: {2, seq, PP_STATUS, PP_CONTROL, surface, main, io, off, t12, on, PP_STATUS after, 0}
+ static uint32_t cycleSeq;
+ uint32_t rec[12] {};
+ rec[0]=2;rec[1]=__sync_add_and_fetch(&cycleSeq,1);
+ rec[2]=read(0xC7200);rec[3]=read(0xC7204);rec[4]=read(0x7019C);rec[5]=read(0x45404);rec[6]=read(0x45454);
+ using PanelPowerFn=uint32_t (*)(void *,uint32_t);
+ const auto panel=reinterpret_cast<PanelPowerFn>(s->adlsPanelPowerFn);
+ rec[7]=panel(ctl,0);
+ uint32_t t12=*reinterpret_cast<uint32_t *>(ctl+0x1558);
+ if(!t12 || t12>31)t12=6;
+ rec[8]=t12;
+ IOSleep(t12*100+100);
+ rec[9]=panel(ctl,2);
+ rec[10]=read(0xC7200);
+ root->setProperty("TGLPanelCycle",rec,sizeof(rec));
+ if(!s->adlsEDPColdCycleDone){s->adlsEDPColdCycleDone=true;root->setProperty("TGLPanelColdCycle",rec,sizeof(rec));}
+ // 2. DDI/AUX power-domain repair for DDI 0.
+ auto power=*reinterpret_cast<uint8_t **>(ctl+0xC8);
+ if(!power || *reinterpret_cast<void **>(power+0x10)!=controller || *reinterpret_cast<void **>(power+0x78)!=access)return;
+ using RefFn=void (*)(void *,uint32_t);
+ using EngineFn=void (*)(void *);
+ const auto enableAux=reinterpret_cast<RefFn>(s->adlsPWEnableAux);
+ const auto disableAux=reinterpret_cast<RefFn>(s->adlsPWDisableAux);
+ const auto enableDDI=reinterpret_cast<RefFn>(s->adlsPWEnableDDI);
+ const auto disableDDI=reinterpret_cast<RefFn>(s->adlsPWDisableDDI);
+ const auto engine=reinterpret_cast<EngineFn>(s->adlsPWEngine);
+ const uint32_t ddi=0;
+ auto &ddiRef=*reinterpret_cast<volatile uint32_t *>(power+0x30+4*ddi);
+ auto &auxRef=*reinterpret_cast<volatile uint32_t *>(power+0x54+4*ddi);
+ uint32_t d[16] {};
+ d[0]=4;d[1]=ddi;d[2]=ddiRef;d[3]=auxRef;d[9]=read(0x45404);d[10]=read(0x45454);
+ uint32_t ddiDrained=0,auxDrained=0;
+ while(ddiRef && ddiDrained<16){disableDDI(power,ddi);++ddiDrained;}
+ while(auxRef && auxDrained<16){disableAux(power,ddi);++auxDrained;}
+ d[4]=ddiDrained;d[5]=auxDrained;
+ engine(power);d[6]=1;
+ enableDDI(power,ddi);d[7]=ddiRef;
+ enableAux(power,ddi);d[8]=auxRef;
+ d[11]=read(0x45404);d[12]=read(0x45454);d[13]=power[0x18];
+ root->setProperty("TGLEDPPowerDomainLast",d,sizeof(d));
+}
 uint32_t XE::wrapADLSLightUpEDP(void *controller,void *fb,void *path,const void *timing) {
  auto s=callbackXE;
  if(s->display13FramebufferRequested && s->adlnOutputWiring.panel && !display13PanelCapture(controller))return kIOReturnNotReady;
  if(s->adlsDisplaySelected && s->adlsWiring.panel) {
   if(!adlsCapturePanelPWM(controller))return kIOReturnNotReady;
   *reinterpret_cast<uint32_t *>(static_cast<uint8_t *>(controller)+0xE60)=s->adlsPanelPWM.period;
+  if(s->adlsEDPFixReady)adlsEDPSinkReset(controller,fb,path);
  }
  const auto result=FunctionCast(wrapADLSLightUpEDP,s->orgADLSLightUpEDP)(controller,fb,path,timing);
+ if(s->adlsEDPFixReady) {
+  static uint32_t seq;
+  // {1, seq, result, dutyBefore, dutyWritten, dutyAfter, ctl1, period, pgReady}
+  uint32_t rec[9]={1,__sync_add_and_fetch(&seq,1),result,~0U,0,~0U,~0U,~0U,0};
+  auto ctl=static_cast<uint8_t *>(controller);
+  auto access=ctl?*reinterpret_cast<void **>(ctl+0xC40):nullptr;
+  auto power=ctl?*reinterpret_cast<void **>(ctl+0xC8):nullptr;
+  // Local test patch: the native light-up leaves the PWM duty at the boot
+  // brightness (0) and no later hwSetBacklight reaches the ADL-S adapter, so
+  // the backlight stays dark. Give an unlit panel 75% duty once it is up.
+  if(!result && access && power && s->adlsPanelPWM.valid() && s->orgTGLRegisterRead &&
+     ctl==s->tglObservationController) {
+   const auto read=FunctionCast(wrapTGLRegisterRead,s->orgTGLRegisterRead);
+   auto &f=s->tglTCNativeFunctions;f.getPG(power,1);
+   const auto wells=read(access,0x45404),fuse=read(access,0x42000);
+   // Local test patch: FUSE_STATUS bit 24 is not set on this RPL-HX laptop
+   // after LightUpEDP; the power-well state alone gates the PWM write.
+   const bool ready=wells!=~0U && (wells&1);
+   rec[8]=ready;
+   {uint32_t pg[]={1,wells,fuse};IORegistryEntry::getRegistryRoot()->setProperty("WEXADLSPGAfterLightUp",pg,sizeof(pg));}
+   if(ready) {
+    rec[3]=read(access,0xC8258);
+    uint32_t duty=0;
+    if(!rec[3] && s->adlsPanelPWM.duty(0xC000,duty)) {
+     wrapTGLRegisterWrite(access,0xC8258,duty);
+     *reinterpret_cast<uint32_t *>(ctl+0xE58)=0xC000;
+     rec[4]=duty;
+    }
+    rec[5]=read(access,0xC8258);rec[6]=read(access,0xC8250);rec[7]=read(access,0xC8254);
+   }
+   f.putPG(power,1);
+  }
+  IORegistryEntry::getRegistryRoot()->setProperty("WEXADLSLightUpResult",rec,sizeof(rec));
+ }
  if(s->display13FramebufferRequested && !display13PanelHealthy())return kIOReturnNotReady;
  return result;
 }
@@ -14822,12 +14943,26 @@ uint32_t XE::wrapADLSPanelBacklight(void *controller,uint32_t brightness) {
  if(!s->adlsDisplaySelected || !s->adlsWiring.panel)
   return FunctionCast(wrapADLSPanelBacklight,s->orgADLSPanelBacklight)(controller,brightness);
  void *access,*power;uint32_t duty;
+ {
+  // Local test patch: record why a brightness request is refused.
+  static uint32_t calls;
+  const bool captured=adlsCapturePanelPWM(controller);
+  const bool target=adlsPanelPWMTarget(controller,access,power);
+  uint32_t rec[]={1,__sync_add_and_fetch(&calls,1),brightness,captured,target,s->adlsPanelPWM.period};
+  IORegistryEntry::getRegistryRoot()->setProperty("WEXADLSBacklightCall",rec,sizeof(rec));
+ }
  if(!adlsCapturePanelPWM(controller) || !adlsPanelPWMTarget(controller,access,power) ||
     !s->adlsPanelPWM.duty(brightness,duty))return kIOReturnNotReady;
  auto &f=s->tglTCNativeFunctions;f.getPG(power,1);
  const auto wells=FunctionCast(wrapTGLRegisterRead,s->orgTGLRegisterRead)(access,0x45404);
  const auto fuse=FunctionCast(wrapTGLRegisterRead,s->orgTGLRegisterRead)(access,0x42000);
- const bool ready=wells!=~0U && fuse!=~0U && (wells&1) && (fuse&0x01000000);
+ // Local test patch: see WEXADLSPGAfterLightUp; gate on the power well only.
+ const bool ready=wells!=~0U && (wells&1);
+ {
+  static uint32_t n;
+  uint32_t pg[]={1,__sync_add_and_fetch(&n,1),wells,fuse,duty,ready};
+  IORegistryEntry::getRegistryRoot()->setProperty("WEXADLSBacklightWrite",pg,sizeof(pg));
+ }
  if(ready) {
   wrapTGLRegisterWrite(access,0xC8258,duty);
   *reinterpret_cast<uint32_t *>(static_cast<uint8_t *>(controller)+0xE58)=brightness;
diff --git a/WhateverXe/kern_xe.hpp b/WhateverXe/kern_xe.hpp
index a74d506..a92ce98 100644
--- a/WhateverXe/kern_xe.hpp
+++ b/WhateverXe/kern_xe.hpp
@@ -132,6 +132,13 @@ private:
  static uint32_t wrapADLSLightUpEDP(void *controller,void *fb,void *path,const void *timing);
  static uint32_t wrapADLSPanelBacklight(void *controller,uint32_t brightness);
  static void wrapADLSPanelPWMEnable(void *access);
+ // Local test patch (Razer Blade 18, A788), ported from the G614JVR report:
+ // -wex-edp-fix-training cycles the panel supply through the donor PPS entry
+ // and repairs the DDI/AUX power wells before the native LightUpEDP.
+ bool adlsEDPFixReady {},adlsEDPColdCycleDone {};
+ mach_vm_address_t adlsPanelPowerFn {};
+ mach_vm_address_t adlsPWEnableAux {},adlsPWDisableAux {},adlsPWEnableDDI {},adlsPWDisableDDI {},adlsPWEngine {};
+ static void adlsEDPSinkReset(void *controller,void *fb,void *path);
     mach_vm_address_t orgADLSPowerPG {};
     static uint8_t *adlsPowerTarget(void *power);
     static void wrapADLSPowerPG(void *power,bool enable,uint32_t requested);
PATCH
git apply ../blade18.patch && echo "패치 적용됨"

python3 tools/build.py --release

K=$(find build -name WhateverXe.kext -maxdepth 3 | head -1)
[ -n "$K" ] || { echo "빌드 결과 kext를 못 찾았어요"; exit 1; }
rm -rf "$OUT" && mkdir -p "$OUT" && cp -R "$K" "$OUT/"
cp ../blade18.patch "$OUT/"
echo "완료: $OUT/WhateverXe.kext"
shasum -a 256 "$OUT/WhateverXe.kext/Contents/MacOS/WhateverXe"
