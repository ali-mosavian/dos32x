; loadtest.asm - Test INT D3h Library Loading
; 
; This program tests the D32 TSR's ability to load and unload libraries.
; It calls INT D3h AH=00h to load MATHLIB.D32, then AH=01h to unload it.
;
; Build: nasm -f bin -o loadtest.com loadtest.asm
; Run: First run D32LOAD.COM to install TSR, then run LOADTEST.COM

[BITS 16]
[ORG 0x100]

start:
    ; Print header
    mov dx, msg_header
    mov ah, 0x09
    int 0x21
    
    ; First check if TSR is installed (ping test)
    mov ah, 0xFE
    int 0xD3
    cmp ax, 0xD332
    jne .not_installed
    
    mov dx, msg_tsr_ok
    mov ah, 0x09
    int 0x21
    
    ; Load MATHLIB.D32
    mov dx, msg_loading
    mov ah, 0x09
    int 0x21
    
    ; INT D3h AH=00h: Load library
    ; DS:DX = filename
    mov ah, 0x00
    mov dx, filename
    int 0xD3
    
    ; AX = handle (0 or FFFF = error)
    test ax, ax
    jz .load_failed
    cmp ax, 0xFFFF
    je .load_failed
    
    ; Save handle
    mov [lib_handle], ax
    
    ; Print success
    mov dx, msg_load_ok
    mov ah, 0x09
    int 0x21
    
    ; Print handle value
    mov ax, [lib_handle]
    call print_hex
    mov dx, msg_newline
    mov ah, 0x09
    int 0x21
    
    ; Now unload the library
    mov dx, msg_unloading
    mov ah, 0x09
    int 0x21
    
    ; INT D3h AH=01h: Unload library
    ; BX = handle
    mov ah, 0x01
    mov bx, [lib_handle]
    int 0xD3
    
    ; AX = 0 success
    test ax, ax
    jnz .unload_failed
    
    ; Print success
    mov dx, msg_unload_ok
    mov ah, 0x09
    int 0x21
    
    ; Exit with success
    mov ax, 0x4C00
    int 0x21

.not_installed:
    mov dx, msg_not_installed
    mov ah, 0x09
    int 0x21
    mov ax, 0x4C01
    int 0x21

.load_failed:
    mov dx, msg_load_fail
    mov ah, 0x09
    int 0x21
    mov ax, 0x4C02
    int 0x21

.unload_failed:
    mov dx, msg_unload_fail
    mov ah, 0x09
    int 0x21
    mov ax, 0x4C03
    int 0x21

; ============================================================================
; Print AX as hex
; ============================================================================
print_hex:
    push ax
    push bx
    push cx
    push dx
    
    mov cx, 4
    mov bx, ax
    
.hex_loop:
    rol bx, 4
    mov al, bl
    and al, 0x0F
    
    cmp al, 10
    jb .digit
    add al, 'A' - 10
    jmp .print_char
.digit:
    add al, '0'
.print_char:
    mov dl, al
    mov ah, 0x02
    int 0x21
    
    loop .hex_loop
    
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; ============================================================================
; Data
; ============================================================================
msg_header:      db "D32 Library Load Test", 13, 10
                 db "=====================", 13, 10, '$'
msg_tsr_ok:      db "TSR detected.", 13, 10, '$'
msg_loading:     db "Loading MATHLIB.D32...", 13, 10, '$'
msg_load_ok:     db "Load OK! Handle: $"
msg_unloading:   db "Unloading library...", 13, 10, '$'
msg_unload_ok:   db "Unload OK!", 13, 10, '$'
msg_not_installed: db "ERROR: D32 TSR not installed.", 13, 10, '$'
msg_load_fail:   db "ERROR: Library load failed.", 13, 10, '$'
msg_unload_fail: db "ERROR: Library unload failed.", 13, 10, '$'
msg_newline:     db 13, 10, '$'

filename:        db "MATHLIB.D32", 0
lib_handle:      dw 0

