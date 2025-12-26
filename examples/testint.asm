; testint.asm - Test INT D3h API responsiveness
; 
; This program tests if the D32 TSR is installed and responsive.
; It calls INT D3h with AH=FEh (ping) and checks the response.
;
; Build: nasm -f bin -o testint.com testint.asm
; Run: First run D32LOAD.COM to install TSR, then run TESTINT.COM

[BITS 16]
[ORG 0x100]

start:
    ; Print header
    mov dx, msg_header
    mov ah, 0x09
    int 0x21
    
    ; Check if D32 TSR is installed
    ; Look for signature at INT D3h vector - 4 bytes
    mov ax, 0x35D3          ; Get INT D3h vector
    int 0x21                ; Returns ES:BX = handler address
    
    ; Check for "D32!" signature 4 bytes before handler
    mov di, bx
    sub di, 4
    cmp dword [es:di], 'D32!'
    jne .not_installed
    
    ; TSR is installed, try ping
    mov dx, msg_installed
    mov ah, 0x09
    int 0x21
    
    ; Call INT D3h with AH=FEh (ping)
    mov ah, 0xFE
    int 0xD3
    
    ; Check response - should return 0xD332 in AX
    cmp ax, 0xD332
    jne .ping_failed
    
    ; Ping successful
    mov dx, msg_ping_ok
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

.ping_failed:
    ; Print what we got
    push ax
    mov dx, msg_ping_fail
    mov ah, 0x09
    int 0x21
    
    ; Print hex value we received
    pop ax
    call print_hex
    
    mov dx, msg_newline
    mov ah, 0x09
    int 0x21
    
    mov ax, 0x4C02
    int 0x21

; ============================================================================
; Print AX as hex
; ============================================================================
print_hex:
    push ax
    push bx
    push cx
    push dx
    
    mov cx, 4               ; 4 hex digits
    mov bx, ax              ; Value to print
    
.hex_loop:
    rol bx, 4               ; Rotate left to get next nibble
    mov al, bl
    and al, 0x0F            ; Mask lower nibble
    
    cmp al, 10
    jb .digit
    add al, 'A' - 10
    jmp .print_char
.digit:
    add al, '0'
.print_char:
    mov dl, al
    mov ah, 0x02            ; Print character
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
msg_header:      db "D32 INT D3h Test", 13, 10
                 db "================", 13, 10, '$'
msg_installed:   db "D32 TSR detected.", 13, 10
                 db "Sending ping (AH=FEh)...", 13, 10, '$'
msg_not_installed: db "ERROR: D32 TSR not installed.", 13, 10
                   db "Run D32LOAD.COM first (without args).", 13, 10, '$'
msg_ping_ok:     db "Ping successful! TSR is responsive.", 13, 10, '$'
msg_ping_fail:   db "Ping failed. Response: $"
msg_newline:     db 13, 10, '$'

