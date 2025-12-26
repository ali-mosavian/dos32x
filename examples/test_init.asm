; test_init.asm - Test D32 initialization
;
; Standalone COM file that tests DPMI and runtime loading.
;
; Build: nasm -f bin -o test_init.com examples/test_init.asm

[BITS 16]
[ORG 0x100]

section .text

start:
    ; Shrink memory block to release memory for DPMI
    push cs
    pop es
    mov bx, 256             ; 4KB in paragraphs 
    mov ah, 0x4A
    int 0x21
    ; Ignore errors
    
    ; Print banner
    mov dx, msg_banner
    mov ah, 9
    int 0x21
    
    ; Detect DPMI
    mov dx, msg_dpmi
    mov ah, 9
    int 0x21
    
    mov ax, 0x1687
    int 0x2F
    or ax, ax
    jnz .no_dpmi
    
    ; Save DPMI info
    mov [dpmi_flags], bx
    mov [dpmi_para], si
    mov [dpmi_entry], di
    mov [dpmi_entry+2], es
    
    ; Print DPMI info
    mov dx, msg_dpmi_ok
    mov ah, 9
    int 0x21
    
    ; Print flags
    mov dx, msg_flags
    mov ah, 9
    int 0x21
    mov ax, [dpmi_flags]
    call print_hex16
    mov dx, msg_crlf
    mov ah, 9
    int 0x21
    
    ; Print para
    mov dx, msg_para
    mov ah, 9
    int 0x21
    mov ax, [dpmi_para]
    call print_hex16
    mov dx, msg_crlf
    mov ah, 9
    int 0x21
    
    ; Print entry
    mov dx, msg_entry
    mov ah, 9
    int 0x21
    mov ax, [dpmi_entry+2]
    call print_hex16
    mov dl, ':'
    mov ah, 2
    int 0x21
    mov ax, [dpmi_entry]
    call print_hex16
    mov dx, msg_crlf
    mov ah, 9
    int 0x21
    
    ; Check 32-bit support
    test word [dpmi_flags], 1
    jz .no_32bit
    
    ; Allocate private data if needed
    mov bx, [dpmi_para]
    test bx, bx
    jz .no_private
    
    mov dx, msg_alloc
    mov ah, 9
    int 0x21
    
    ; Allocate memory for private data
    mov bx, [dpmi_para]
    mov ah, 0x48
    int 0x21
    jc .alloc_fail
    mov [private_seg], ax
    
    ; Print allocated segment
    push ax
    mov dx, msg_got_seg
    mov ah, 9
    int 0x21
    pop ax
    push ax
    call print_hex16
    mov dx, msg_crlf
    mov ah, 9
    int 0x21
    pop ax
    
    ; Set ES to private data segment
    mov es, ax
    jmp .have_private
    
.no_private:
    ; No private data needed - ES = CS
    push cs
    pop es
    mov dx, msg_no_priv
    mov ah, 9
    int 0x21
    
.have_private:
    ; Enter protected mode - save ES for later
    mov [saved_es], es
    
    mov dx, msg_enter_pm
    mov ah, 9
    int 0x21
    
    ; Print ES value for debugging
    mov dx, msg_es_val
    mov ah, 9
    int 0x21
    mov ax, [saved_es]
    call print_hex16
    mov dx, msg_crlf
    mov ah, 9
    int 0x21
    
    ; Restore ES for DPMI entry
    mov es, [saved_es]
    
    ; Request 32-bit client (AX=1) - CWSDPMI only supports 32-bit
    mov ax, 1               ; 32-bit client
    call far [dpmi_entry]
    jc .pm_fail
    
    ; Now in 16-bit PM!
    mov dx, msg_pm_ok
    mov ah, 9
    int 0x21
    
    ; Try to open RUNTIME.BIN using DOS file I/O
    mov dx, msg_open
    mov ah, 9
    int 0x21
    
    ; Open file for reading
    mov ax, 0x3D00
    mov dx, runtime_file
    int 0x21
    jc .open_fail
    mov [file_handle], ax
    
    mov dx, msg_open_ok
    mov ah, 9
    int 0x21
    
    ; Get file size
    mov bx, [file_handle]
    mov ax, 0x4202
    xor cx, cx
    xor dx, dx
    int 0x21
    jc .size_fail
    
    mov [file_size], ax
    mov [file_size+2], dx
    
    mov ax, 0x4200
    xor cx, cx
    xor dx, dx
    int 0x21
    
    mov dx, msg_size_ok
    mov ah, 9
    int 0x21
    
    mov ax, [file_size]
    call print_dec16
    
    mov dx, msg_bytes
    mov ah, 9
    int 0x21
    
    mov bx, [file_handle]
    mov ah, 0x3E
    int 0x21
    
    mov dx, msg_success
    mov ah, 9
    int 0x21
    
    mov ax, 0x4C00
    int 0x21

; Error handlers
.no_dpmi:
    mov dx, msg_no_dpmi
    jmp .error

.no_32bit:
    mov dx, msg_no_32bit
    jmp .error

.alloc_fail:
    mov dx, msg_alloc_fail
    jmp .error

.pm_fail:
    mov dx, msg_pm_fail
    jmp .error

.open_fail:
    mov dx, msg_open_fail
    jmp .error

.size_fail:
    mov dx, msg_size_fail
    jmp .error

.error:
    mov ah, 9
    int 0x21
    mov ax, 0x4C01
    int 0x21

; Print 16-bit hex in AX
print_hex16:
    push ax
    push cx
    push dx
    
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
    mov dl, al
    mov ah, 2
    int 0x21
    pop ax
    loop .hex_loop
    
    pop dx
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
    pop dx
    add dl, '0'
    mov ah, 2
    int 0x21
    dec bx
    jnz .print_loop
    
    pop dx
    pop cx
    pop bx
    pop ax
    ret

section .data

msg_banner:     db "=== D32 Init Test ===", 13, 10, '$'
msg_dpmi:       db "Detecting DPMI...", 13, 10, '$'
msg_dpmi_ok:    db "  DPMI found", 13, 10, '$'
msg_flags:      db "  Flags: ", '$'
msg_para:       db "  Private paras: ", '$'
msg_entry:      db "  Entry: ", '$'
msg_crlf:       db 13, 10, '$'
msg_alloc:      db "  Allocating private data...", 13, 10, '$'
msg_got_seg:    db "  Got segment: ", '$'
msg_no_priv:    db "  No private data needed", 13, 10, '$'
msg_enter_pm:   db "Entering PM...", 13, 10, '$'
msg_es_val:     db "  ES=", '$'
msg_pm_ok:      db "  In 16-bit PM!", 13, 10, '$'
msg_open:       db "Opening RUNTIME.BIN...", 13, 10, '$'
msg_open_ok:    db "  File opened", 13, 10, '$'
msg_size_ok:    db "  Size: ", '$'
msg_bytes:      db " bytes", 13, 10, '$'
msg_success:    db "=== TEST PASSED ===", 13, 10, '$'

msg_no_dpmi:    db "ERROR: No DPMI host", 13, 10, '$'
msg_no_32bit:   db "ERROR: No 32-bit DPMI", 13, 10, '$'
msg_alloc_fail: db "ERROR: Memory alloc failed", 13, 10, '$'
msg_pm_fail:    db "ERROR: PM entry failed", 13, 10, '$'
msg_open_fail:  db "ERROR: Cannot open RUNTIME.BIN", 13, 10, '$'
msg_size_fail:  db "ERROR: Cannot get file size", 13, 10, '$'

runtime_file:   db "RUNTIME.BIN", 0

dpmi_flags:     dw 0
dpmi_para:      dw 0
dpmi_entry:     dd 0
private_seg:    dw 0
saved_es:       dw 0
file_handle:    dw 0
file_size:      dd 0
