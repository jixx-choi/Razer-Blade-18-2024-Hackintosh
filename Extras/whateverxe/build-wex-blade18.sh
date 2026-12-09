#!/bin/bash
# WhateverXe 0.8.7 + Razer Blade 18 (2024) 패치 빌드 (macOS에서 실행)
#  - 패널 프로필 0 폴백 (VBT 0xFF + 교체 패널 NM2)
#  - eDP 복구 (G614JVR 방식): -wex-edp-fix-training 부트 인자로 켬
#  - 백라이트: 점등 후 듀티 0이면 75%, FUSE_STATUS bit24 검사 제외,
#    최저 듀티 하한 (wex-bl-min=천분율, 기본 30, 0이면 끔)
#  - 120Hz: 링크 용량을 넘는 모드는 색 깊이를 10→8bpc로 낮춤 (AGDC 검증 전)
#  - setupDisplayTiming 실패 시 초기화 안 된 타이밍으로 인한 0 나누기 패닉 방지
#  - 내장 패널 HDR: HDR 모드에서 HDR 정적 메타데이터·색공간 SDP 전송,
#    SDR 모드에서 EOTF=SDR 메타데이터 전송 (-wex-no-edp-hdr로 끔)
#  - EDID에 90Hz 타이밍 추가 (macOS가 목록에 넣지 않음, -wex-no-90hz로 끔)
#  - validateDetailedTiming 기록 (진단용)
# 결과: ~/Downloads/WhateverXe-0.8.7-blade18/WhateverXe.kext
set -euo pipefail
W=~/wex-build
OUT=~/Downloads/WhateverXe-0.8.7-blade18
LILU=1.7.2

xcode-select -p >/dev/null 2>&1 || { echo "Xcode Command Line Tools가 없어요: xcode-select --install 후 다시 실행"; exit 1; }

rm -rf "$W" && mkdir -p "$W" && cd "$W"
git clone -q --depth 1 --branch 0.8.7 https://github.com/b00t0x/WhateverXe src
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
index f3988c2..f8ed350 100644
--- a/WhateverXe/kern_xe.cpp
+++ b/WhateverXe/kern_xe.cpp
@@ -3604,6 +3604,23 @@ static_assert(sizeof(TGLDPCDRecord) == 80, "DPCD observation schema");
 // including successful preparation and later scanout retraining. No extra IO.
 TGLDPCDRecord tglDPCDFirst[1024] {}, tglDPCDLast[128] {};
 uint32_t tglDPCDCount {};
+// Blade 18 local patch: sink link capacity seen in native DPCD reads,
+// per internal DDI (0/1). Mbps per lane from 0x001 and the eDP 1.4 rate table.
+uint32_t tglSinkRateCode[2] {}, tglSinkRateTable[2] {}, tglSinkLanes[2] {};
+static void tglSinkCaps(uint32_t ddi, uint32_t address, const uint8_t *d, uint32_t n) {
+	if (ddi > 1 || !d) return;
+	if (address == 0 && n >= 3) {
+		__atomic_store_n(&tglSinkRateCode[ddi], uint32_t(d[1]) * 270, __ATOMIC_RELAXED);
+		__atomic_store_n(&tglSinkLanes[ddi], uint32_t(d[2] & 0x1f), __ATOMIC_RELAXED);
+	} else if (address == 0x10 && n >= 2) {
+		uint32_t best = 0;
+		for (uint32_t i = 0; i + 1 < n; i += 2) {
+			const uint32_t v = (uint32_t(d[i]) | (uint32_t(d[i + 1]) << 8)) / 5; // 200 kHz units
+			if (v > best) best = v;
+		}
+		__atomic_store_n(&tglSinkRateTable[ddi], best, __ATOMIC_RELAXED);
+	}
+}
 
 void tglDPCDRecord(void *port, uint32_t address, void *data, uint32_t length,
 	bool write, bool done, uint32_t result, void *caller) {
@@ -3622,6 +3639,8 @@ void tglDPCDRecord(void *port, uint32_t address, void *data, uint32_t length,
 		w[6] = length < 16 ? length : 16;
 		memcpy(w + 8, data, w[6]);
 	}
+	if (data && !write && done && !result)
+		tglSinkCaps(config[0], address, static_cast<const uint8_t *>(data), length);
 	IOSimpleLockLock(tglAUXLock);
 	w[0] = ++tglDPCDCount;
 	if (w[0] <= arrsize(tglDPCDFirst)) tglDPCDFirst[w[0]-1] = record;
@@ -14731,6 +14750,54 @@ void XE::processNativePanel(KernelPatcher &patcher,size_t index,mach_vm_address_
 				tglPanelDepthReady=known && patcher.routeMultiple(index,&route,1,address,size);
 				IORegistryEntry::getRegistryRoot()->setProperty("TGLPanelDepthReady",tglPanelDepthReady);
 				patcher.clearError();
+				// Blade 18 local patch: setupDisplayTiming asks AGDC to accept the
+				// link mode and, when that fails, returns without writing its output.
+				// setDisplayMode then programs an uninitialized stack timing and
+				// SetupTimings divides by its zero htotal*vtotal (kernel panic on a
+				// runtime switch to 2560x1600@120). Fit the depth before AGDC sees
+				// the timing and never leave the output uninitialized.
+				if(tglPanelDepthReady) {
+					const char *setup="__ZN21AppleIntelFramebuffer18setupDisplayTimingEPK29IODetailedTimingInformationV2PS0_";
+					const uint8_t setupEntry[]={0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x41,0x54,0x53,0x48,0x81,0xec,0xb0,0x00,0x00,0x00,0x49,0x89,0xd6,0x48,0x89,0xf3};
+					const auto setupFn=patcher.solveSymbol(index,setup,address,size);patcher.clearError();
+					const bool setupKnown=setupFn==address+0x6814c && !memcmp(reinterpret_cast<void *>(setupFn),setupEntry,sizeof(setupEntry));
+					KernelPatcher::RouteRequest setupRoute(setup,wrapTGLSetupDisplayTiming,orgTGLSetupDisplayTiming);
+					const bool setupReady=setupKnown && patcher.routeMultiple(index,&setupRoute,1,address,size);
+					IORegistryEntry::getRegistryRoot()->setProperty("WEXBlade18SetupTimingReady",setupReady);
+					patcher.clearError();
+					// Diagnostic: record which timings userspace offers and the verdict.
+					const char *val="__ZN21AppleIntelFramebuffer22validateDetailedTimingEPvy";
+					const uint8_t valEntry[]={0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x41,0x55,0x41,0x54,0x53,0x48,0x81,0xec,0xc8,0x00,0x00,0x00,0x48,0x89,0xd1,0x49,0x89,0xf5};
+					const auto valFn=patcher.solveSymbol(index,val,address,size);patcher.clearError();
+					const bool valKnown=valFn==address+0x2ffca && !memcmp(reinterpret_cast<void *>(valFn),valEntry,sizeof(valEntry));
+					KernelPatcher::RouteRequest valRoute(val,wrapTGLValidateTiming,orgTGLValidateTiming);
+					IORegistryEntry::getRegistryRoot()->setProperty("WEXBlade18ValidateReady",valKnown && patcher.routeMultiple(index,&valRoute,1,address,size));
+					patcher.clearError();
+					// Blade 18 local patch: LightUpDP sends the HDR static metadata (DRM
+					// DIP) and VSC colorimetry through configureSDPsForHDMI; LightUpEDP
+					// never does, so the internal panel stays SDR while macOS outputs
+					// PQ. After an eDP mode set with an HDR dynamic range, run the same
+					// SDP configuration. The panel keeps its last HDR metadata when the
+					// DIP merely stops, so SDR modes send a static-metadata infoframe with
+					// the traditional SDR EOTF instead (-wex-no-edp-hdr disables).
+					if(!checkKernelArgument("-wex-no-edp-hdr")) {
+						const char *mode="__ZN31AppleIntelFramebufferController9hwSetModeEP21AppleIntelFramebufferP21AppleIntelDisplayPathPK29IODetailedTimingInformationV2";
+						const uint8_t modeEntry[]={0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x41,0x55,0x41,0x54,0x53,0x48,0x81,0xec,0x28,0x02,0x00,0x00};
+						const uint8_t sdpEntry[]={0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x41,0x55,0x41,0x54,0x53,0x50};
+						const uint8_t drmEntry[]={0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x41,0x55,0x41,0x54,0x53,0x48,0x83,0xec,0x38};
+						const auto modeFn=patcher.solveSymbol(index,mode,address,size);patcher.clearError();
+						const auto sdpFn=patcher.solveSymbol(index,"__ZN31AppleIntelFramebufferController20configureSDPsForHDMIEP21AppleIntelFramebufferP21AppleIntelDisplayPathPK29IODetailedTimingInformationV2",address,size);patcher.clearError();
+						const auto drmFn=patcher.solveSymbol(index,"__ZN31AppleIntelFramebufferController17enableDRMDIPforDPEP21AppleIntelFramebufferP21AppleIntelDisplayPatht",address,size);patcher.clearError();
+						const bool hdrKnown=modeFn==address+0x4f9d4 && sdpFn==address+0x51f56 && drmFn==address+0x57bda &&
+							!memcmp(reinterpret_cast<void *>(modeFn),modeEntry,sizeof(modeEntry)) &&
+							!memcmp(reinterpret_cast<void *>(sdpFn),sdpEntry,sizeof(sdpEntry)) &&
+							!memcmp(reinterpret_cast<void *>(drmFn),drmEntry,sizeof(drmEntry));
+						if(hdrKnown){tglConfigureSDPs=sdpFn;tglSetDRMDIP=drmFn;}
+						KernelPatcher::RouteRequest modeRoute(mode,wrapTGLPathSetMode,orgTGLPathSetMode);
+						IORegistryEntry::getRegistryRoot()->setProperty("WEXBlade18EDPHDRReady",hdrKnown && patcher.routeMultiple(index,&modeRoute,1,address,size));
+						patcher.clearError();
+					}
+				}
 			}
 
 
@@ -14779,6 +14846,32 @@ void XE::processNativePanel(KernelPatcher &patcher,size_t index,mach_vm_address_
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
 
@@ -14938,14 +15031,109 @@ bool XE::adlsCapturePanelPWM(void *controller) {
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
@@ -14955,12 +15143,42 @@ uint32_t XE::wrapADLSPanelBacklight(void *controller,uint32_t brightness) {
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
+ // Blade 18 local patch: the mini-LED backlight goes nearly dark below a few
+ // percent duty, so macOS's lowest step looks like a sudden drop. Map nonzero
+ // requests onto [floor, period]. wex-bl-min=<permille> (default 30, 0 = off).
+ if(brightness && duty) {
+  static uint32_t floorPermille=UINT32_MAX;
+  if(floorPermille==UINT32_MAX) {
+   uint32_t v=30;
+   if(!PE_parse_boot_argn("wex-bl-min",&v,sizeof(v)))v=30;
+   floorPermille=v>500?500:v;
+  }
+  const uint64_t period=s->adlsPanelPWM.period;
+  if(floorPermille && period) {
+   const uint64_t low=period*floorPermille/1000;
+   duty=uint32_t(low+(period-low)*uint64_t(brightness)/65535);
+  }
+ }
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
@@ -18942,6 +19160,102 @@ void XE::cachePanelDepth(void *port,uint32_t block,const uint8_t *data,uint32_t
  IOSimpleLockLock(tglAUXLock);tglPanelDepthCache[ddi]={port,maximum};IOSimpleLockUnlock(tglAUXLock);
 }
 
+// Blade 18 local patch: step an RGB timing's depth down until it fits the
+// sink link seen in native DPCD reads (8b/10b payload = rate * lanes * 0.8).
+static uint16_t tglFitLinkDepth(uint8_t *t,uint32_t ddi,uint64_t &clock,uint32_t &rate,uint32_t &lanes) {
+ auto &depth=*reinterpret_cast<uint16_t *>(t+0x8A);
+ clock=*reinterpret_cast<uint64_t *>(t+0x28);
+ const auto code=__atomic_load_n(&tglSinkRateCode[ddi],__ATOMIC_RELAXED);
+ const auto table=__atomic_load_n(&tglSinkRateTable[ddi],__ATOMIC_RELAXED);
+ rate=code>table?code:table;
+ lanes=__atomic_load_n(&tglSinkLanes[ddi],__ATOMIC_RELAXED);
+ const uint64_t capacity=uint64_t(rate)*1000000ULL*lanes*8/10;
+ const auto encoding=*reinterpret_cast<uint16_t *>(t+0x88);
+ // Only sane pixel clocks (below 2 GHz); garbage must never be "fitted".
+ if(encoding==1 && clock && clock<2000000000ULL && capacity) {
+  static const uint64_t bits[]={6,8,10,12,16};
+  for(;;) {
+   const unsigned i=depth?__builtin_ctz(depth):5;
+   if(i>4 || depth!=(1U<<i) || i==0 || clock*3*bits[i]<=capacity)break;
+   depth=uint16_t(1U<<(i-1));
+  }
+ }
+ return depth;
+}
+
+uint32_t XE::tglInternalPanelDDI(void *fb) {
+ auto b=static_cast<uint8_t *>(fb);
+ if(!b || !callbackXE->tglObservationController ||
+    *reinterpret_cast<void **>(b+0x1D0)!=callbackXE->tglObservationController)return 9;
+ const auto slot=*reinterpret_cast<int32_t *>(b+0x3FD8)==-1 ? 0x49F0 : 0x4A08;
+ auto path=*reinterpret_cast<uint8_t **>(b+slot);if(!path)return 9;
+ return tglPanelDepthPort(*reinterpret_cast<void **>(path+0x3648));
+}
+
+void XE::wrapTGLSetupDisplayTiming(void *fb,const void *timing,void *out) {
+ const auto org=FunctionCast(wrapTGLSetupDisplayTiming,callbackXE->orgTGLSetupDisplayTiming);
+ if(!timing || !out)return org(fb,timing,out);
+ // The failure path leaves *out untouched: start from the requested timing.
+ memmove(out,timing,0xa0);
+ const auto ddi=tglInternalPanelDDI(fb);
+ if(ddi>1)return org(fb,timing,out);
+ uint8_t copy[0xa0];
+ memcpy(copy,timing,sizeof(copy));
+ const auto before=*reinterpret_cast<uint16_t *>(copy+0x8A);
+ uint64_t clock;uint32_t rate,lanes;
+ const auto depth=tglFitLinkDepth(copy,ddi,clock,rate,lanes);
+ memcpy(out,copy,sizeof(copy));
+ org(fb,copy,out);
+ const auto htotal=*reinterpret_cast<uint32_t *>(static_cast<uint8_t *>(out)+0x40)+*reinterpret_cast<uint32_t *>(static_cast<uint8_t *>(out)+0x44);
+ uint64_t record[]={ddi,clock/1000,before,depth,rate,lanes,htotal};
+ IORegistryEntry::getRegistryRoot()->setProperty("WEXBlade18SetupTimingLast",record,sizeof(record));
+}
+
+static uint32_t tglValidateLog[64][6] {};
+static uint32_t tglValidateCount {};
+uint32_t XE::wrapTGLValidateTiming(void *fb,void *timing,uint64_t size) {
+ const auto r=FunctionCast(wrapTGLValidateTiming,callbackXE->orgTGLValidateTiming)(fb,timing,size);
+ // The argument is an IOFBDisplayModeDescription (0xcc): IODisplayModeInformation
+ // (refresh at +0x8, 16.16), IOTimingInformation at +0x24, its V2 timing at +0x2c
+ // (donor copies +0x54/+0x5c/+0x64 as the V2 pixel clocks at +0x28/+0x30/+0x38).
+ if(timing && size==0xcc) {
+  auto t=static_cast<uint8_t *>(timing);
+  const auto n=__atomic_fetch_add(&tglValidateCount,1,__ATOMIC_RELAXED);
+  auto &e=tglValidateLog[n%64];
+  e[0]=n+1;e[1]=uint32_t(*reinterpret_cast<uint64_t *>(t+0x2c+0x28)/1000);
+  e[2]=*reinterpret_cast<uint32_t *>(t+0x2c+0x40)|(uint32_t(*reinterpret_cast<uint16_t *>(t+0x2c+0x8A))<<16);
+  e[3]=*reinterpret_cast<uint32_t *>(t+0x2c+0x50);
+  e[4]=*reinterpret_cast<uint32_t *>(t+0x8);e[5]=r;
+  IORegistryEntry::getRegistryRoot()->setProperty("WEXBlade18ValidateLog",tglValidateLog,sizeof(tglValidateLog));
+ }
+ return r;
+}
+
+static uint32_t tglEDPHDRState {}, tglEDPHDRCount {};
+uint32_t XE::wrapTGLPathSetMode(void *controller,void *fb,void *path,const void *timing) {
+ auto self=callbackXE;
+ const auto r=FunctionCast(wrapTGLPathSetMode,self->orgTGLPathSetMode)(controller,fb,path,timing);
+ if(!path || !timing || !self->tglConfigureSDPs || !self->tglSetDRMDIP)return r;
+ const auto ddi=tglPanelDepthPort(*reinterpret_cast<void **>(static_cast<uint8_t *>(path)+0x3648));
+ if(ddi>1)return r;
+ auto t=static_cast<const uint8_t *>(timing);
+ const auto dyn=*reinterpret_cast<const uint16_t *>(t+0x8E);
+ const bool hdr=dyn==2 || dyn==0x10;
+ uint32_t action=0;
+ if(hdr) {
+  FunctionCast(wrapTGLPathSetMode,self->tglConfigureSDPs)(controller,fb,path,timing);
+  tglEDPHDRState=1;action=1;
+ } else {
+  // enableDRMDIPforDP(fb, path, 0): fillDRMDIP writes EOTF 0 (traditional SDR).
+  reinterpret_cast<uint32_t (*)(void *,void *,void *,uint32_t)>(self->tglSetDRMDIP)(controller,fb,path,0);
+  action=tglEDPHDRState?2:3;tglEDPHDRState=0;
+ }
+ uint32_t record[]={++tglEDPHDRCount,ddi,*reinterpret_cast<const uint16_t *>(t+0x88),*reinterpret_cast<const uint16_t *>(t+0x8A),
+  *reinterpret_cast<const uint16_t *>(t+0x8C),dyn,action,r};
+ IORegistryEntry::getRegistryRoot()->setProperty("WEXBlade18EDPHDRLast",record,sizeof(record));
+ return r;
+}
+
 void XE::wrapTGLModeTiming(void *controller,void *fb,void *timing) {
  FunctionCast(wrapTGLModeTiming,callbackXE->orgTGLModeTiming)(controller,fb,timing);
  auto b=static_cast<uint8_t *>(fb);auto t=static_cast<uint8_t *>(timing);
@@ -18961,7 +19275,14 @@ void XE::wrapTGLModeTiming(void *controller,void *fb,void *timing) {
  auto &depth=*reinterpret_cast<uint16_t *>(t+0x8A);
  const auto before=depth;
  depth=TGLPanelDepth::clamp(encoding,before,maximum);
- uint64_t record[]={ddi,maximum,encoding,before,depth};
+ // Blade 18 local patch: the donor keeps the EDID depth even when the mode
+ // does not fit the eDP link (10 bpc 2560x1600@120 needs 17.6 Gbit/s, the
+ // panel's HBR2 x4 carries 17.28). Step the RGB depth down until it fits,
+ // like i915's bpp reduction. 8b/10b: payload = rate * lanes * 0.8.
+ const uint16_t fitted=depth;
+ uint64_t clock;uint32_t rate,lanes;
+ tglFitLinkDepth(t,ddi,clock,rate,lanes);
+ uint64_t record[]={ddi,maximum,encoding,before,depth,clock/1000,rate,lanes,fitted};
  IORegistryEntry::getRegistryRoot()->setProperty("TGLPanelDepthLast",record,sizeof(record));
 }
 
@@ -18972,6 +19293,30 @@ uint32_t XE::wrapTGLPortDDC(void *port, uint32_t block, uint8_t *data, bool forc
 	const auto r = FunctionCast(wrapTGLPortDDC, callbackXE->orgTGLPortDDC)(port, block, data, force);
 	tglTrace(1, id, true, block, force, r, 0);
 	cachePanelDepth(port,block,data,r);
+	// Blade 18 local patch: the panel's base EDID only lists 60 Hz (120 Hz
+	// comes from an extension). The framebuffer builds its mode list from this
+	// native read, so a /Library/Displays override never reaches it. Replace
+	// the 0xFE text descriptor with the 60 Hz timing at 1.5x pixel clock (90 Hz).
+	if (r == 0 && data && block == 1 && tglPanelDepthPort(port) <= 1 &&
+	    !checkKernelArgument("-wex-no-90hz")) {
+		static const uint8_t header[]={0,255,255,255,255,255,255,0};
+		unsigned sum=0;for(unsigned i=0;i<128;++i)sum+=data[i];
+		const unsigned base=(unsigned(data[55])<<8)|data[54];
+		const unsigned hTotal=(data[56]|((data[58]&0xf0U)<<4))+(data[57]|((data[58]&0x0fU)<<8));
+		const unsigned vTotal=(data[59]|((data[61]&0xf0U)<<4))+(data[60]|((data[61]&0x0fU)<<8));
+		// DTD0 must be a ~60 Hz timing (pixel clock in 10 kHz units).
+		const uint64_t refresh=hTotal&&vTotal?uint64_t(base)*10000ULL*100/(uint64_t(hTotal)*vTotal):0;
+		int slot=-1;
+		for(unsigned i=1;i<4;++i){auto d=data+54+18*i;if(!d[0]&&!d[1]&&!d[2]&&d[3]==0xfe){slot=int(i);break;}}
+		if(!memcmp(data,header,8) && !(sum&255) && base && refresh>=5950 && refresh<=6050 && slot>0 && (base*3)/2<=0xffff) {
+			auto d=data+54+18*slot;
+			memcpy(d,data+54,18);
+			const unsigned clk=(base*3)/2;d[0]=uint8_t(clk&0xff);d[1]=uint8_t(clk>>8);
+			unsigned c=0;for(unsigned i=0;i<127;++i)c+=data[i];
+			data[127]=uint8_t((256-(c&255))&255);
+			IORegistryEntry::getRegistryRoot()->setProperty("WEXBlade18EDID90Hz",uint64_t(slot),32);
+		}
+	}
 	if (r == 0 && data && (block == 1 || block == 2)) {
 		char key[40]; snprintf(key, sizeof(key), "TGLWEGPort%uDDC%s", id, block == 1 ? "Base" : "Extension");
 		IORegistryEntry::getRegistryRoot()->setProperty(key, data, 128);
diff --git a/WhateverXe/kern_xe.hpp b/WhateverXe/kern_xe.hpp
index f37e212..50867e8 100644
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
@@ -546,6 +553,9 @@ private:
 	mach_vm_address_t orgTGLScanoutAllocate {}, orgTGLScanoutSetup {}, orgTGLPlaneUpdate {}, orgTGLAperture {};
 	mach_vm_address_t orgTGLPlaneSetup {}, orgTGLColorMode {}, orgTGLPixelInfo {};
 	mach_vm_address_t orgTGLModeTiming {};
+	mach_vm_address_t orgTGLSetupDisplayTiming {};
+	mach_vm_address_t orgTGLValidateTiming {};
+	mach_vm_address_t orgTGLPathSetMode {}, tglConfigureSDPs {}, tglSetDRMDIP {};
 	mach_vm_address_t orgTGLRetainedMode {}, tglRetainedModeCaller {};
 	static bool selectTGLBootDepth(bool update, void *controller, void *fb, void *path, void *params, const void *timing, void *scaler);
 	static bool wrapTGLRetainedMode(void *, void *, void *, void *, const void *, void *);
@@ -576,6 +586,10 @@ private:
 	static bool prepareDisplay12RGBMode(void *controller,void *path,uint32_t *mode,bool retained);
 	static uint32_t tglPanelDepthPort(void *port);
 	static void wrapTGLModeTiming(void *controller,void *fb,void *timing);
+	static void wrapTGLSetupDisplayTiming(void *fb,const void *timing,void *out);
+	static uint32_t wrapTGLValidateTiming(void *fb,void *timing,uint64_t size);
+	static uint32_t wrapTGLPathSetMode(void *controller,void *fb,void *path,const void *timing);
+	static uint32_t tglInternalPanelDDI(void *fb);
 	mach_vm_address_t orgTGLGamma10 {}, orgTGLRegisterWrite {}, orgTGLFastRegisterWrite {};
 	static void wrapTGLGamma10(void *path, void *transaction, uint32_t control);
 	static void wrapTGLRegisterWrite(void *access, unsigned long reg, uint32_t value);
PATCH
git apply ../blade18.patch && echo "패치 적용됨"

python3 tools/build.py --release

K=$(find build -name WhateverXe.kext -maxdepth 3 | head -1)
[ -n "$K" ] || { echo "빌드 결과 kext를 못 찾았어요"; exit 1; }
rm -rf "$OUT" && mkdir -p "$OUT" && cp -R "$K" "$OUT/"
cp ../blade18.patch "$OUT/"
echo "완료: $OUT/WhateverXe.kext"
shasum -a 256 "$OUT/WhateverXe.kext/Contents/MacOS/WhateverXe"
