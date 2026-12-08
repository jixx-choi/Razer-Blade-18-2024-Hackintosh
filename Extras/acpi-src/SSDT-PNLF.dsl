/*
 * SSDT-PNLF v3 (Windows-safe)  Razer Blade 18 2024
 * 원인: DSDT의 \_SB.PC00.RP15._INI 가 "LNSL = PNLF" 로 NVS 필드 \PNLF 를 접두어 없이 읽는다.
 *       ACPI 이름 검색은 부모 쪽으로 올라가므로 \_SB.PNLF 장치가 있으면 그걸 먼저 찾아
 *       장치 객체를 정수에 넣으려다 실패 → Windows ACPI_BIOS_ERROR(0xA5).
 * 해결: PNLF를 RP15의 조상이 아닌 \_SB.PC00.GFX0 아래로 옮김(acidanthera 최신 샘플과 같은 위치).
 * 원본(Mochen-wu)과 같은 PNLF 장치. 바뀐 점:
 *  - _STA: macOS(_OSI "Darwin")에서만 0x0B, Windows에서는 0 → Windows가 장치를 무시
 *  - _ADR 제거: _HID와 _ADR을 같이 가진 장치는 ACPI 규격 위반이라 Windows가 거부할 수 있음
 */
DefinitionBlock ("", "SSDT", 2, "OCLT", "PNLF", 0x00000003)
{
    External (_SB_.PC00.GFX0, DeviceObj)

    Scope (\_SB.PC00.GFX0)
    {
        Device (PNLF)
        {
            Name (_HID, EisaId ("APP0002"))  // _HID: Hardware ID
            Name (_CID, "backlight")  // _CID: Compatible ID
            Name (_UID, 0x13)  // _UID: Unique ID
            Method (_STA, 0, NotSerialized)  // _STA: Status
            {
                If (_OSI ("Darwin"))
                {
                    Return (0x0B)
                }

                Return (Zero)
            }

            Method (_DSM, 4, NotSerialized)  // _DSM: Device-Specific Method
            {
                If ((Arg2 == Zero))
                {
                    Return (Buffer (One)
                    {
                         0x03
                    })
                }

                Return (Package (0x04)
                {
                    "AAPL,backlight-control",
                    Buffer (0x04)
                    {
                         0x01, 0x00, 0x00, 0x00
                    },

                    "AAPL00,blackscreen-preferences",
                    Buffer (0x04)
                    {
                         0x00, 0x00, 0x00, 0x00
                    }
                })
            }
        }
    }
}
