; D32 Example Caller - Real Mode Application
;
; This is an example real mode application that demonstrates how to use
; the D32 bridge to load and call 32-bit library functions.
;
; Build:
;   nasm -f bin caller.asm -o caller.com
;
; Usage:
;   First run d32load.com to install the TSR
;   Then run caller.com

[BITS 16]
[ORG 0x100]

; D32 API interrupt
D32_INT     equ 0xD3

; D32 API functions (AH values)
D32_LOAD    equ 0x00
D32_UNLOAD  equ 0x01
D32_GETPROC equ 0x02
D32_CALL    equ 0x03

start:
    ; Print banner
    mov si, msg_banner
    call print_string
    
    ; Check if D32 is installed
    call check_d32
    jc .not_installed
    
    mov si, msg_d32_found
    call print_string
    
    ; Load the math library
    mov si, msg_loading
    call print_string
    mov si, mathlib_name
    call print_string
    mov si, msg_crlf
    call print_string
    
    mov ah, D32_LOAD
    mov dx, mathlib_name
    int D32_INT
    
    test ax, ax
    jz .load_failed
    
    mov [lib_handle], ax
    
    mov si, msg_loaded
    call print_string
    
    ; Get pointer to 'add' function
    mov si, msg_getproc
    call print_string
    mov si, add_name
    call print_string
    mov si, msg_crlf
    call print_string
    
    mov ah, D32_GETPROC
    mov bx, [lib_handle]
    mov dx, add_name
    int D32_INT
    
    ; DX:AX = callback address
    mov [add_func], ax
    mov [add_func+2], dx
    
    test ax, ax
    jnz .have_add
    test dx, dx
    jnz .have_add
    
    mov si, msg_getproc_fail
    call print_string
    jmp .cleanup

.have_add:
    mov si, msg_got_func
    call print_string
    
    ; Test: call add(10, 25) - should return 35
    mov si, msg_calling
    call print_string
    
    ; Push arguments (right to left for cdecl)
    push word 25                ; arg2
    push word 10                ; arg1
    
    ; Far call to the callback
    call far [add_func]
    add sp, 4                   ; Clean up arguments
    
    ; Result is in AX
    mov [result], ax
    
    ; Print result
    mov si, msg_result
    call print_string
    mov ax, [result]
    call print_number
    mov si, msg_crlf
    call print_string
    
    ; Expected: 35
    cmp word [result], 35
    jne .wrong_result
    
    mov si, msg_correct
    call print_string
    jmp .test_multiply

.wrong_result:
    mov si, msg_wrong
    call print_string

.test_multiply:
    ; Get pointer to 'multiply' function
    mov si, msg_getproc
    call print_string
    mov si, multiply_name
    call print_string
    mov si, msg_crlf
    call print_string
    
    mov ah, D32_GETPROC
    mov bx, [lib_handle]
    mov dx, multiply_name
    int D32_INT
    
    mov [mul_func], ax
    mov [mul_func+2], dx
    
    test ax, ax
    jnz .have_mul
    test dx, dx
    jnz .have_mul
    
    mov si, msg_getproc_fail
    call print_string
    jmp .cleanup

.have_mul:
    mov si, msg_got_func
    call print_string
    
    ; Test: call multiply(7, 8) - should return 56
    mov si, msg_calling_mul
    call print_string
    
    push word 8                 ; arg2
    push word 7                 ; arg1
    call far [mul_func]
    add sp, 4
    
    mov [result], ax
    
    mov si, msg_result
    call print_string
    mov ax, [result]
    call print_number
    mov si, msg_crlf
    call print_string
    
    cmp word [result], 56
    jne .wrong_result2
    
    mov si, msg_correct
    call print_string
    jmp .cleanup

.wrong_result2:
    mov si, msg_wrong
    call print_string

.cleanup:
    ; Unload the library
    mov si, msg_unloading
    call print_string
    
    mov ah, D32_UNLOAD
    mov bx, [lib_handle]
    int D32_INT
    
    mov si, msg_done
    call print_string
    
    ; Exit
    mov ax, 0x4C00
    int 0x21

.not_installed:
    mov si, msg_not_installed
    call print_string
    mov ax, 0x4C01
    int 0x21

.load_failed:
    mov si, msg_load_fail
    call print_string
    mov ax, 0x4C01
    int 0x21

; ============================================================================
; Check if D32 is installed
; Returns: CF=0 if installed, CF=1 if not
; ============================================================================

check_d32:
    push es
    push bx
    
    ; Get INT D3h vector
    mov ax, 0x35D3
    int 0x21
    ; ES:BX = handler
    
    ; Signature is 4 bytes BEFORE the handler (at tsr_signature label)
    ; Check for "D32!" signature
    sub bx, 4
    cmp word [es:bx], 'D3'      ; "D3" = 0x3344
    jne .not_found
    cmp word [es:bx+2], '2!'    ; "2!" = 0x2132
    jne .not_found
    
    clc
    jmp .done
    
.not_found:
    stc
    
.done:
    pop bx
    pop es
    ret

; ============================================================================
; Print null-terminated string
; SI = pointer to string
; ============================================================================

print_string:
    push ax
    push bx
.loop:
    lodsb
    test al, al
    jz .done
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    jmp .loop
.done:
    pop bx
    pop ax
    ret

; ============================================================================
; Print 16-bit number in decimal
; AX = number
; ============================================================================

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
    mov al, '0'
    mov ah, 0x0E
    push bx
    mov bx, 0x0007
    int 0x10
    pop bx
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
    pop ax
    add al, '0'
    mov ah, 0x0E
    push bx
    mov bx, 0x0007
    int 0x10
    pop bx
    dec cx
    jmp .pop_digits
    
.done:
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; ============================================================================
; Data
; ============================================================================

section .data

msg_banner:
    db "D32 Caller Demo", 13, 10
    db "===============", 13, 10, 0

msg_d32_found:
    db "D32 bridge detected.", 13, 10, 0

msg_not_installed:
    db "Error: D32 not installed. Run D32LOAD.COM first.", 13, 10, 0

msg_loading:
    db "Loading library: ", 0

msg_loaded:
    db "Library loaded successfully.", 13, 10, 0

msg_load_fail:
    db "Error: Failed to load library.", 13, 10, 0

msg_getproc:
    db "Getting function: ", 0

msg_getproc_fail:
    db "Error: Function not found.", 13, 10, 0

msg_got_func:
    db "Function found.", 13, 10, 0

msg_calling:
    db "Calling add(10, 25)...", 13, 10, 0

msg_calling_mul:
    db "Calling multiply(7, 8)...", 13, 10, 0

msg_result:
    db "Result: ", 0

msg_correct:
    db "Correct!", 13, 10, 0

msg_wrong:
    db "Wrong result!", 13, 10, 0

msg_unloading:
    db "Unloading library...", 13, 10, 0

msg_done:
    db "Done.", 13, 10, 0

msg_crlf:
    db 13, 10, 0

; Library and function names
mathlib_name:
    db "MATHLIB.D32", 0

add_name:
    db "add", 0

multiply_name:
    db "multiply", 0

section .bss

; Storage
lib_handle:     resw 1
add_func:       resd 1          ; Far pointer (seg:off)
mul_func:       resd 1          ; Far pointer (seg:off)
result:         resw 1

