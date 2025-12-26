; =============================================================================
; debug32.asm - 32-bit Protected Mode Debug Output via COM1
; =============================================================================
;
; Serial port debug logging for 32-bit protected mode code. Output goes to
; COM1 (0x3F8) which DOSBox-X can redirect to a file via:
;   serial1=file:serial_debug.log
;
; Usage with macros (C-style):
;   DEBUG32_PUTS msg_hello        ; Print string (flat address in arg)
;   DEBUG32_PUTC 'X'              ; Print single character
;   DEBUG32_HEX32 eax             ; Print 32-bit register as hex
;   DEBUG32_HEX16 ax              ; Print 16-bit register as hex
;   DEBUG32_HEX8 al               ; Print 8-bit register as hex
;   DEBUG32_CRLF                  ; Print newline
;   DEBUG32_MARKER 'A', eax       ; Print [A:XXXXXXXX] marker with 32-bit value
;   DEBUG32_PTR esi               ; Print pointer as hex
;
; For C code integration, also provides:
;   void debug32_puts(const char *str);
;   void debug32_putc(char c);
;   void debug32_hex32(uint32_t val);
;   void debug32_hex16(uint16_t val);
;   void debug32_hex8(uint8_t val);
;   void debug32_crlf(void);
;
; =============================================================================

%ifndef DEBUG32_ASM
%define DEBUG32_ASM

[BITS 32]

; -----------------------------------------------------------------------------
; Configuration
; -----------------------------------------------------------------------------

COM1_DATA_32   equ 0x3F8
COM1_STATUS_32 equ 0x3FD

; -----------------------------------------------------------------------------
; Macros - C-style calling interface for assembly
; All macros are conditional on D32_DEBUG being defined
; -----------------------------------------------------------------------------

%ifdef D32_DEBUG

; Print null-terminated string (flat address)
; Usage: DEBUG32_PUTS label  or  DEBUG32_PUTS esi
%macro DEBUG32_PUTS 1
    push esi
  %ifid %1
    %if %1 != esi
    mov esi, %1
    %endif
  %else
    mov esi, %1
  %endif
    call _debug32_puts
    pop esi
%endmacro

; Print single character
; Usage: DEBUG32_PUTC 'X'  or  DEBUG32_PUTC al
%macro DEBUG32_PUTC 1
    push eax
  %ifnum %1
    mov al, %1
  %elifid %1
    %if %1 != al
    movzx eax, %1
    %endif
  %else
    mov al, %1
  %endif
    call _debug32_putc
    pop eax
%endmacro

; Print 32-bit value as hex
; Usage: DEBUG32_HEX32 eax  or  DEBUG32_HEX32 [ebp+8]
%macro DEBUG32_HEX32 1
    push eax
  %ifid %1
    %if %1 != eax
    mov eax, %1
    %endif
  %else
    mov eax, %1
  %endif
    call _debug32_hex32
    pop eax
%endmacro

; Print 16-bit value as hex
; Usage: DEBUG32_HEX16 ax  or  DEBUG32_HEX16 bx
%macro DEBUG32_HEX16 1
    push eax
  %ifid %1
    movzx eax, %1
  %else
    movzx eax, word %1
  %endif
    call _debug32_hex16
    pop eax
%endmacro

; Print 8-bit value as hex
; Usage: DEBUG32_HEX8 al  or  DEBUG32_HEX8 bl
%macro DEBUG32_HEX8 1
    push eax
  %ifid %1
    movzx eax, %1
  %else
    movzx eax, byte %1
  %endif
    call _debug32_hex8
    pop eax
%endmacro

; Print CR+LF
%macro DEBUG32_CRLF 0
    call _debug32_crlf
%endmacro

; Print marker with 32-bit value: [X:YYYYYYYY]
; Usage: DEBUG32_MARKER 'A', eax
%macro DEBUG32_MARKER 2
    push eax
    mov al, '['
    call _debug32_putc
    mov al, %1
    call _debug32_putc
    mov al, ':'
    call _debug32_putc
  %ifid %2
    %if %2 != eax
    mov eax, %2
    %endif
  %else
    mov eax, %2
  %endif
    call _debug32_hex32
    mov al, ']'
    call _debug32_putc
    pop eax
%endmacro

; Print pointer (same as HEX32 but semantic)
%macro DEBUG32_PTR 1
    DEBUG32_HEX32 %1
%endmacro

; Print labeled 32-bit value: "label=XXXXXXXX "
%macro DEBUG32_VAL 2
    DEBUG32_PUTS %%str
    DEBUG32_PUTC '='
    DEBUG32_HEX32 %2
    DEBUG32_PUTC ' '
    jmp %%done
%%str: db %1, 0
%%done:
%endmacro

%else ; D32_DEBUG not defined - empty macros

%macro DEBUG32_PUTS 1
%endmacro

%macro DEBUG32_PUTC 1
%endmacro

%macro DEBUG32_HEX32 1
%endmacro

%macro DEBUG32_HEX16 1
%endmacro

%macro DEBUG32_HEX8 1
%endmacro

%macro DEBUG32_CRLF 0
%endmacro

%macro DEBUG32_MARKER 2
%endmacro

%macro DEBUG32_PTR 1
%endmacro

%macro DEBUG32_VAL 2
%endmacro

%endif ; D32_DEBUG

; -----------------------------------------------------------------------------
; Implementation - Low-level functions (32-bit, only if D32_DEBUG)
; -----------------------------------------------------------------------------

%ifdef D32_DEBUG

; Wait for transmitter ready, send character in AL
; Clobbers: nothing (preserves all registers)
_debug32_putc:
    push eax
    push edx
    
    mov ah, al                  ; Save character
    
    ; Wait for transmitter holding register empty (bit 5)
    mov dx, COM1_STATUS_32
.wait:
    in al, dx
    test al, 0x20
    jz .wait
    
    ; Send character
    mov dx, COM1_DATA_32
    mov al, ah
    out dx, al
    
    pop edx
    pop eax
    ret

; Print null-terminated string from ESI (flat address)
; Clobbers: nothing
_debug32_puts:
    push eax
    push esi
.loop:
    lodsb
    test al, al
    jz .done
    cmp al, 10                  ; LF?
    jne .not_lf
    push eax
    mov al, 13                  ; Send CR before LF
    call _debug32_putc
    pop eax
.not_lf:
    call _debug32_putc
    jmp .loop
.done:
    pop esi
    pop eax
    ret

; Print AL as 2-digit hex
; Clobbers: nothing
_debug32_hex8:
    push eax
    push ecx
    
    mov cl, al                  ; Save byte
    
    ; High nibble
    shr al, 4
    call _debug32_nibble
    
    ; Low nibble
    mov al, cl
    and al, 0x0F
    call _debug32_nibble
    
    pop ecx
    pop eax
    ret

_debug32_nibble:
    cmp al, 10
    jb .decimal
    add al, 'A' - 10
    jmp _debug32_putc
.decimal:
    add al, '0'
    jmp _debug32_putc

; Print AX as 4-digit hex
; Clobbers: nothing
_debug32_hex16:
    push eax
    
    xchg al, ah                 ; High byte first
    call _debug32_hex8
    xchg al, ah                 ; Low byte
    call _debug32_hex8
    
    pop eax
    ret

; Print EAX as 8-digit hex
; Clobbers: nothing
_debug32_hex32:
    push eax
    
    rol eax, 8                  ; Byte 3 (highest)
    call _debug32_hex8
    rol eax, 8                  ; Byte 2
    call _debug32_hex8
    rol eax, 8                  ; Byte 1
    call _debug32_hex8
    rol eax, 8                  ; Byte 0 (lowest)
    call _debug32_hex8
    
    pop eax
    ret

; Print CR+LF
; Clobbers: nothing
_debug32_crlf:
    push eax
    mov al, 13
    call _debug32_putc
    mov al, 10
    call _debug32_putc
    pop eax
    ret

; -----------------------------------------------------------------------------
; C-callable wrappers (cdecl calling convention)
; These can be called from C code in the runtime
; -----------------------------------------------------------------------------

; void debug32_puts(const char *str);
global _debug32_puts_c
_debug32_puts_c:
    push ebp
    mov ebp, esp
    push esi
    
    mov esi, [ebp+8]            ; str argument
    call _debug32_puts
    
    pop esi
    pop ebp
    ret

; void debug32_putc(char c);
global _debug32_putc_c
_debug32_putc_c:
    push ebp
    mov ebp, esp
    
    mov al, [ebp+8]             ; c argument
    call _debug32_putc
    
    pop ebp
    ret

; void debug32_hex32(uint32_t val);
global _debug32_hex32_c
_debug32_hex32_c:
    push ebp
    mov ebp, esp
    
    mov eax, [ebp+8]            ; val argument
    call _debug32_hex32
    
    pop ebp
    ret

; void debug32_hex16(uint16_t val);
global _debug32_hex16_c
_debug32_hex16_c:
    push ebp
    mov ebp, esp
    
    movzx eax, word [ebp+8]     ; val argument
    call _debug32_hex16
    
    pop ebp
    ret

; void debug32_hex8(uint8_t val);
global _debug32_hex8_c
_debug32_hex8_c:
    push ebp
    mov ebp, esp
    
    movzx eax, byte [ebp+8]     ; val argument
    call _debug32_hex8
    
    pop ebp
    ret

; void debug32_crlf(void);
global _debug32_crlf_c
_debug32_crlf_c:
    call _debug32_crlf
    ret

%endif ; D32_DEBUG

%endif ; DEBUG32_ASM

