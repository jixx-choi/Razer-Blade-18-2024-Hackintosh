/*
 * SSDT-HYBRID-DGPU-OFF v2  (Razer Blade 18 2024, RZ09-0509)
 *
 * macOS에서만, 그리고 Intel iGPU(00:02.0)가 보일 때만(= BIOS 그래픽 모드가 Hybrid일 때만)
 * RTX 4080의 PCIe 링크를 내리고 리셋을 건 다음 전원 GPIO를 끈다.
 *
 * 펌웨어의 PEG1.PXP._OFF(SSDT "RplSBUp0")는 macOS에서 로드에 실패한다
 * (정의되지 않은 \_SB.PC00.RP25를 Scope로 참조, AE_NOT_FOUND). 그래서 같은 동작을
 * macOS에서 정상 로드되는 부분만으로 다시 구성했다.
 *   DL23              : SSDT "SaSsdt" \_SB.PC00.PEG1.DL23 (링크 L2/L3 진입)
 *   POFF 의 핵심 동작  : \PIN.ON(RSTG = {P1RE, P1RP})  → PERST# assert
 *                        \PIN.OFF(PWRG = {P1PE, P1PP}) → 전원 GPIO 끔
 *
 * iGPU 판별: GNVS의 IGDS(내장그래픽 활성 플래그). Discrete only 모드에선 0이라 아무것도 안 함.
 * 진단: 성공하면 \_SB.PC00.XHGS 장치가 나타난다(ioreg IOACPIPlane에서 확인).
 */
DefinitionBlock ("", "SSDT", 2, "JIXX", "HYDGOFF", 0x00002000)
{
    External (_SB_.PC00, DeviceObj)
    External (IGDS, FieldUnitObj)
    External (_SB_.PC00.PEG1, DeviceObj)
    External (_SB_.PC00.PEG1.DL23, MethodObj)    // 0 Arguments
    External (_SB_.PC00.LPCB.EC0.ECON, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0.ECUP, FieldUnitObj)
    External (_SB_.PC00.LPCB.EC0.SCPS, FieldUnitObj)
    External (PIN_, PowerResObj)
    External (PIN_.ON__, MethodObj)    // 1 Arguments
    External (PIN_.OFF_, MethodObj)    // 1 Arguments
    External (P1PE, FieldUnitObj)
    External (P1PP, FieldUnitObj)
    External (P1RE, FieldUnitObj)
    External (P1RP, FieldUnitObj)

    Device (\_SB.PC00.XHGO)
    {
        Name (_HID, "XHGO0000")  // _HID: Hardware ID
        Name (DONE, Zero)
        Method (_STA, 0, NotSerialized)  // _STA: Status
        {
            If (_OSI ("Darwin"))
            {
                Return (0x0B)
            }

            Return (Zero)
        }

        Method (_INI, 0, Serialized)  // _INI: Initialize
        {
            If (!_OSI ("Darwin"))
            {
                Return
            }

            If ((\IGDS == Zero))
            {
                Return
            }

            If (!CondRefOf (\PIN.ON))
            {
                Return
            }

            // 1. PCIe 링크를 L2/L3로
            If (CondRefOf (\_SB.PC00.PEG1.DL23))
            {
                \_SB.PC00.PEG1.DL23 ()
            }

            // 2. 펌웨어 POFF와 같은 순서: 리셋 assert → 전원 GPIO off
            Local0 = Package (0x02)
                {
                    Zero,
                    Zero
                }
            Local0 [Zero] = \P1RE
            Local0 [One] = \P1RP
            \PIN.ON (Local0)
            Local1 = Package (0x02)
                {
                    Zero,
                    Zero
                }
            Local1 [Zero] = \P1PE
            Local1 [One] = \P1PP
            \PIN.OFF (Local1)
            If (CondRefOf (\_SB.PC00.LPCB.EC0.ECON))
            {
                If ((\_SB.PC00.LPCB.EC0.ECON == One))
                {
                    If ((\_SB.PC00.LPCB.EC0.ECUP != One))
                    {
                        \_SB.PC00.LPCB.EC0.SCPS &= 0xFD
                    }
                }
            }

            Sleep (0x32)
            DONE = One
        }
    }

    Device (\_SB.PC00.XHGS)
    {
        Name (_HID, "XHGS0000")  // _HID: Hardware ID
        Method (_STA, 0, NotSerialized)  // _STA: Status
        {
            If ((\_SB.PC00.XHGO.DONE == One))
            {
                Return (0x0B)
            }

            Return (Zero)
        }
    }
}
