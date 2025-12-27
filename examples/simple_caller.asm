; Simple DOS32X caller test - just init and exit
; Uses INT 10h for PM-safe printing
;
; Build: nasm -f bin -Irt/ -Iinclude/ simple_caller.asm -o simple_caller.com

[BITS 16]
[ORG 0x100]

start:
    ; Shrink memory for DPMI
    mov bx, program_end
    sub bx, start
    add bx, 0x100 + 0x400
    shr bx, 4
    add bx, 0x20
    push cs
    pop es
    mov ah, 0x4A
    int 0x21
    
    ; Print banner using INT 10h
    mov si, sc_banner
    call print_string
    
    mov si, sc_init
    call print_string
    
    ; Initialize DOS32X
    call d32_init
    test ax, ax
    jnz .init_failed
    
    ; Success!
    mov si, sc_ok
    call print_string
    
    ; Exit
    mov ax, 0x4C00
    int 0x21

.init_failed:
    mov si, sc_fail
    call print_string
    ; Print error code
    call print_hex16
    call print_crlf
    mov ax, 0x4C01
    int 0x21

; Print null-terminated string at CS:SI using INT 10h
print_string:
    push ax
    push bx
    push si
.loop:
    cs lodsb
    or al, al
    jz .done
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    jmp .loop
.done:
    pop si
    pop bx
    pop ax
    ret

print_crlf:
    mov al, 13
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    mov al, 10
    int 0x10
    ret

; Print AX in hex
print_hex16:
    push ax
    push cx
    push bx
    mov cx, 4
.loop:
    rol ax, 4
    push ax
    and al, 0x0F
    add al, '0'
    cmp al, '9'
    jbe .digit
    add al, 7
.digit:
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    pop ax
    loop .loop
    pop bx
    pop cx
    pop ax
    ret

; Include dos32xlib
%include "dos32xlib.asm"

section .data
sc_banner: db "Simple DOS32X Test", 13, 10, 0
sc_init:   db "Calling d32_init...", 0
sc_ok:     db "OK!", 13, 10, "=== TEST PASSED ===", 13, 10, 0
sc_fail:   db "FAILED! Error: ", 0

section .bss
program_end:

