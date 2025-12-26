; pm_test.asm - Minimal protected mode entry test
;
; This is the simplest possible test to enter DPMI protected mode
; and return. No bells and whistles.
;
; Build: nasm -f bin -o pm_test.com examples/pm_test.asm

[BITS 16]
[ORG 0x100]

section .text

start:
    ; Shrink memory block to just what we need
    mov ah, 0x4A
    mov bx, 0x1000          ; Keep 64KB
    int 0x21
    
    ; Print start message
    mov ah, 9
    mov dx, msg_start
    int 0x21
    
    ; Detect DPMI host
    mov ax, 0x1687
    int 0x2F
    test ax, ax
    jnz .no_dpmi
    
    ; Save DPMI parameters
    mov [dpmi_entry], di
    mov [dpmi_entry+2], es
    mov [dpmi_para], si
    
    ; Check 32-bit support (bit 0 of BX)
    test bx, 1
    jz .no_32bit
    
    ; Print OK
    mov ah, 9
    mov dx, msg_found
    int 0x21
    
    ; Allocate private data if needed
    mov bx, [dpmi_para]
    test bx, bx
    jz .no_private_needed
    
    ; Allocate BX paragraphs
    mov ah, 0x48
    int 0x21
    jc .alloc_fail
    mov es, ax                  ; ES = private data segment
    jmp .enter_pm
    
.no_private_needed:
    mov ax, cs
    mov es, ax                  ; ES = CS if no private data
    
.enter_pm:
    ; Print entering message
    push es
    mov ah, 9
    mov dx, msg_entering
    int 0x21
    pop es
    
    ; Enter 32-bit protected mode
    mov ax, 1                   ; 32-bit mode
    call far [dpmi_entry]
    jc .pm_fail
    
    ; Now in protected mode!
    mov ah, 9
    mov dx, msg_in_pm
    int 0x21
    
    ; Success - exit
    mov ah, 9
    mov dx, msg_success
    int 0x21
    
    mov ax, 0x4C00
    int 0x21

.no_dpmi:
    mov ah, 9
    mov dx, msg_no_dpmi
    int 0x21
    mov ax, 0x4C01
    int 0x21

.no_32bit:
    mov ah, 9
    mov dx, msg_no_32
    int 0x21
    mov ax, 0x4C02
    int 0x21

.alloc_fail:
    mov ah, 9
    mov dx, msg_alloc_fail
    int 0x21
    mov ax, 0x4C03
    int 0x21

.pm_fail:
    mov ah, 9
    mov dx, msg_pm_fail
    int 0x21
    mov ax, 0x4C04
    int 0x21

section .data

msg_start:      db "PM Test - Minimal DPMI test", 13, 10, '$'
msg_found:      db "DPMI host found (32-bit)", 13, 10, '$'
msg_entering:   db "Entering PM...", 13, 10, '$'
msg_in_pm:      db "In protected mode!", 13, 10, '$'
msg_success:    db "=== SUCCESS ===", 13, 10, '$'
msg_no_dpmi:    db "ERROR: No DPMI host", 13, 10, '$'
msg_no_32:      db "ERROR: 32-bit not supported", 13, 10, '$'
msg_alloc_fail: db "ERROR: Alloc failed", 13, 10, '$'
msg_pm_fail:    db "ERROR: PM entry failed", 13, 10, '$'

dpmi_entry:     dd 0
dpmi_para:      dw 0

