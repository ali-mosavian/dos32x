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
    ; Keep ~2KB for our program
    mov ax, cs
    mov es, ax
    mov bx, 128             ; 2KB in paragraphs
    mov ah, 0x4A
    int 0x21
    ; Ignore errors - we just need to try
    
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
    
    ; Check 32-bit support
    test bx, 1
    jz .no_32bit
    
    mov dx, msg_dpmi_ok
    mov ah, 9
    int 0x21
    
    ; Allocate private data if needed
    mov bx, [dpmi_para]
    test bx, bx
    jz .no_private
    
    mov ah, 0x48
    int 0x21
    jc .alloc_fail
    mov es, ax              ; ES = private data segment
    
.no_private:
    ; Enter protected mode
    mov dx, msg_enter_pm
    mov ah, 9
    int 0x21
    
    ; ES should already be set to private data segment if needed
    ; If no private data was needed, ES can be anything
    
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
    mov ax, 0x3D00          ; Open for reading
    mov dx, runtime_file
    int 0x21
    jc .open_fail
    mov [file_handle], ax
    
    mov dx, msg_open_ok
    mov ah, 9
    int 0x21
    
    ; Get file size (seek to end)
    mov bx, [file_handle]
    mov ax, 0x4202          ; Seek to end
    xor cx, cx
    xor dx, dx
    int 0x21
    jc .size_fail
    
    ; DX:AX = file size
    mov [file_size], ax
    mov [file_size+2], dx
    
    ; Seek back to start
    mov ax, 0x4200
    xor cx, cx
    xor dx, dx
    int 0x21
    
    mov dx, msg_size_ok
    mov ah, 9
    int 0x21
    
    ; Print file size
    mov ax, [file_size]
    call print_dec16
    
    mov dx, msg_bytes
    mov ah, 9
    int 0x21
    
    ; Close file
    mov bx, [file_handle]
    mov ah, 0x3E
    int 0x21
    
    ; Success!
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

; Print 16-bit decimal number in AX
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
msg_dpmi_ok:    db "  DPMI found (32-bit)", 13, 10, '$'
msg_enter_pm:   db "Entering PM...", 13, 10, '$'
msg_pm_ok:      db "  In 16-bit PM", 13, 10, '$'
msg_open:       db "Opening RUNTIME.BIN...", 13, 10, '$'
msg_open_ok:    db "  File opened", 13, 10, '$'
msg_size:       db "Getting file size...", 13, 10, '$'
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
dpmi_private:   dw 0
file_handle:    dw 0
file_size:      dd 0

end_of_program:
