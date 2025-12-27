; =============================================================================
; debug16.asm - 16-bit Real/Protected Mode Debug Output via COM1
; =============================================================================
;
; Serial port debug logging for 16-bit code. Works in both real mode and
; 16-bit protected mode. Output goes to COM1 (0x3F8) which DOSBox-X can
; redirect to a file via: serial1=file:serial_debug.log
;
; Usage with macros (C-style):
;   DEBUG_PUTS msg_hello          ; Print string at CS:msg_hello
;   DEBUG_PUTC 'X'                ; Print single character
;   DEBUG_HEX16 ax                ; Print 16-bit register as hex
;   DEBUG_HEX8 al                 ; Print 8-bit register as hex
;   DEBUG_CRLF                    ; Print newline
;   DEBUG_MARKER 'A', ax          ; Print [A:XXXX] marker with value
;
; =============================================================================

%ifndef DEBUG16_ASM
%define DEBUG16_ASM

; -----------------------------------------------------------------------------
; Configuration
; -----------------------------------------------------------------------------

COM1_DATA   equ 0x3F8
COM1_STATUS equ 0x3FD

; -----------------------------------------------------------------------------
; Macros - C-style calling interface
; All macros are conditional on D32_DEBUG being defined
; Define D32_DEBUG before including this file to enable debug output
; -----------------------------------------------------------------------------

%ifdef D32_DEBUG

; Print null-terminated string from CS segment
; Usage: DEBUG_PUTS label
%macro DEBUG_PUTS 1
    push si
    mov si, %1
    call _debug16_puts
    pop si
%endmacro

; Print single character
; Usage: DEBUG_PUTC 'X'  or  DEBUG_PUTC al
%macro DEBUG_PUTC 1
    push ax
  %ifnum %1
    mov al, %1
  %elifid %1
    %if %1 != al
    mov al, %1
    %endif
  %else
    mov al, %1
  %endif
    call _debug16_putc
    pop ax
%endmacro

; Print 16-bit value as hex
; Usage: DEBUG_HEX16 ax  or  DEBUG_HEX16 [bp+4]
%macro DEBUG_HEX16 1
    push ax
  %ifid %1
    %if %1 != ax
    mov ax, %1
    %endif
  %else
    mov ax, %1
  %endif
    call _debug16_hex16
    pop ax
%endmacro

; Print 32-bit value as hex
; Usage: DEBUG_HEX32 eax
%macro DEBUG_HEX32 1
    push eax
  %ifid %1
    %if %1 != eax
    mov eax, %1
    %endif
  %else
    mov eax, %1
  %endif
    call _debug16_hex32
    pop eax
%endmacro

; Print 8-bit value as hex
; Usage: DEBUG_HEX8 al  or  DEBUG_HEX8 bl
%macro DEBUG_HEX8 1
    push ax
  %ifid %1
    %if %1 != al
    mov al, %1
    %endif
  %else
    mov al, %1
  %endif
    call _debug16_hex8
    pop ax
%endmacro

; Print CR+LF
%macro DEBUG_CRLF 0
    call _debug16_crlf
%endmacro

; Print marker with value: [X:YYYY]
; Usage: DEBUG_MARKER 'A', ax
%macro DEBUG_MARKER 2
    push ax
    mov al, '['
    call _debug16_putc
    mov al, %1
    call _debug16_putc
    mov al, ':'
    call _debug16_putc
  %ifid %2
    %if %2 != ax
    mov ax, %2
    %endif
  %else
    mov ax, %2
  %endif
    call _debug16_hex16
    mov al, ']'
    call _debug16_putc
    pop ax
%endmacro

; Print labeled value: "label=XXXX "
; Usage: DEBUG_VAL "CS", cs
%macro DEBUG_VAL 2
    DEBUG_PUTS %%str
    DEBUG_PUTC '='
    DEBUG_HEX16 %2
    DEBUG_PUTC ' '
    jmp short %%done
%%str: db %1, 0
%%done:
%endmacro

%else ; D32_DEBUG not defined - empty macros

%macro DEBUG_PUTS 1
%endmacro

%macro DEBUG_PUTC 1
%endmacro

%macro DEBUG_HEX16 1
%endmacro

%macro DEBUG_HEX32 1
%endmacro

%macro DEBUG_HEX8 1
%endmacro

%macro DEBUG_CRLF 0
%endmacro

%macro DEBUG_MARKER 2
%endmacro

%macro DEBUG_VAL 2
%endmacro

%endif ; D32_DEBUG

; -----------------------------------------------------------------------------
; Implementation - Low-level functions (only included if D32_DEBUG)
; -----------------------------------------------------------------------------

%ifdef D32_DEBUG

; Wait for transmitter ready, send character in AL
; Clobbers: nothing (preserves all registers)
_debug16_putc:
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
; Clobbers: nothing
_debug16_puts:
    push ax
    push si
.loop:
    cs lodsb
    test al, al
    jz .done
    cmp al, 10                  ; LF?
    jne .not_lf
    push ax
    mov al, 13                  ; Send CR before LF
    call _debug16_putc
    pop ax
.not_lf:
    call _debug16_putc
    jmp .loop
.done:
    pop si
    pop ax
    ret

; Print AL as 2-digit hex
; Clobbers: nothing
_debug16_hex8:
    push ax
    push cx
    
    mov cl, al                  ; Save byte
    
    ; High nibble
    shr al, 4
    call _debug16_nibble
    
    ; Low nibble
    mov al, cl
    and al, 0x0F
    call _debug16_nibble
    
    pop cx
    pop ax
    ret

_debug16_nibble:
    cmp al, 10
    jb .decimal
    add al, 'A' - 10
    jmp _debug16_putc
.decimal:
    add al, '0'
    jmp _debug16_putc

; Print AX as 4-digit hex
; Clobbers: nothing
_debug16_hex16:
    push ax
    
    xchg al, ah                 ; High byte first
    call _debug16_hex8
    xchg al, ah                 ; Low byte
    call _debug16_hex8
    
    pop ax
    ret

; Print EAX as 8-digit hex
; Clobbers: nothing
_debug16_hex32:
    push eax
    
    ; High word first
    shr eax, 16
    call _debug16_hex16
    
    ; Low word
    pop eax
    push eax
    call _debug16_hex16
    
    pop eax
    ret

; Print CR+LF
; Clobbers: nothing
_debug16_crlf:
    push ax
    mov al, 13
    call _debug16_putc
    mov al, 10
    call _debug16_putc
    pop ax
    ret

%endif ; D32_DEBUG

%endif ; DEBUG16_ASM

