; DOS32X Example Caller - Real Mode Application (New Library API)
;
; This is an example real mode application that demonstrates how to use
; the DOS32X library to load and call 32-bit library functions.
;
; Uses INT 10h (BIOS) for printing since we're in PM after d32_init.
;
; Build:
;   nasm -f bin -Irt/ -Iinclude/ caller.asm -o caller.com
;
; Usage:
;   Requires CWSDPMI or other DPMI host
;   Just run caller.com (it initializes DOS32X internally)

[BITS 16]
[ORG 0x100]

start:
    ; Shrink memory block to release memory for DPMI
    mov bx, program_end
    sub bx, start
    add bx, 0x100           ; Add PSP size
    add bx, 0x400           ; Add stack space
    shr bx, 4               ; Convert to paragraphs
    add bx, 1               ; Round up
    add bx, 0x20            ; Extra margin
    
    push cs
    pop es
    mov ah, 0x4A
    int 0x21
    ; Ignore errors
    
    ; Print banner
    mov si, caller_banner
    call print_string
    
    ; Initialize D32 (enters PM, loads runtime)
    mov si, caller_init
    call print_string
    
    call d32_init
    test ax, ax
    jnz .init_failed
    
    mov si, caller_init_ok
    call print_string
    
    ; Load the math library
    mov si, caller_loading
    call print_string
    
    mov dx, mathlib_name
    call d32_load
    
    test ax, ax
    jz .load_failed
    
    mov [lib_handle], ax
    
    mov si, caller_loaded
    call print_string
    
    ; Get pointer to 'add' function
    mov si, caller_getproc
    call print_string
    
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
    
    mov si, caller_getproc_fail
    call print_string
    jmp .cleanup

.have_add:
    mov si, caller_got_func
    call print_string
    
    ; Test: call add(10, 25) - should return 35
    mov si, caller_calling_add
    call print_string
    
    ; Push arguments (right to left for cdecl)
    push word 25                ; arg2
    push word 10                ; arg1
    
    ; Far call to the callback
    call far [add_func]
    add sp, 4                   ; Clean up arguments
    
    ; Result is in AX (low 16 bits of EAX)
    mov [result], ax
    
    ; Print result
    mov si, caller_result
    call print_string
    mov ax, [result]
    call print_number
    call print_crlf
    
    ; Expected: 35
    cmp word [result], 35
    jne .wrong_result
    
    mov si, caller_correct
    call print_string
    jmp .test_multiply

.wrong_result:
    mov si, caller_wrong
    call print_string

.test_multiply:
    ; Get pointer to 'multiply' function
    mov si, caller_getproc_mul
    call print_string
    
    mov bx, [lib_handle]
    mov dx, multiply_name
    call d32_get_func
    
    mov [mul_func], ax
    mov [mul_func+2], dx
    
    test ax, ax
    jnz .have_mul
    test dx, dx
    jnz .have_mul
    
    mov si, caller_getproc_fail
    call print_string
    jmp .cleanup

.have_mul:
    mov si, caller_got_func
    call print_string
    
    ; Test: call multiply(7, 8) - should return 56
    mov si, caller_calling_mul
    call print_string
    
    push word 8                 ; arg2
    push word 7                 ; arg1
    call far [mul_func]
    add sp, 4
    
    mov [result], ax
    
    mov si, caller_result
    call print_string
    mov ax, [result]
    call print_number
    call print_crlf
    
    cmp word [result], 56
    jne .wrong_result2
    
    mov si, caller_correct
    call print_string
    jmp .cleanup

.wrong_result2:
    mov si, caller_wrong
    call print_string

.cleanup:
    ; Unload the library
    mov si, caller_unloading
    call print_string
    
    mov bx, [lib_handle]
    call d32_unload
    
    ; Clean up D32
    call d32_exit
    
    mov si, caller_done
    call print_string
    
    ; Exit
    mov ax, 0x4C00
    int 0x21

.init_failed:
    push ax
    mov si, caller_init_fail
    call print_string
    pop ax
    
    ; Print error code
    call print_number
    call print_crlf
    
    mov ax, 0x4C01
    int 0x21

.load_failed:
    mov si, caller_load_fail
    call print_string
    call d32_exit
    mov ax, 0x4C01
    int 0x21

; ============================================================================
; Print helpers using INT 10h (BIOS) - PM safe
; ============================================================================

; Print null-terminated string at CS:SI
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
    push ax
    push bx
    mov al, 13
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    mov al, 10
    int 0x10
    pop bx
    pop ax
    ret

; Print single character (AL = char)
print_char:
    push bx
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    pop bx
    ret

; Print 16-bit hex word (AX = value)
print_hex_word:
    push ax
    push bx
    push cx
    
    mov cx, ax                  ; Save value
    mov al, ch                  ; High byte
    shr al, 4
    call .hex_digit
    mov al, ch
    and al, 0x0F
    call .hex_digit
    mov al, cl                  ; Low byte
    shr al, 4
    call .hex_digit
    mov al, cl
    and al, 0x0F
    call .hex_digit
    
    pop cx
    pop bx
    pop ax
    ret

.hex_digit:
    cmp al, 10
    jb .decimal
    add al, 'A' - 10
    jmp .print_it
.decimal:
    add al, '0'
.print_it:
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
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
    mov al, '0'
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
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
    mov bx, 0x0007
    int 0x10
    dec cx
    jmp .pop_digits
    
.done:
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; ============================================================================
; Include DOS32X Library Implementation
; ============================================================================
; This includes the full dos32xlib.asm which provides:
;   d32_init    - Initialize DOS32X (enters PM, loads RUNTIME.D32X)
;   d32_load    - Load a D32X library
;   d32_get_func - Get real-mode callable function pointer
;   d32_unload  - Unload a library
;   d32_exit    - Clean up DOS32X

%include "dos32xlib.asm"

; ============================================================================
; Caller's Data (null-terminated for INT 10h)
; ============================================================================

section .data

caller_banner:     db "DOS32X Caller Demo (Library API)", 13, 10
                   db "================================", 13, 10, 0

caller_init:       db "Initializing DOS32X...", 13, 10, 0
caller_init_ok:    db "DOS32X initialized.", 13, 10, 0
caller_init_fail:  db "DOS32X init failed. Error: ", 0

caller_loading:    db "Loading MATHLIB.D32X...", 13, 10, 0
caller_loaded:     db "Library loaded.", 13, 10, 0
caller_load_fail:  db "Failed to load library.", 13, 10, 0

caller_getproc:    db "Getting 'add' function...", 13, 10, 0
caller_getproc_mul: db "Getting 'multiply' function...", 13, 10, 0
caller_getproc_fail: db "Function not found.", 13, 10, 0
caller_got_func:   db "Function found.", 13, 10, 0

caller_calling_add: db "Calling add(10, 25)...", 13, 10, 0
caller_calling_mul: db "Calling multiply(7, 8)...", 13, 10, 0
caller_result:     db "Result: ", 0
caller_correct:    db "Correct!", 13, 10, 0
caller_wrong:      db "Wrong!", 13, 10, 0

caller_unloading:  db "Unloading library...", 13, 10, 0
caller_done:       db "Done.", 13, 10, 0

; Library and function names
mathlib_name:   db "MATHLIB.D32X", 0
add_name:       db "add", 0
multiply_name:  db "multiply", 0

; ============================================================================
; Caller's BSS
; ============================================================================

section .bss

; Storage
lib_handle:     resw 1
add_func:       resd 1          ; Far pointer (seg:off)
mul_func:       resd 1          ; Far pointer (seg:off)
result:         resw 1

; Mark end of program (for memory shrinking calculation)
program_end:
