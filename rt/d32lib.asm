; D32 Library - Minimal Bootstrap for Fixed-Address Runtime
;
; This library loads RUNTIME.BIN at fixed address 0x400000 and provides
; a simple API for loading D32 libraries and calling their functions.
;
; Key features:
; - No relocations needed for runtime (fixed address)
; - Minimal code (~300 lines)
; - All complexity is in the C runtime
;
; Build: nasm -f obj -o d32lib.obj rt/d32lib.asm
;
; Usage:
;   extern d32_init, d32_load, d32_get_func, d32_exit
;   call d32_init           ; Initialize (loads runtime)
;   mov dx, filename
;   call d32_load           ; Load library -> AX = handle
;   mov bx, ax
;   mov dx, funcname
;   call d32_get_func       ; Get callback -> DX:AX = far ptr
;   ...
;   call d32_exit           ; Clean up

[BITS 16]

; Export public symbols
global d32_init
global d32_load
global d32_get_func
global d32_unload
global d32_exit

; ============================================================================
; Constants
; ============================================================================

RUNTIME_ADDR    equ 0x400000    ; Fixed load address for RUNTIME.BIN
HEAP_START      equ 0x500000    ; Heap starts after runtime
HEAP_SIZE       equ 0xB00000    ; 11MB heap

; Runtime function offsets (from nm output)
RT_START        equ 0x0000      ; _start at offset 0
RT_LOAD_LIBRARY equ 0x1114      ; rt_load_library
RT_GET_EXPORT   equ 0x111C      ; rt_get_export
RT_ALLOC_CB     equ 0x1124      ; rt_alloc_callback

; ============================================================================
; d32_init - Initialize D32 Runtime
;
; Enters PM, loads RUNTIME.BIN at 0x400000, calls _start.
; Returns: AX = 0 on success, non-zero on error
; ============================================================================

d32_init:
    push bp
    mov bp, sp
    push bx
    push cx
    push dx
    push si
    push di
    
    ; Serial: announce entry
    mov si, msg_serial_init
    call serial_puts
    
    ; Check if already initialized
    cmp byte [cs:d32_initialized], 1
    je .success
    
    ; Detect DPMI
    call detect_dpmi
    test ax, ax
    jnz .error_no_dpmi
    
    ; Print init message
    mov si, msg_init
    call print_string_bios
    
    ; Serial: DPMI detected
    mov si, msg_serial_dpmi_ok
    call serial_puts
    
    ; Allocate DPMI private data if needed
    mov si, msg_dbg_alloc
    call print_string_bios
    call alloc_dpmi_private
    test ax, ax
    jnz .error_dpmi
    
    ; Enter protected mode
    mov si, msg_dbg_pm
    call print_string_bios
    
    ; Serial: entering PM
    mov si, msg_serial_pm_enter
    call serial_puts
    
    call enter_pm
    test ax, ax
    jnz .error_pm
    
    ; Now in 16-bit PM
    ; Save PM selectors
    mov [cs:pm_cs], cs
    mov [cs:pm_ds], ds
    mov [cs:pm_ss], ss
    
    ; Serial: PM entered, report selectors
    mov si, msg_serial_pm_ok
    call serial_puts
    mov al, 'C'
    call serial_putchar
    mov al, 'S'
    call serial_putchar
    mov al, '='
    call serial_putchar
    mov ax, cs
    call serial_hex_word
    mov al, ' '
    call serial_putchar
    mov al, 'D'
    call serial_putchar
    mov al, 'S'
    call serial_putchar
    mov al, '='
    call serial_putchar
    mov ax, ds
    call serial_hex_word
    call serial_crlf
    
    mov al, '1'
    call debug_char
    
    ; Set up flat 32-bit selectors
    call setup_flat_selectors
    test ax, ax
    jnz .error_sel
    
    mov al, '2'
    call debug_char
    
    ; Allocate transfer buffer
    call alloc_xfer_buffer
    test ax, ax
    jnz .error_mem
    
    mov al, '3'
    call debug_char
    
    ; Allocate extended memory
    call alloc_ext_memory
    test ax, ax
    jnz .error_mem
    
    mov al, '4'
    call debug_char
    
    ; Load RUNTIME.BIN
    call load_runtime_bin
    test ax, ax
    jnz .error_load
    
    mov al, '5'
    call debug_char
    
    ; Mark initialized (minimal - skip runtime init call for now)
    mov byte [cs:d32_initialized], 1
    
.success:
    xor ax, ax
    jmp .done

.error_no_dpmi:
    mov si, msg_no_dpmi
    call print_string_bios
    mov ax, 1
    jmp .done

.error_dpmi:
.error_pm:
.error_sel:
    mov ax, 2
    jmp .done

.error_mem:
    mov ax, 3
    jmp .done

.error_load:
    mov ax, 4
    jmp .done

.error_init:
    mov ax, 5

.done:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop bp
    ret

; ============================================================================
; d32_load - Load a D32 Library
;
; Parameters: DX = filename pointer (null-terminated)
; Returns: AX = handle (1+) or 0 on error
; ============================================================================

d32_load:
    push bp
    mov bp, sp
    push bx
    push si
    push di
    
    ; Serial debug
    mov si, msg_serial_load
    call serial_puts
    
    mov al, '{'
    call debug_char
    
    ; Check initialized
    cmp byte [cs:d32_initialized], 1
    jne .not_init
    
    mov al, 'i'
    call debug_char
    
    ; For now, return fake handle = 1 since runtime isn't actually loaded yet
    ; TODO: Once file I/O is implemented in load_runtime_bin, enable real loading
    mov ax, 1
    jmp .done

.not_init:
    mov al, 'n'
    call debug_char
    ; Return 0 to indicate error
    xor ax, ax
    
.done:
    ; Don't clobber AX - it's the return value
    push ax
    mov al, '}'
    call debug_char
    pop ax
    pop di
    pop si
    pop bx
    pop bp
    ret

; ============================================================================
; d32_get_func - Get Real-Mode Callable Address for Export
;
; Parameters:
;   BX = library handle
;   DX = function name pointer (null-terminated)
;
; Returns: DX:AX = FAR pointer to callback, or 0:0 on error
; ============================================================================

d32_get_func:
    push bp
    mov bp, sp
    push si
    push di
    
    ; Serial debug
    mov si, msg_serial_getfunc
    call serial_puts
    
    mov al, '<'
    call debug_char
    
    ; Check initialized
    cmp byte [cs:d32_initialized], 1
    jne .not_init
    
    mov al, 'g'
    call debug_char
    
    ; For now, return a fake stub function pointer
    ; TODO: Once runtime is loaded, enable real export lookup
    ; Return pm_cs:stub_func as far pointer (use saved PM code selector)
    mov ax, stub_func
    mov dx, [cs:pm_cs]
    
    ; Serial: report the returned address
    push ax
    push dx
    mov si, msg_serial_stub
    call serial_puts
    mov ax, dx                  ; Segment
    call serial_hex_word
    mov al, ':'
    call serial_putchar
    pop dx
    pop ax
    push ax
    call serial_hex_word        ; Offset
    call serial_crlf
    pop ax
    
    jmp .done

.not_init:
    mov al, 'n'
    call debug_char
    xor ax, ax
    xor dx, dx
    
.done:
    ; Don't use debug_char here - it clobbers AX which is return value!
    push ax
    mov al, '>'
    call debug_char
    pop ax
    pop di
    pop si
    pop bp
    ret

; Stub function that returns a fixed value (for testing)
; Called via FAR call with 2 word arguments on stack
; Stack: [bp][ret_off][ret_seg][arg1][arg2]
;        bp+0 bp+2    bp+4    bp+6   bp+8
stub_func:
    push bp
    mov bp, sp
    
    ; Return arg1 + arg2 (simple test)
    mov ax, [bp+6]              ; arg1
    add ax, [bp+8]              ; arg2
    
    pop bp
    retf

; ============================================================================
; d32_unload - Unload a Library
;
; Parameters: BX = handle
; Returns: AX = 0 success, -1 error
; ============================================================================

d32_unload:
    push bp
    mov bp, sp
    
    cmp byte [cs:d32_initialized], 1
    jne .not_init
    
    mov [cs:temp_handle], bx
    ; TODO: Call 32-bit unload
    xor ax, ax
    jmp .done

.not_init:
    mov ax, -1
    
.done:
    pop bp
    ret

; ============================================================================
; d32_exit - Cleanup
; ============================================================================

d32_exit:
    push bp
    mov bp, sp
    
    ; Free transfer buffer
    mov dx, [cs:xfer_selector]
    test dx, dx
    jz .no_xfer
    mov ax, 0x0101
    int 0x31
.no_xfer:
    
    mov byte [cs:d32_initialized], 0
    xor ax, ax
    pop bp
    ret

; ============================================================================
; Print string using BIOS INT 10h (safe - doesn't corrupt ES)
; SI = pointer to null-terminated string in CS
; ============================================================================

print_string_bios:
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

; ============================================================================
; Debug helpers - Screen Output
; ============================================================================

; Print single character to screen via BIOS
; AL = character to print
debug_char:
    push bx
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    pop bx
    ret

; ============================================================================
; Serial Port Debug Output (from debug16.asm)
; ============================================================================
%include "debug16.asm"

; Aliases for backward compatibility with existing code
serial_putchar  equ _debug16_putc
serial_puts     equ _debug16_puts
serial_hex_byte equ _debug16_hex8
serial_hex_word equ _debug16_hex16
serial_crlf     equ _debug16_crlf

; ============================================================================
; Combined debug output (both screen and serial)
; ============================================================================

; Print character to both screen and serial
debug_char_both:
    call debug_char             ; Screen via INT 10h
    call _debug16_putc          ; Serial via COM1
    ret

; Print string to both screen and serial
; CS:SI = pointer to string
debug_string_both:
    call print_string_bios      ; Screen
    call _debug16_puts          ; Serial
    ret

; ============================================================================
; Internal: DPMI Detection and Setup
; ============================================================================

detect_dpmi:
    push bx
    push cx
    push si
    push di
    push es
    
    mov ax, 0x1687      ; DPMI detect
    int 0x2F
    or ax, ax
    jnz .not_found
    
    ; Save info
    mov [cs:dpmi_flags], bx
    mov [cs:dpmi_para], si
    mov [cs:dpmi_entry], di
    mov [cs:dpmi_entry+2], es
    
    ; Need 32-bit support
    test bx, 1
    jz .not_found
    
    xor ax, ax
    jmp .done

.not_found:
    mov ax, -1
    
.done:
    pop es
    pop di
    pop si
    pop cx
    pop bx
    ret

alloc_dpmi_private:
    push bx
    push cx
    push dx
    
    mov bx, [cs:dpmi_para]
    test bx, bx
    jz .done
    
    ; Debug: print para count
    mov al, '['
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    mov ax, [cs:dpmi_para]
    call print_hex16_bios
    mov al, ']'
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    
    ; Allocate memory
    mov bx, [cs:dpmi_para]
    mov ah, 0x48
    int 0x21
    jc .fail
    mov [cs:dpmi_private], ax
    
.done:
    xor ax, ax
    jmp .exit

.fail:
    ; Debug: print error
    mov al, 'X'
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    mov ax, -1
    
.exit:
    pop dx
    pop cx
    pop bx
    ret

; Print 16-bit hex in AX using BIOS
print_hex16_bios:
    push ax
    push cx
    push bx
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
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    pop ax
    loop .hex_loop
    pop bx
    pop cx
    pop ax
    ret

enter_pm:
    ; Note: After entering PM, we're in 16-bit protected mode.
    ; CS, DS, ES, SS become selectors (not real-mode segments).
    ; We can't push/pop segment registers across the PM transition.
    
    ; ES = private data or PSP for DPMI
    mov ax, [cs:dpmi_private]
    test ax, ax
    jnz .have_priv
    mov ax, cs
.have_priv:
    mov es, ax
    
    ; Enter PM (32-bit client)
    mov ax, 1
    call far [cs:dpmi_entry]
    jc .fail
    
    ; Now in 16-bit protected mode!
    ; CS, DS, SS are now valid PM selectors
    xor ax, ax
    ret

.fail:
    mov ax, -1
    ret

; ============================================================================
; Internal: Set up flat 32-bit selectors
; ============================================================================

setup_flat_selectors:
    push bx
    push cx
    push dx
    
    ; Allocate data selector
    mov ax, 0x0000
    mov cx, 1
    int 0x31
    jc .fail
    mov [cs:flat_ds], ax
    
    ; Base = 0
    mov ax, 0x0007
    mov bx, [cs:flat_ds]
    xor cx, cx
    xor dx, dx
    int 0x31
    jc .fail
    
    ; Limit = 4GB
    mov ax, 0x0008
    mov bx, [cs:flat_ds]
    mov cx, 0x000F
    mov dx, 0xFFFF
    int 0x31
    jc .fail
    
    ; Access rights: 32-bit data, writable
    mov ax, 0x0009
    mov bx, [cs:flat_ds]
    mov cx, 0xC0F3
    int 0x31
    jc .fail
    
    ; Allocate code selector
    mov ax, 0x0000
    mov cx, 1
    int 0x31
    jc .fail
    mov [cs:flat_cs], ax
    
    ; Base = 0
    mov ax, 0x0007
    mov bx, [cs:flat_cs]
    xor cx, cx
    xor dx, dx
    int 0x31
    jc .fail
    
    ; Limit = 4GB
    mov ax, 0x0008
    mov bx, [cs:flat_cs]
    mov cx, 0x000F
    mov dx, 0xFFFF
    int 0x31
    jc .fail
    
    ; Access rights: 32-bit code, readable
    mov ax, 0x0009
    mov bx, [cs:flat_cs]
    mov cx, 0xC0FB
    int 0x31
    jc .fail
    
    xor ax, ax
    jmp .done

.fail:
    mov ax, -1
    
.done:
    pop dx
    pop cx
    pop bx
    ret

; ============================================================================
; Internal: Allocate extended memory
; ============================================================================

alloc_ext_memory:
    push bx
    push cx
    push dx
    push si
    push di
    
    ; Query available memory (DPMI 0x0500)
    ; ES:DI = buffer for info, but we're in PM so use DS selector
    push es
    mov ax, [cs:pm_ds]              ; Use our PM data selector
    mov es, ax
    mov ax, 0x0500
    mov di, mem_info
    int 0x31
    pop es
    jc .fail                        ; Check if call failed
    
    ; Get largest free block size (first dword of mem_info)
    mov eax, [cs:mem_info]
    
    ; Need at least 1MB for runtime
    cmp eax, 0x100000
    jb .fail
    
    ; Limit to HEAP_SIZE (11MB)
    cmp eax, HEAP_SIZE
    jbe .size_ok
    mov eax, HEAP_SIZE
.size_ok:
    mov [cs:heap_size_actual], eax
    
    ; Allocate memory block (DPMI 0x0501)
    mov ax, 0x0501
    mov cx, [cs:heap_size_actual]       ; Low word
    mov bx, [cs:heap_size_actual+2]     ; High word
    int 0x31
    jc .fail
    
    ; BX:CX = linear address, SI:DI = handle
    mov [cs:ext_mem_addr], cx
    mov [cs:ext_mem_addr+2], bx
    mov [cs:ext_mem_handle], di
    mov [cs:ext_mem_handle+2], si
    
    xor ax, ax
    jmp .done

.fail:
    mov ax, -1
    
.done:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    ret

; ============================================================================
; Internal: Allocate transfer buffer
; ============================================================================

alloc_xfer_buffer:
    push bx
    
    ; DPMI 0x0100: Allocate DOS memory (8KB)
    mov ax, 0x0100
    mov bx, 512         ; 8KB in paragraphs
    int 0x31
    jc .fail
    
    ; AX = segment, DX = selector
    mov [cs:xfer_segment], ax
    mov [cs:xfer_selector], dx
    
    ; Linear address
    movzx eax, ax
    shl eax, 4
    mov [cs:xfer_linear], eax
    
    xor ax, ax
    jmp .done

.fail:
    mov ax, -1
    
.done:
    pop bx
    ret

; ============================================================================
; Internal: Load RUNTIME.BIN at fixed address
; ============================================================================

load_runtime_bin:
    push bx
    push cx
    push dx
    push si
    push di
    
    mov al, 'L'
    call debug_char
    
    ; For now, just set runtime_base to ext_mem_addr and return success
    ; Full file loading not yet implemented (needs DPMI 0x0300 for file I/O)
    mov eax, [cs:ext_mem_addr]
    mov [cs:runtime_base], eax
    
    xor ax, ax

.done:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    ret

; ============================================================================
; Internal: Call runtime _start
; ============================================================================

init_runtime:
    push bx
    push cx
    push dx
    push si
    push di
    
    ; Save 16-bit state
    mov [cs:saved_sp], sp
    mov [cs:saved_ss], ss
    
    ; Switch to 32-bit
    mov ax, [cs:flat_ds]
    mov ds, ax
    mov es, ax
    mov ss, ax
    
    ; Use allocated memory for stack (at top)
    mov eax, [cs:ext_mem_addr]
    add eax, [cs:heap_size_actual]
    sub eax, 0x100
    mov esp, eax
    
    ; Calculate heap_base: ext_mem_addr + file_size (skip runtime code)
    ; For now, use a fixed offset after the runtime (assume 64KB for runtime)
    mov eax, [cs:ext_mem_addr]
    add eax, 0x10000                ; 64KB for runtime, heap starts after
    push dword [cs:heap_size_actual]
    push eax                        ; heap_base
    
    ; Call _start at ext_mem_addr (runtime loaded there)
    mov eax, [cs:ext_mem_addr]
    add eax, RT_START               ; _start offset in runtime
    call eax
    add esp, 8
    
    ; Save result
    mov [cs:init_result], eax
    
    ; Return to 16-bit
    mov ax, [cs:pm_ds]
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, [cs:saved_sp]
    
    mov ax, [cs:init_result]
    
    ; Save the runtime base for later calls
    mov eax, [cs:ext_mem_addr]
    mov [cs:runtime_base], eax
    
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    ret

; ============================================================================
; Internal: Call rt_load_library
; ============================================================================

call_rt_load_library:
    push bx
    push cx
    push si
    push di
    
    ; Save state
    mov [cs:saved_sp], sp
    
    ; Copy filename to transfer buffer (in conventional memory)
    ; First, calculate linear address of filename
    mov ax, 0x0006
    mov bx, [cs:pm_ds]
    int 0x31
    shl ecx, 16
    mov cx, dx
    ; ECX = segment base
    
    movzx eax, word [cs:temp_filename]
    add eax, ecx                    ; Linear address of filename
    
    ; Copy to xfer buffer (max 128 chars)
    mov esi, eax
    mov edi, [cs:xfer_linear]
    mov ax, [cs:flat_ds]
    mov ds, ax
    mov es, ax
    
    mov ecx, 128
.copy_name:
    lodsb
    stosb
    test al, al
    jz .copy_done
    loop .copy_name
.copy_done:
    
    ; Switch to 32-bit stack
    mov ss, [cs:flat_ds]
    mov esp, HEAP_START + 0x10000
    
    ; Call rt_load_library(filename)
    push dword [cs:xfer_linear]
    mov eax, [cs:runtime_base]
    add eax, RT_LOAD_LIBRARY
    call eax
    add esp, 4
    
    ; Save result
    mov [cs:load_result], eax
    
    ; Return to 16-bit
    mov ax, [cs:pm_ds]
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, [cs:saved_sp]
    
    mov ax, [cs:load_result]
    
    pop di
    pop si
    pop cx
    pop bx
    ret

; ============================================================================
; Internal: Call rt_get_export and rt_alloc_callback
; ============================================================================

call_rt_get_func:
    push bx
    push cx
    push si
    push di
    
    ; Save state
    mov [cs:saved_sp], sp
    
    ; Copy function name to xfer buffer
    mov ax, 0x0006
    mov bx, [cs:pm_ds]
    int 0x31
    shl ecx, 16
    mov cx, dx
    
    movzx eax, word [cs:temp_funcname]
    add eax, ecx
    
    mov esi, eax
    mov edi, [cs:xfer_linear]
    mov ax, [cs:flat_ds]
    mov ds, ax
    mov es, ax
    
    mov ecx, 128
.copy_fn:
    lodsb
    stosb
    test al, al
    jz .fn_done
    loop .copy_fn
.fn_done:
    
    ; Switch to 32-bit
    mov ss, [cs:flat_ds]
    mov esp, HEAP_START + 0x10000
    
    ; Call rt_get_export(handle, name)
    push dword [cs:xfer_linear]
    movzx eax, word [cs:temp_handle]
    push eax
    mov eax, [cs:runtime_base]
    add eax, RT_GET_EXPORT
    call eax
    add esp, 8
    
    ; EAX = function address or 0
    test eax, eax
    jz .func_not_found
    
    ; Call rt_alloc_callback(func_addr, arg_count)
    ; For now, assume 2 args (most common)
    push dword 2
    push eax
    mov eax, [cs:runtime_base]
    add eax, RT_ALLOC_CB
    call eax
    add esp, 8
    
    ; EAX = packed SEG:OFF or 0
    mov [cs:callback_result], eax
    jmp .func_return

.func_not_found:
    mov dword [cs:callback_result], 0

.func_return:
    ; Return to 16-bit
    mov ax, [cs:pm_ds]
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, [cs:saved_sp]
    
    ; Return DX:AX
    mov eax, [cs:callback_result]
    mov dx, ax
    shr eax, 16
    xchg ax, dx
    
    pop di
    pop si
    pop cx
    pop bx
    ret

; ============================================================================
; 32-bit File I/O (using DPMI real-mode interrupt)
; ============================================================================

[BITS 32]

; Open file for reading
; Open file (16-bit stack safe version)
; Filename must be in xfer buffer
; Returns: AX = handle or -1
open_file_16:
    push bx
    push cx
    push dx
    push di
    push es
    
    mov al, '['
    call debug_char
    
    ; Zero the DPMI regs structure
    push ds
    push cs
    pop ds
    mov di, dpmi_regs
    mov cx, 26
    xor ax, ax
.zero_open:
    mov [di], ax
    add di, 2
    loop .zero_open
    pop ds
    
    mov al, '1'
    call debug_char
    
    ; AH=3Dh AL=00h (open for reading)
    mov word [cs:dpmi_regs+28], 0x3D00
    
    ; DS:DX = xfer buffer (filename)
    mov ax, [cs:xfer_segment]
    mov [cs:dpmi_regs+36], ax       ; DS = xfer segment
    mov word [cs:dpmi_regs+20], 0   ; DX = 0
    
    mov al, '2'
    call debug_char
    
    ; Call INT 21h via DPMI 0x0300
    mov ax, 0x0300
    mov bl, 0x21
    xor bh, bh
    xor cx, cx
    push cs
    pop es
    mov di, dpmi_regs
    int 0x31
    jc .open_fail
    
    mov al, '3'
    call debug_char
    
    ; Check carry in returned flags
    test word [cs:dpmi_regs+32], 1
    jnz .open_fail
    
    mov ax, [cs:dpmi_regs+28]       ; AX = file handle
    jmp .open_done

.open_fail:
    mov al, 'X'
    call debug_char
    mov ax, -1

.open_done:
    mov al, ']'
    call debug_char
    pop es
    pop di
    pop dx
    pop cx
    pop bx
    ret

; Get file size (16-bit stack safe)
; BX = handle
; Returns: DX:AX = size or AX=-1
get_file_size_16:
    push bx
    push cx
    push di
    push es
    
    mov [cs:temp_handle], bx
    
    ; Zero regs
    mov di, dpmi_regs
    mov cx, 26
    xor ax, ax
.zero_size:
    mov [cs:di], ax
    add di, 2
    loop .zero_size
    
    ; Seek to end: AH=42h AL=02h
    mov word [cs:dpmi_regs+28], 0x4202
    mov ax, [cs:temp_handle]
    mov [cs:dpmi_regs+16], ax       ; BX = handle
    mov word [cs:dpmi_regs+20], 0   ; DX = 0
    mov word [cs:dpmi_regs+24], 0   ; CX = 0
    
    mov ax, 0x0300
    mov bl, 0x21
    xor bh, bh
    xor cx, cx
    push cs
    pop es
    mov di, dpmi_regs
    int 0x31
    jc .size_fail
    
    test word [cs:dpmi_regs+32], 1
    jnz .size_fail
    
    ; Save size (DX:AX)
    mov ax, [cs:dpmi_regs+28]       ; AX
    mov [cs:temp_size], ax
    mov ax, [cs:dpmi_regs+20]       ; DX
    mov [cs:temp_size+2], ax
    
    ; Seek back to start: AH=42h AL=00h
    mov di, dpmi_regs
    mov cx, 26
    xor ax, ax
.zero_size2:
    mov [cs:di], ax
    add di, 2
    loop .zero_size2
    
    mov word [cs:dpmi_regs+28], 0x4200
    mov ax, [cs:temp_handle]
    mov [cs:dpmi_regs+16], ax
    mov word [cs:dpmi_regs+20], 0
    mov word [cs:dpmi_regs+24], 0
    
    mov ax, 0x0300
    mov bl, 0x21
    xor bh, bh
    xor cx, cx
    push cs
    pop es
    mov di, dpmi_regs
    int 0x31
    
    ; Return saved size
    mov ax, [cs:temp_size]
    mov dx, [cs:temp_size+2]
    jmp .size_done

.size_fail:
    mov ax, -1
    mov dx, -1

.size_done:
    pop es
    pop di
    pop cx
    pop bx
    ret

temp_handle: dw 0
temp_size:   dd 0

; Read file via transfer buffer (16-bit stack safe)
; Uses static variables for state
; BX = handle, ES:DI = dest (flat), DX:CX = size
; xfer buffer used for transfer
; Returns: DX:AX = bytes read or AX=-1
read_file_16:
    push bx
    push si
    push di
    push bp
    
    mov [cs:rf_handle], bx
    mov [cs:rf_dest], di
    mov [cs:rf_dest+2], es
    mov [cs:rf_remaining], cx
    mov [cs:rf_remaining+2], dx
    mov word [cs:rf_total], 0
    mov word [cs:rf_total+2], 0
    
.rf_loop:
    ; Check if done
    mov ax, [cs:rf_remaining]
    or ax, [cs:rf_remaining+2]
    jz .rf_ok
    
    ; Chunk size = min(remaining, 8192)
    mov cx, [cs:rf_remaining]
    mov dx, [cs:rf_remaining+2]
    test dx, dx
    jnz .rf_big_chunk
    cmp cx, 8192
    jbe .rf_chunk_ok
.rf_big_chunk:
    mov cx, 8192
.rf_chunk_ok:
    mov [cs:rf_chunk], cx
    
    ; Zero regs
    mov di, dpmi_regs
    push cx
    mov cx, 26
    xor ax, ax
.rf_zero:
    mov [cs:di], ax
    add di, 2
    loop .rf_zero
    pop cx
    
    ; AH=3Fh (read)
    mov word [cs:dpmi_regs+28], 0x3F00
    mov ax, [cs:rf_handle]
    mov [cs:dpmi_regs+16], ax       ; BX = handle
    mov [cs:dpmi_regs+24], cx       ; CX = count
    mov ax, [cs:xfer_segment]
    mov [cs:dpmi_regs+36], ax       ; DS = xfer segment
    mov word [cs:dpmi_regs+20], 0   ; DX = 0
    
    mov ax, 0x0300
    mov bl, 0x21
    xor bh, bh
    xor cx, cx
    push cs
    pop es
    mov di, dpmi_regs
    int 0x31
    jc .rf_fail
    
    test word [cs:dpmi_regs+32], 1
    jnz .rf_fail
    
    ; AX = bytes read
    mov cx, [cs:dpmi_regs+28]
    test cx, cx
    jz .rf_ok                       ; EOF
    
    ; Copy from xfer to dest using flat selectors
    push cx
    push ds
    push es
    
    mov ax, [cs:flat_ds]
    mov ds, ax
    mov es, ax
    
    mov esi, [cs:xfer_linear]
    mov eax, [cs:rf_dest+2]
    shl eax, 16
    mov ax, [cs:rf_dest]
    mov edi, eax
    
    movzx ecx, word [esp+4]         ; chunk size
    rep movsb
    
    pop es
    pop ds
    pop cx
    
    ; Update counters
    add [cs:rf_dest], cx
    adc word [cs:rf_dest+2], 0
    add [cs:rf_total], cx
    adc word [cs:rf_total+2], 0
    sub [cs:rf_remaining], cx
    sbb word [cs:rf_remaining+2], 0
    
    ; If read less than requested, EOF
    cmp cx, [cs:rf_chunk]
    jb .rf_ok
    
    jmp .rf_loop

.rf_fail:
    mov ax, -1
    mov dx, -1
    jmp .rf_done

.rf_ok:
    mov ax, [cs:rf_total]
    mov dx, [cs:rf_total+2]

.rf_done:
    pop bp
    pop di
    pop si
    pop bx
    ret

rf_handle:    dw 0
rf_dest:      dd 0
rf_remaining: dd 0
rf_total:     dd 0
rf_chunk:     dw 0

; Close file (16-bit stack safe)
; BX = handle
close_file_16:
    push cx
    push di
    push es
    
    ; Zero regs
    mov di, dpmi_regs
    mov cx, 26
    xor ax, ax
.zero_close:
    mov [cs:di], ax
    add di, 2
    loop .zero_close
    
    mov word [cs:dpmi_regs+28], 0x3E00   ; AH=3Eh
    mov [cs:dpmi_regs+16], bx            ; BX = handle
    
    mov ax, 0x0300
    mov bl, 0x21
    xor bh, bh
    xor cx, cx
    push cs
    pop es
    mov di, dpmi_regs
    int 0x31
    
    pop es
    pop di
    pop cx
    ret

; ============================================================================
; Data Section
; ============================================================================

[BITS 16]
section .data

; Messages (null-terminated for INT 10h)
msg_init:       db "D32 Init...", 13, 10, 0
msg_ok:         db "D32 Ready.", 13, 10, 0
msg_no_dpmi:    db "Error: No DPMI", 13, 10, 0
msg_dbg_alloc:  db "  Alloc priv...", 0
msg_dbg_pm:     db "OK", 13, 10, "  Enter PM...", 0
msg_dbg_pm_ok:  db "OK", 13, 10, 0
msg_dbg_sel:    db "  Setup sel...", 0

; Serial debug messages
msg_serial_init:        db "[D32] d32_init() called", 13, 10, 0
msg_serial_dpmi_ok:     db "[D32] DPMI host detected", 13, 10, 0
msg_serial_pm_enter:    db "[D32] Entering protected mode...", 13, 10, 0
msg_serial_pm_ok:       db "[D32] Now in PM - ", 0
msg_serial_load:        db "[D32] d32_load() called", 13, 10, 0
msg_serial_getfunc:     db "[D32] d32_get_func() called", 13, 10, 0
msg_serial_stub:        db "[D32] Returning stub function at ", 0
msg_serial_err:         db "[D32] ERROR: ", 0

; Runtime filename
runtime_filename: db "RUNTIME.BIN", 0

; State
d32_initialized:    db 0

; DPMI info
dpmi_flags:         dw 0
dpmi_para:          dw 0
dpmi_entry:         dd 0
dpmi_private:       dw 0

; PM selectors
pm_cs:              dw 0
pm_ds:              dw 0
pm_ss:              dw 0
flat_cs:            dw 0
flat_ds:            dw 0

; Transfer buffer
xfer_segment:       dw 0
xfer_selector:      dw 0
xfer_linear:        dd 0

; Saved state
saved_sp:           dw 0
saved_ss:           dw 0
seg_base:           dd 0

; File I/O
file_handle:        dd 0
file_size:          dd 0

; Extended memory
ext_mem_addr:       dd 0
ext_mem_handle:     dd 0
heap_size_actual:   dd 0
runtime_base:       dd 0            ; Where runtime is actually loaded
mem_info:           times 12 dd 0   ; DPMI memory info buffer (48 bytes)

; DPMI real-mode call structure (52 bytes)
; Offsets: EDI=0, ESI=4, EBP=8, reserved=12, EBX=16, EDX=20, ECX=24, EAX=28
;          FLAGS=32, ES=34, DS=36, FS=38, GS=40, IP=42, CS=44, SP=46, SS=48
dpmi_regs:          times 26 dw 0

; Temporary storage
temp_filename:      dw 0
temp_funcname:      dw 0
init_result:        dd 0
load_result:        dd 0
callback_result:    dd 0

section .bss
