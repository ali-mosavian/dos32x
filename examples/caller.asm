; D32 Example Caller - Real Mode Application (New API)
;
; This is an example real mode application that demonstrates how to use
; the D32 library to load and call 32-bit library functions.
;
; Build:
;   nasm -f bin caller.asm -o caller.com
;
; Usage:
;   Requires CWSDPMI or other DPMI host
;   Just run caller.com (it initializes D32 internally)

[BITS 16]
[ORG 0x100]

start:
    ; Print banner
    mov dx, msg_banner
    mov ah, 9
    int 0x21
    
    ; Initialize D32 (enters PM, loads runtime)
    mov dx, msg_init
    mov ah, 9
    int 0x21
    
    call d32_init
    test ax, ax
    jnz .init_failed
    
    mov dx, msg_init_ok
    mov ah, 9
    int 0x21
    
    ; Load the math library
    mov dx, msg_loading
    mov ah, 9
    int 0x21
    
    mov dx, mathlib_name
    call d32_load
    
    test ax, ax
    jz .load_failed
    
    mov [lib_handle], ax
    
    mov dx, msg_loaded
    mov ah, 9
    int 0x21
    
    ; Get pointer to 'add' function
    mov dx, msg_getproc
    mov ah, 9
    int 0x21
    
    mov bx, [lib_handle]
    mov dx, add_name
    call d32_get_func
    
    ; DX:AX = callback address
    mov [add_func], ax
    mov [add_func+2], dx
    
    test ax, ax
    jnz .have_add
    test dx, dx
    jnz .have_add
    
    mov dx, msg_getproc_fail
    mov ah, 9
    int 0x21
    jmp .cleanup

.have_add:
    mov dx, msg_got_func
    mov ah, 9
    int 0x21
    
    ; Test: call add(10, 25) - should return 35
    mov dx, msg_calling_add
    mov ah, 9
    int 0x21
    
    ; Push arguments (right to left for cdecl)
    ; Note: 16-bit args are sign-extended to 32-bit by callback handler
    push word 25                ; arg2
    push word 10                ; arg1
    
    ; Far call to the callback
    call far [add_func]
    add sp, 4                   ; Clean up arguments
    
    ; Result is in AX (low 16 bits of EAX)
    mov [result], ax
    
    ; Print result
    mov dx, msg_result
    mov ah, 9
    int 0x21
    mov ax, [result]
    call print_number
    call print_crlf
    
    ; Expected: 35
    cmp word [result], 35
    jne .wrong_result
    
    mov dx, msg_correct
    mov ah, 9
    int 0x21
    jmp .test_multiply

.wrong_result:
    mov dx, msg_wrong
    mov ah, 9
    int 0x21

.test_multiply:
    ; Get pointer to 'multiply' function
    mov dx, msg_getproc_mul
    mov ah, 9
    int 0x21
    
    mov bx, [lib_handle]
    mov dx, multiply_name
    call d32_get_func
    
    mov [mul_func], ax
    mov [mul_func+2], dx
    
    test ax, ax
    jnz .have_mul
    test dx, dx
    jnz .have_mul
    
    mov dx, msg_getproc_fail
    mov ah, 9
    int 0x21
    jmp .cleanup

.have_mul:
    mov dx, msg_got_func
    mov ah, 9
    int 0x21
    
    ; Test: call multiply(7, 8) - should return 56
    mov dx, msg_calling_mul
    mov ah, 9
    int 0x21
    
    push word 8                 ; arg2
    push word 7                 ; arg1
    call far [mul_func]
    add sp, 4
    
    mov [result], ax
    
    mov dx, msg_result
    mov ah, 9
    int 0x21
    mov ax, [result]
    call print_number
    call print_crlf
    
    cmp word [result], 56
    jne .wrong_result2
    
    mov dx, msg_correct
    mov ah, 9
    int 0x21
    jmp .cleanup

.wrong_result2:
    mov dx, msg_wrong
    mov ah, 9
    int 0x21

.cleanup:
    ; Unload the library
    mov dx, msg_unloading
    mov ah, 9
    int 0x21
    
    mov bx, [lib_handle]
    call d32_unload
    
    ; Clean up D32
    call d32_exit
    
    mov dx, msg_done
    mov ah, 9
    int 0x21
    
    ; Exit
    mov ax, 0x4C00
    int 0x21

.init_failed:
    mov dx, msg_init_fail
    mov ah, 9
    int 0x21
    
    ; Print error code
    call print_number
    call print_crlf
    
    mov ax, 0x4C01
    int 0x21

.load_failed:
    mov dx, msg_load_fail
    mov ah, 9
    int 0x21
    call d32_exit
    mov ax, 0x4C01
    int 0x21

; ============================================================================
; Print helpers (using DOS INT 21h)
; ============================================================================

print_crlf:
    push ax
    push dx
    mov dx, msg_crlf
    mov ah, 9
    int 0x21
    pop dx
    pop ax
    ret

; Print 16-bit number in decimal (AX = number)
print_number:
    push ax
    push bx
    push cx
    push dx
    
    mov bx, 10
    xor cx, cx                  ; Digit count
    
    test ax, ax
    jnz .push_digits
    
    ; Handle zero
    mov dl, '0'
    mov ah, 2
    int 0x21
    jmp .done
    
.push_digits:
    test ax, ax
    jz .pop_digits
    xor dx, dx
    div bx                      ; AX = quotient, DX = remainder
    push dx
    inc cx
    jmp .push_digits
    
.pop_digits:
    test cx, cx
    jz .done
    pop dx
    add dl, '0'
    mov ah, 2
    int 0x21
    dec cx
    jmp .pop_digits
    
.done:
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; ============================================================================
; D32 API Stubs (These would be linked from d32lib.obj in a real build)
; For standalone COM file, we include inline implementations
; ============================================================================

; For a standalone COM file, these are stub implementations that use INT D3h
; if the TSR is installed. For proper operation, link with d32lib.obj instead.

d32_init:
    ; Check if D32 TSR is installed (via INT D3h signature check)
    push es
    push bx
    
    mov ax, 0x35D3          ; Get INT D3h vector
    int 0x21
    
    ; Check for "D32!" signature at ES:BX-4
    sub bx, 4
    cmp word [es:bx], 'D3'  ; 0x3344
    jne .no_tsr
    cmp word [es:bx+2], '2!' ; 0x2132
    jne .no_tsr
    
    pop bx
    pop es
    xor ax, ax              ; Success (TSR provides services)
    ret

.no_tsr:
    pop bx
    pop es
    mov ax, 1               ; Error: No DPMI/TSR
    ret

d32_load:
    ; DX = filename
    ; For TSR mode: AH=00h, DX=filename, INT D3h
    push dx
    mov ah, 0x00
    int 0xD3
    pop dx
    ret

d32_get_func:
    ; BX = handle, DX = name
    ; For TSR mode: AH=02h, BX=handle, DX=name, INT D3h -> DX:AX
    mov ah, 0x02
    int 0xD3
    ret

d32_unload:
    ; BX = handle
    ; For TSR mode: AH=01h, BX=handle, INT D3h
    mov ah, 0x01
    int 0xD3
    ret

d32_exit:
    ; No-op for TSR mode
    xor ax, ax
    ret

; ============================================================================
; Data
; ============================================================================

section .data

msg_banner:     db "D32 Caller Demo (Library API)", 13, 10
                db "=============================", 13, 10, '$'

msg_init:       db "Initializing D32...", 13, 10, '$'
msg_init_ok:    db "D32 initialized.", 13, 10, '$'
msg_init_fail:  db "D32 init failed. Error: ", '$'

msg_loading:    db "Loading MATHLIB.D32...", 13, 10, '$'
msg_loaded:     db "Library loaded.", 13, 10, '$'
msg_load_fail:  db "Failed to load library.", 13, 10, '$'

msg_getproc:    db "Getting 'add' function...", 13, 10, '$'
msg_getproc_mul: db "Getting 'multiply' function...", 13, 10, '$'
msg_getproc_fail: db "Function not found.", 13, 10, '$'
msg_got_func:   db "Function found.", 13, 10, '$'

msg_calling_add: db "Calling add(10, 25)...", 13, 10, '$'
msg_calling_mul: db "Calling multiply(7, 8)...", 13, 10, '$'
msg_result:     db "Result: ", '$'
msg_correct:    db "Correct!", 13, 10, '$'
msg_wrong:      db "Wrong!", 13, 10, '$'

msg_unloading:  db "Unloading library...", 13, 10, '$'
msg_done:       db "Done.", 13, 10, '$'

msg_crlf:       db 13, 10, '$'

; Library and function names
mathlib_name:   db "MATHLIB.D32", 0
add_name:       db "add", 0
multiply_name:  db "multiply", 0

section .bss

; Storage
lib_handle:     resw 1
add_func:       resd 1          ; Far pointer (seg:off)
mul_func:       resd 1          ; Far pointer (seg:off)
result:         resw 1
