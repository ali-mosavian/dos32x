; test_init.asm - Test D32 initialization
;
; Standalone COM file that tests DPMI and runtime loading.
; Uses INT 10h (BIOS) for printing to avoid corrupting ES.
;
; Build: nasm -f bin -o test_init.com examples/test_init.asm

[BITS 16]
[ORG 0x100]

section .text

start:
    ; Shrink memory block to release memory for DPMI
    mov bx, program_end
    sub bx, start
    add bx, 0x100           ; Add PSP
    add bx, 0x200           ; Add stack
    shr bx, 4               ; Convert to paragraphs
    add bx, 1               ; Round up
    add bx, 0x10            ; Extra margin
    
    push cs
    pop es
    mov ah, 0x4A
    int 0x21
    ; Ignore errors
    
    ; Print banner
    mov si, msg_banner
    call print_string
    
    ; Detect DPMI
    mov si, msg_dpmi
    call print_string
    
    mov ax, 0x1687
    int 0x2F
    or ax, ax
    jnz .no_dpmi
    
    ; Save DPMI info
    mov [dpmi_flags], bx
    mov [dpmi_para], si
    mov [dpmi_entry], di
    mov [dpmi_entry+2], es
    
    ; Print DPMI found
    mov si, msg_dpmi_ok
    call print_string
    
    ; Print flags
    mov si, msg_flags
    call print_string
    mov ax, [dpmi_flags]
    call print_hex16
    call print_crlf
    
    ; Print para
    mov si, msg_para
    call print_string
    mov ax, [dpmi_para]
    call print_hex16
    call print_crlf
    
    ; Print entry
    mov si, msg_entry
    call print_string
    mov ax, [dpmi_entry+2]
    call print_hex16
    mov al, ':'
    call print_char
    mov ax, [dpmi_entry]
    call print_hex16
    call print_crlf
    
    ; Check 32-bit support
    test word [dpmi_flags], 1
    jz .no_32bit
    
    ; Allocate private data if needed
    mov bx, [dpmi_para]
    test bx, bx
    jz .no_private
    
    mov si, msg_alloc
    call print_string
    
    ; Allocate memory for private data
    mov bx, [dpmi_para]
    mov ah, 0x48
    int 0x21
    jc .alloc_fail
    mov [private_seg], ax
    
    ; Print allocated segment
    mov si, msg_got_seg
    call print_string
    mov ax, [private_seg]
    call print_hex16
    call print_crlf
    
    ; Set ES to private data segment
    mov es, ax
    jmp .have_private
    
.no_private:
    ; No private data needed - ES = CS
    push cs
    pop es
    mov si, msg_no_priv
    call print_string

.have_private:
    ; Enter protected mode
    mov si, msg_enter_pm
    call print_string
    
    ; Request 32-bit client (AX=1) - CWSDPMI only supports 32-bit
    mov ax, 1               ; 32-bit client
    call far [dpmi_entry]
    jc .pm_fail
    
    ; Now in 16-bit PM!
    mov si, msg_pm_ok
    call print_string
    
    ; Allocate LDT descriptors for 32-bit segments
    mov si, msg_alloc_ldt
    call print_string
    
    mov cx, 2               ; 2 descriptors (code + data)
    xor ax, ax              ; DPMI 0x0000 - allocate LDT descriptors
    int 0x31
    jc .ldt_fail
    
    mov [pm_code_sel], ax
    add ax, 8
    mov [pm_data_sel], ax
    
    mov si, msg_ldt_ok
    call print_string
    
    mov ax, [pm_code_sel]
    call print_hex16
    mov al, ' '
    call print_char
    mov ax, [pm_data_sel]
    call print_hex16
    call print_crlf
    
    ; Set up 32-bit data segment (flat 4GB from base 0)
    mov si, msg_setup_data
    call print_string
    
    mov ax, 0x0007          ; Set segment base
    mov bx, [pm_data_sel]
    xor cx, cx              ; Base = 0
    xor dx, dx
    int 0x31
    jc .setup_fail
    
    mov ax, 0x0008          ; Set segment limit
    mov bx, [pm_data_sel]
    mov cx, 0x000F          ; 4GB limit (with granularity)
    mov dx, 0xFFFF
    int 0x31
    jc .setup_fail
    
    mov ax, 0x0009          ; Set access rights
    mov bx, [pm_data_sel]
    mov cx, 0xC0F3          ; 32-bit, big, data, writable, present, DPL=3
    int 0x31
    jc .setup_fail
    
    mov si, msg_data_ok
    call print_string
    
    ; Set up 32-bit code segment (flat 4GB from base 0)
    mov si, msg_setup_code
    call print_string
    
    mov ax, 0x0007          ; Set segment base
    mov bx, [pm_code_sel]
    xor cx, cx
    xor dx, dx
    int 0x31
    jc .setup_fail
    
    mov ax, 0x0008          ; Set segment limit
    mov bx, [pm_code_sel]
    mov cx, 0x000F
    mov dx, 0xFFFF
    int 0x31
    jc .setup_fail
    
    mov ax, 0x0009          ; Set access rights
    mov bx, [pm_code_sel]
    mov cx, 0xC0FB          ; 32-bit, big, code, readable, present, DPL=3
    int 0x31
    jc .setup_fail
    
    mov si, msg_code_ok
    call print_string
    
    mov si, msg_success
    call print_string
    
    mov ax, 0x4C00
    int 0x21

; Error handlers
.no_dpmi:
    mov si, msg_no_dpmi
    jmp .error

.no_32bit:
    mov si, msg_no_32bit
    jmp .error

.alloc_fail:
    mov si, msg_alloc_fail
    jmp .error

.pm_fail:
    mov si, msg_pm_fail
    jmp .error

.ldt_fail:
    mov si, msg_ldt_fail
    jmp .error

.setup_fail:
    mov si, msg_setup_fail
    jmp .error

.error:
    call print_string
    mov ax, 0x4C01
    int 0x21

; ============================================================================
; Print routines using INT 10h (BIOS) - safe, won't corrupt ES
; ============================================================================

; Print null-terminated string at CS:SI
print_string:
    push ax
    push bx
    push si
.loop:
    cs lodsb                ; Load from CS:SI
    or al, al
    jz .done
    mov ah, 0x0E            ; Teletype output
    mov bx, 0x0007          ; Page 0, light gray
    int 0x10
    jmp .loop
.done:
    pop si
    pop bx
    pop ax
    ret

; Print single character in AL
print_char:
    push ax
    push bx
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    pop bx
    pop ax
    ret

; Print CR+LF
print_crlf:
    push ax
    mov al, 13
    call print_char
    mov al, 10
    call print_char
    pop ax
    ret

; Print 16-bit hex in AX
print_hex16:
    push ax
    push cx
    
    mov cx, 4
.hex_loop:
    rol ax, 4
    push ax
    and al, 0x0F
    add al, '0'
    cmp al, '9'
    jbe .hex_digit
    add al, 7
.hex_digit:
    call print_char
    pop ax
    loop .hex_loop
    
    pop cx
    pop ax
    ret

; Print 16-bit decimal in AX
print_dec16:
    push ax
    push bx
    push cx
    push dx
    
    mov cx, 10
    xor bx, bx
    
.div_loop:
    xor dx, dx
    div cx
    push dx
    inc bx
    test ax, ax
    jnz .div_loop
    
.print_loop:
    pop ax
    add al, '0'
    call print_char
    dec bx
    jnz .print_loop
    
    pop dx
    pop cx
    pop bx
    pop ax
    ret

section .data

; Null-terminated strings (not '$'-terminated)
msg_banner:     db "=== D32 Init Test ===", 13, 10, 0
msg_dpmi:       db "Detecting DPMI...", 13, 10, 0
msg_dpmi_ok:    db "  DPMI found", 13, 10, 0
msg_flags:      db "  Flags: ", 0
msg_para:       db "  Private paras: ", 0
msg_entry:      db "  Entry: ", 0
msg_alloc:      db "  Allocating private data...", 13, 10, 0
msg_got_seg:    db "  Got segment: ", 0
msg_no_priv:    db "  No private data needed", 13, 10, 0
msg_enter_pm:   db "Entering PM...", 13, 10, 0
msg_pm_ok:      db "  In 16-bit PM!", 13, 10, 0
msg_alloc_ldt:  db "Allocating LDT descriptors...", 13, 10, 0
msg_ldt_ok:     db "  Selectors: ", 0
msg_setup_data: db "Setting up 32-bit data segment...", 13, 10, 0
msg_data_ok:    db "  Data segment OK", 13, 10, 0
msg_setup_code: db "Setting up 32-bit code segment...", 13, 10, 0
msg_code_ok:    db "  Code segment OK", 13, 10, 0
msg_success:    db "=== TEST PASSED ===", 13, 10, 0

msg_no_dpmi:    db "ERROR: No DPMI host", 13, 10, 0
msg_no_32bit:   db "ERROR: No 32-bit DPMI", 13, 10, 0
msg_alloc_fail: db "ERROR: Memory alloc failed", 13, 10, 0
msg_pm_fail:    db "ERROR: PM entry failed", 13, 10, 0
msg_ldt_fail:   db "ERROR: LDT allocation failed", 13, 10, 0
msg_setup_fail: db "ERROR: Segment setup failed", 13, 10, 0

section .bss

dpmi_flags:     resw 1
dpmi_para:      resw 1
dpmi_entry:     resd 1
private_seg:    resw 1
pm_code_sel:    resw 1
pm_data_sel:    resw 1

program_end:
