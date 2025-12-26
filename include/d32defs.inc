; D32 Binary Format Definitions for NASM
;
; Include this file in assembly code for D32 format constants

; Magic number: "D32!" in little-endian
D32_MAGIC       equ 0x21323344

; Version
D32_VERSION     equ 1

; Relocation types
D32_R_ABS32     equ 0x01    ; Absolute 32-bit: add load base
D32_R_REL32     equ 0x02    ; PC-relative 32-bit: no fixup needed

; Section indices
D32_SECTION_CODE equ 0
D32_SECTION_DATA equ 1

; Header offsets
D32_HDR_MAGIC       equ 0x00
D32_HDR_VERSION     equ 0x04
D32_HDR_FLAGS       equ 0x06
D32_HDR_CODE_OFF    equ 0x08
D32_HDR_CODE_SIZE   equ 0x0C
D32_HDR_DATA_OFF    equ 0x10
D32_HDR_DATA_SIZE   equ 0x14
D32_HDR_BSS_SIZE    equ 0x18
D32_HDR_ENTRY       equ 0x1C
D32_HDR_RELOC_OFF   equ 0x20
D32_HDR_RELOC_CNT   equ 0x24
D32_HDR_EXPORT_CNT  equ 0x26
D32_HDR_EXPORT_OFF  equ 0x28
D32_HDR_SIZE        equ 0x30    ; Total header size (48 bytes)

; Relocation entry offsets
D32_REL_OFFSET      equ 0x00
D32_REL_TYPE        equ 0x04
D32_REL_SECTION     equ 0x05
D32_REL_SIZE        equ 0x08    ; Size of one relocation entry

; Export entry offsets
D32_EXP_OFFSET      equ 0x00
D32_EXP_NAMELEN     equ 0x04
D32_EXP_NAME        equ 0x08    ; Name starts here

