; =============================================================================
; serial_test.asm - Simple COM1 serial port test (Real Mode)
; =============================================================================
;
; Tests serial port output without any DPMI or protected mode complexity.
; Just writes a test message to COM1 and exits.
;
; Build: nasm -f bin -o serial_test.com serial_test.asm
; Test:  In DOSBox-X with serial1=file <path>/serial.log
;
; =============================================================================

[BITS 16]
[ORG 0x100]

COM1_DATA   equ 0x3F8
COM1_STATUS equ 0x3FD

start:
    ; Print to screen
    mov dx, msg_screen
    mov ah, 9
    int 0x21
    
    ; Write test message to serial port
    mov si, msg_serial
    call serial_puts
    
    ; Write some hex values
    mov si, msg_hex_test
    call serial_puts
    
    mov ax, 0xDEAD
    call serial_hex16
    
    mov al, ' '
    call serial_putc
    
    mov ax, 0xBEEF
    call serial_hex16
    
    ; Newline
    call serial_crlf
    
    ; Done message
    mov si, msg_done
    call serial_puts
    
    ; Print success to screen
    mov dx, msg_ok
    mov ah, 9
    int 0x21
    
    ; Exit with code 0
    mov ax, 0x4C00
    int 0x21

; -----------------------------------------------------------------------------
; Serial output functions
; -----------------------------------------------------------------------------

; Wait for transmitter ready, send character in AL
serial_putc:
    push ax
    push dx
    
    mov ah, al                  ; Save character
    
    ; Wait for transmitter holding register empty (bit 5)
    mov dx, COM1_STATUS
.wait:
    in al, dx
    test al, 0x20
    jz .wait
    
    ; Send character
    mov dx, COM1_DATA
    mov al, ah
    out dx, al
    
    pop dx
    pop ax
    ret

; Print null-terminated string from CS:SI
serial_puts:
    push ax
    push si
.loop:
    lodsb
    test al, al
    jz .done
    cmp al, 10                  ; LF?
    jne .not_lf
    mov al, 13                  ; Send CR before LF
    call serial_putc
    mov al, 10
.not_lf:
    call serial_putc
    jmp .loop
.done:
    pop si
    pop ax
    ret

; Print AL as 2-digit hex
serial_hex8:
    push ax
    push cx
    
    mov cl, al
    shr al, 4
    call .nibble
    mov al, cl
    and al, 0x0F
    call .nibble
    
    pop cx
    pop ax
    ret
.nibble:
    cmp al, 10
    jb .dec
    add al, 'A' - 10
    jmp serial_putc
.dec:
    add al, '0'
    jmp serial_putc

; Print AX as 4-digit hex
serial_hex16:
    push ax
    xchg al, ah
    call serial_hex8
    xchg al, ah
    call serial_hex8
    pop ax
    ret

; Print CR+LF
serial_crlf:
    push ax
    mov al, 13
    call serial_putc
    mov al, 10
    call serial_putc
    pop ax
    ret

; -----------------------------------------------------------------------------
; Data
; -----------------------------------------------------------------------------

msg_screen:     db "Serial port test - check serial log file", 13, 10, '$'
msg_ok:         db "Done - serial output sent!", 13, 10, '$'

msg_serial:     db "[SERIAL TEST] Hello from Real Mode!", 10, 0
msg_hex_test:   db "[SERIAL TEST] Hex values: ", 0
msg_done:       db "[SERIAL TEST] Test complete!", 10, 0

