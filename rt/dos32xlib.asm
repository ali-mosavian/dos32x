; DOS32X Library - Two-Stage Bootstrap with SREL Loader
;
; This library uses a two-stage architecture:
; 1. LOADER.SRL - Minimal relocatable loader (SREL format)
; 2. RUNTIME.D32X - Full runtime with library management
;
; Key features:
; - No fixed address - both loader and runtime are relocatable
; - Loader is tiny (~4KB) and uses simple SREL relocations
; - All complexity is in the C runtime
;
; Build: nasm -f obj -o dos32xlib.obj rt/dos32xlib.asm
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

; ============================================================================
; Debug Output Configuration
; ============================================================================

; Define D32_DEBUG to enable serial debug output
; Comment out this line to disable all debug output
%define D32_DEBUG

%include "debug16.asm"

; Export public symbols
global d32_init
global d32_load
global d32_get_func
global d32_unload
global d32_exit

; ============================================================================
; Constants
; ============================================================================

HEAP_SIZE       equ 0x1000000   ; 16MB heap (allocated dynamically)

; SREL format constants (Simple RELocation format for loader)
SREL_MAGIC      equ 0x5253      ; "SR" in little-endian
SREL_HDR_SIZE   equ 12          ; sizeof(srel_header_t)

; Loader entry point (after SREL relocation, loader._start is at offset 0)
; The loader is called with: _start(heap_base, heap_size, rt_file_base, rt_file_size)
LOADER_START    equ 0x0000      ; _start is first in SREL file

; These offsets are the actual positions of runtime functions in RUNTIME.D32X
; IMPORTANT: Run `nm build/runtime_linked.o | grep rt_` to get current offsets
; after any changes to runtime_main.c
RT_LOAD_LIBRARY     equ 0x06EC      ; rt_load_library
RT_GET_EXPORT_COUNT equ 0x06F4      ; rt_get_export_count
RT_GET_EXPORT       equ 0x0724      ; rt_get_export (returns addr:index in EAX:EDX)
RT_ALLOC_CB         equ 0x07E0      ; rt_alloc_callback

; ============================================================================
; d32_init - Initialize DOS32X Runtime
;
; Enters PM, loads RUNTIME.D32X into extended memory, calls _start.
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
    DEBUG_PUTS msg_serial_init
    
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
    DEBUG_PUTS msg_serial_dpmi_ok
    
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
    DEBUG_PUTS msg_serial_pm_enter
    
    call enter_pm
    test ax, ax
    jnz .error_pm
    
    ; Now in 16-bit PM
    ; Save PM selectors
    mov [cs:pm_cs], cs
    mov [cs:pm_ds], ds
    mov [cs:pm_ss], ss
    
    ; Serial: PM entered, report selectors
    DEBUG_PUTS msg_serial_pm_ok
    DEBUG_VAL "CS", cs
    DEBUG_VAL "DS", ds
    DEBUG_CRLF
    
    DEBUG_PUTC '1'
    
    ; Set up flat 32-bit selectors
    call setup_flat_selectors
    test ax, ax
    jnz .error_sel
    
    DEBUG_PUTC '2'
    
    ; Allocate transfer buffer
    call alloc_xfer_buffer
    test ax, ax
    jnz .error_mem
    
    DEBUG_PUTC '3'
    
    ; Allocate extended memory
    call alloc_ext_memory
    test ax, ax
    jnz .error_mem
    
    DEBUG_PUTC '4'
    
    ; Load RUNTIME.BIN
    call load_runtime_bin
    test ax, ax
    jnz .error_load
    
    DEBUG_PUTC '5'
    
    ; Initialize the 32-bit runtime
    call init_runtime
    test ax, ax
    jnz .error_init
    
    ; Mark initialized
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
; d32_load - Load a D32X Library
;
; Parameters: DX = filename pointer (null-terminated, in caller's DS)
; Returns: AX = handle (1+) or 0 on error
; ============================================================================

d32_load:
    push bp
    mov bp, sp
    push bx
    push cx
    push si
    push di
    push es
    
    DEBUG_PUTS msg_serial_load
    
    ; Check initialized
    cmp byte [cs:d32_initialized], 1
    jne .not_init
    
    ; Copy filename to transfer buffer
    ; Source: DS:DX (caller's data segment)
    ; Dest: xfer_selector:0 (use selector, not segment in PM!)
    mov si, dx                          ; SI = filename offset
    mov ax, [cs:xfer_selector]
    mov es, ax
    xor di, di                          ; DI = 0 (dest offset in xfer)
    mov cx, 127                         ; Max filename length
    
.copy_name:
    lodsb                               ; Load from DS:SI
    stosb                               ; Store to ES:DI
    test al, al                         ; Check for null terminator
    jz .copy_done
    loop .copy_name
    xor al, al                          ; Force null termination
    stosb
    
.copy_done:
    ; Set up call descriptor for rt_load_library(filename)
    mov dword [cs:call_desc.func_offset], RT_LOAD_LIBRARY
    mov dword [cs:call_desc.arg_count], 1
    mov eax, [cs:xfer_linear]
    mov [cs:call_desc.args], eax
    
    ; Call rt_load_library
    call call_runtime_func
    test ax, ax
    jnz .call_failed
    
    ; Get result (library handle, 1-based)
    mov eax, [cs:call_desc.result]
    test eax, eax
    jz .load_failed
    
    ; Save handle for later
    mov [cs:temp_handle], ax
    
    DEBUG_PUTS msg_serial_load_result
    DEBUG_HEX16 ax
    DEBUG_CRLF
    
    ; Get export count for this library
    mov dword [cs:call_desc.func_offset], RT_GET_EXPORT_COUNT
    mov dword [cs:call_desc.arg_count], 1
    movzx eax, word [cs:temp_handle]
    mov [cs:call_desc.args], eax
    
    call call_runtime_func
    test ax, ax
    jnz .call_failed
    
    ; Get export count
    mov eax, [cs:call_desc.result]
    test eax, eax
    jz .no_exports                      ; No exports, skip thunk allocation
    
    ; Save export count in library table
    movzx ebx, word [cs:temp_handle]
    dec ebx                             ; Convert to 0-based index
    shl bx, 1                           ; *2 for word array
    mov [cs:lib_export_count + bx], ax
    
    DEBUG_PUTS msg_dbg_export_count
    DEBUG_HEX16 ax
    DEBUG_CRLF
    
    ; Calculate thunk memory size: export_count * THUNK_SIZE
    ; Convert to paragraphs: (bytes + 15) / 16
    movzx eax, ax
    shl eax, 3                          ; *8 = THUNK_SIZE
    add eax, 15
    shr eax, 4                          ; /16 = paragraphs
    test eax, eax
    jz .no_exports                      ; Zero paragraphs, skip
    
    ; Allocate DOS memory for thunks (DPMI 0x0100)
    mov bx, ax                          ; BX = paragraphs needed
    mov ax, 0x0100
    int 0x31
    jc .alloc_failed
    
    ; AX = segment, DX = selector (DATA selector)
    ; We need a CODE selector to execute thunks
    
    ; Save the data selector and segment temporarily
    mov [cs:temp_data_sel], dx
    mov [cs:temp_rm_seg], ax
    
    ; Calculate linear address
    movzx eax, ax
    shl eax, 4                          ; segment * 16 = linear base
    mov [cs:temp_thunk_linear], eax
    
    ; Allocate a new LDT descriptor (DPMI 0x0000)
    mov ax, 0x0000
    mov cx, 1                           ; Request 1 descriptor
    int 0x31
    jc .alias_failed
    
    ; AX = base selector (first of CX allocated)
    mov [cs:temp_code_sel], ax
    
    ; Set segment base address (DPMI 0x0007)
    ; BX = selector, CX:DX = 32-bit linear base address
    mov eax, [cs:temp_thunk_linear]
    mov dx, ax                          ; DX = low 16 bits
    shr eax, 16
    mov cx, ax                          ; CX = high 16 bits
    mov bx, [cs:temp_code_sel]          ; BX = selector
    mov ax, 0x0007
    int 0x31
    jc .alias_failed_free
    
    ; Set segment limit (DPMI 0x0008)
    ; BX = selector, CX:DX = 32-bit limit
    mov bx, [cs:temp_code_sel]
    xor cx, cx                          ; High word = 0
    mov dx, 0x0FFF                      ; 4KB - 1 limit (byte granular)
    mov ax, 0x0008
    int 0x31
    jc .alias_failed_free
    
    ; Set segment access rights (DPMI 0x0009)
    ; For 16-bit code segment, readable, non-conforming:
    ; Access byte for ring 3: 0xFA (P=1, DPL=3, S=1, Type=1010)
    ; Extended: 0x00 (16-bit, byte granular)
    mov bx, [cs:temp_code_sel]
    mov cl, 0xFA                        ; Present, DPL=3, code segment, readable
    mov ch, 0x00                        ; 16-bit, byte granular
    mov ax, 0x0009
    int 0x31
    jc .alias_failed_free
    
    ; AX = code selector we created
    mov ax, [cs:temp_code_sel]
    
    ; Save in library table
    movzx ebx, word [cs:temp_handle]
    dec ebx
    
    ; Save segment and selectors (word array, bx*2)
    push bx
    shl bx, 1
    mov cx, [cs:temp_rm_seg]
    mov [cs:lib_thunk_seg + bx], cx     ; RM segment
    mov [cs:lib_thunk_sel + bx], ax     ; Code selector (for execution)
    ; Also save the data selector for writing
    mov cx, [cs:temp_data_sel]
    mov [cs:lib_thunk_data_sel + bx], cx ; Data selector (for writing)
    pop bx
    
    ; Calculate and save linear address (dword array, bx*4)
    movzx eax, word [cs:temp_rm_seg]
    shl eax, 4                          ; segment * 16 = linear
    shl bx, 2
    mov [cs:lib_thunk_linear + bx], eax
    
    DEBUG_PUTS msg_dbg_thunk_alloc
    DEBUG_HEX16 [cs:temp_handle]
    DEBUG_CRLF
    
.no_exports:
    ; Return the library handle
    mov ax, [cs:temp_handle]
    jmp .done

.not_init:
    DEBUG_PUTS msg_serial_err
    DEBUG_PUTS msg_not_init
    xor ax, ax
    jmp .done

.load_failed:
    DEBUG_PUTS msg_serial_err
    DEBUG_PUTS msg_load_fail
    xor ax, ax
    jmp .done
    
.call_failed:
    DEBUG_PUTS msg_serial_err
    DEBUG_PUTS msg_call_fail
    xor ax, ax
    jmp .done

.alias_failed_free:
    ; Free the code selector we allocated (DPMI 0x0001)
    mov bx, [cs:temp_code_sel]
    mov ax, 0x0001
    int 0x31                            ; Ignore errors
    ; Fall through

.alias_failed:
    ; Free the allocated DOS memory since we couldn't make a code selector
    mov dx, [cs:temp_data_sel]
    mov ax, 0x0101
    int 0x31                            ; Ignore errors
    ; Fall through to alloc_failed

.alloc_failed:
    DEBUG_PUTS msg_serial_err
    DEBUG_PUTS msg_thunk_alloc_fail
    ; Library loaded but thunks failed - unload library?
    ; For now, just return 0
    xor ax, ax
    
.done:
    pop es
    pop di
    pop si
    pop cx
    pop bx
    pop bp
    ret

; ============================================================================
; d32_get_func - Get Real-Mode Callable Address for Export
;
; Parameters:
;   BX = library handle
;   DX = function name pointer (null-terminated, in caller's DS)
;
; Returns: DX:AX = FAR pointer to callback, or 0:0 on error
;          DX = segment, AX = offset
; ============================================================================

d32_get_func:
    push bp
    mov bp, sp
    push bx
    push cx
    push si
    push di
    push es
    
    DEBUG_PUTS msg_serial_getfunc
    
    ; Check initialized
    cmp byte [cs:d32_initialized], 1
    jne .not_init
    
    ; Save handle for later
    mov [cs:temp_handle], bx
    
    ; Copy function name to transfer buffer
    ; Source: DS:DX (caller's data segment)
    ; Dest: xfer_selector:0 (use selector, not segment in PM!)
    mov si, dx                          ; SI = funcname offset
    mov ax, [cs:xfer_selector]
    mov es, ax
    xor di, di                          ; DI = 0 (dest offset)
    mov cx, 127                         ; Max name length
    
.copy_name:
    lodsb                               ; Load from DS:SI
    stosb                               ; Store to ES:DI
    test al, al
    jz .copy_done
    loop .copy_name
    xor al, al
    stosb
    
.copy_done:
    ; Call rt_get_export(handle, name)
    ; Returns 64-bit: (index << 32) | address
    mov dword [cs:call_desc.func_offset], RT_GET_EXPORT
    mov dword [cs:call_desc.arg_count], 2
    movzx eax, word [cs:temp_handle]
    mov [cs:call_desc.args], eax        ; arg0 = handle
    mov eax, [cs:xfer_linear]
    mov [cs:call_desc.args + 4], eax    ; arg1 = name pointer
    
    call call_runtime_func
    test ax, ax
    jnz .call_failed
    
    ; rt_get_export returns 64-bit value
    ; call_desc.result has low 32 bits (address)
    ; We need to get high 32 bits (index) from call_result_hi
    ; Actually, in cdecl 64-bit return: EAX=low, EDX=high
    ; The trampoline saved EAX to call_desc.result, we need EDX too
    
    ; For now, use the simpler approach: store in callback table
    ; Get the address from result
    mov eax, [cs:call_desc.result]
    test eax, eax
    jz .func_not_found
    
    ; Save function address
    mov [cs:temp_func_addr], eax
    
    DEBUG_PUTS msg_serial_export_found
    DEBUG_HEX16 [cs:temp_func_addr + 2]
    DEBUG_HEX16 [cs:temp_func_addr]
    DEBUG_CRLF
    
    ; Allocate callback slot
    movzx ebx, word [cs:callback_count]
    cmp bx, MAX_CALLBACKS
    jae .cb_table_full
    
    ; Store function address in callback table
    mov eax, [cs:temp_func_addr]
    mov [cs:callback_targets + ebx*4], eax
    
    ; Increment callback count
    inc word [cs:callback_count]
    
    ; Calculate thunk address
    ; Thunk memory is per-library at lib_thunk_linear[handle-1]
    ; Each thunk is 8 bytes
    ; Thunk code: mov ax, <index> (3 bytes) + jmp far stub_dispatch (5 bytes)
    movzx ecx, word [cs:temp_handle]
    dec ecx                             ; 0-based index
    
    ; Get thunk selector for this library
    shl cx, 1                           ; *2 for word array
    mov dx, [cs:lib_thunk_sel + ecx]
    test dx, dx
    jz .no_thunk_mem
    
    ; Get thunk linear address
    shr cx, 1
    shl cx, 2                           ; *4 for dword array
    mov edi, [cs:lib_thunk_linear + ecx]
    
    ; Get export index within this library
    ; For now, we track it in callback_count (global index)
    ; TODO: Track per-library export index
    ; Use callback slot as the index for now
    movzx eax, word [cs:callback_count]
    dec eax                             ; The slot we just used
    
    ; Calculate thunk offset within library's thunk memory
    ; We need per-library tracking, for now just use global callback index
    ; This is a simplification - ideally track exports per library
    
    ; Write thunk code at thunk address
    ; ES:DI = destination (use DATA selector for writing)
    movzx ecx, word [cs:temp_handle]
    dec ecx
    shl cx, 1
    mov ax, [cs:lib_thunk_data_sel + ecx] ; Use DATA selector to write
    mov es, ax
    
    ; Calculate offset within thunk memory
    ; Each library can have multiple exports, use a counter
    ; For simplicity, use global callback index * 8
    movzx edi, word [cs:callback_count]
    dec edi
    shl edi, 3                          ; *8 = thunk size
    and di, 0x0FFF                      ; Keep within 4KB segment
    
    ; Write thunk code:
    ; B8 XX XX       mov ax, <callback_index>
    ; EA XX XX YY YY jmp far pm_cs:stub_dispatch
    
    mov al, 0xB8                        ; mov ax, imm16
    stosb
    movzx ax, word [cs:callback_count]
    dec ax                              ; callback index
    stosw
    
    mov al, 0xEA                        ; jmp far ptr
    stosb
    mov ax, stub_dispatch               ; offset
    stosw
    mov ax, [cs:pm_cs]                  ; segment
    stosw
    
    ; Return thunk address: lib_thunk_sel (CODE selector):thunk_offset
    movzx ecx, word [cs:temp_handle]
    dec ecx
    shl cx, 1
    mov dx, [cs:lib_thunk_sel + ecx]    ; segment
    
    movzx ax, word [cs:callback_count]
    dec ax
    shl ax, 3                           ; *8 = thunk offset
    
    DEBUG_PUTS msg_serial_func_result
    DEBUG_HEX16 dx
    DEBUG_PUTC ':'
    DEBUG_HEX16 ax
    DEBUG_CRLF
    
    jmp .done

.not_init:
    DEBUG_PUTS msg_serial_err
    DEBUG_PUTS msg_not_init
    xor ax, ax
    xor dx, dx
    jmp .done

.func_not_found:
    DEBUG_PUTS msg_serial_err
    DEBUG_PUTS msg_func_not_found
    xor ax, ax
    xor dx, dx
    jmp .done
    
.call_failed:
    DEBUG_PUTS msg_serial_err
    DEBUG_PUTS msg_call_fail
    xor ax, ax
    xor dx, dx
    jmp .done

.no_thunk_mem:
    DEBUG_PUTS msg_serial_err
    DEBUG_PUTS msg_no_thunk
    xor ax, ax
    xor dx, dx
    jmp .done

.cb_table_full:
    DEBUG_PUTS msg_serial_err
    DEBUG_PUTS msg_cb_alloc_fail
    xor ax, ax
    xor dx, dx
    
.done:
    pop es
    pop di
    pop si
    pop cx
    pop bx
    pop bp
    ret

; ============================================================================
; stub_dispatch - Dispatch function called by generated thunks
;
; Called by thunks via: jmp far pm_cs:stub_dispatch
; Thunk sets AX = callback index before jumping
;
; Stack on entry (from original far call to thunk):
;   [sp+0] = return offset
;   [sp+2] = return segment
;   [sp+4] = arg1
;   [sp+6] = arg2
; ============================================================================
stub_dispatch:
    push bp
    mov bp, sp
    push bx
    push cx
    push si
    push di
    
    ; AX = callback index (set by thunk)
    ; Look up target address
    movzx eax, ax
    cmp ax, MAX_CALLBACKS
    jae .bad_index
    
    mov eax, [cs:callback_targets + eax*4]
    test eax, eax
    jz .bad_index
    
    ; Store target for call_runtime_func
    mov [cs:stub_target], eax
    
    ; Get arguments from stack (16-bit values, zero-extend to 32-bit)
    ; Stack: [bp][ret_off][ret_seg][arg1][arg2]
    movzx eax, word [bp+6]              ; arg1
    mov [cs:call_desc.args], eax
    movzx eax, word [bp+8]              ; arg2
    mov [cs:call_desc.args + 4], eax
    
    ; Set up call descriptor
    mov eax, [cs:stub_target]
    sub eax, [cs:runtime_base]          ; Convert to offset
    mov [cs:call_desc.func_offset], eax
    mov dword [cs:call_desc.arg_count], 2
    
    ; Call the 32-bit function
    call call_runtime_func
    
    ; Get result
    mov ax, [cs:call_desc.result]
    
    pop di
    pop si
    pop cx
    pop bx
    pop bp
    retf

.bad_index:
    xor ax, ax
    pop di
    pop si
    pop cx
    pop bx
    pop bp
    retf

; Stub function - PM thunk that calls the 32-bit target function (LEGACY)
; Called via FAR call with 2 word arguments on stack
; Stack: [bp][ret_off][ret_seg][arg1][arg2]
;        bp+0 bp+2    bp+4    bp+6   bp+8
stub_func:
    push bp
    mov bp, sp
    push bx
    push cx
    push si
    push di
    
    ; Get arguments from stack (16-bit values, zero-extend to 32-bit)
    movzx eax, word [bp+6]              ; arg1
    mov [cs:call_desc.args], eax
    movzx eax, word [bp+8]              ; arg2
    mov [cs:call_desc.args + 4], eax
    
    ; Set up call descriptor
    ; We have the absolute address in stub_target, need to calculate offset from runtime_base
    mov eax, [cs:stub_target]
    sub eax, [cs:runtime_base]          ; Convert to offset
    mov [cs:call_desc.func_offset], eax
    mov dword [cs:call_desc.arg_count], 2
    
    ; Call the 32-bit function
    call call_runtime_func
    
    ; Get result
    mov ax, [cs:call_desc.result]
    
    pop di
    pop si
    pop cx
    pop bx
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
    push cx
    push dx
    
    cmp byte [cs:d32_initialized], 1
    jne .not_init
    
    mov [cs:temp_handle], bx
    
    ; Validate handle
    test bx, bx
    jz .not_init
    cmp bx, MAX_LIBRARIES
    ja .not_init
    
    ; Free thunk memory for this library
    movzx ecx, bx
    dec ecx                             ; 0-based index
    shl cx, 1                           ; *2 for word array
    
    ; First, free the code selector alias (DPMI 0x0001)
    mov bx, [cs:lib_thunk_sel + ecx]
    test bx, bx
    jz .no_code_sel
    mov ax, 0x0001                      ; Free LDT descriptor
    int 0x31
    ; Ignore errors
.no_code_sel:
    
    ; Then, free the DOS memory using the data selector (DPMI 0x0101)
    mov dx, [cs:lib_thunk_data_sel + ecx]
    test dx, dx
    jz .no_thunk_to_free
    mov ax, 0x0101
    int 0x31
    ; Ignore errors
    
    ; Clear the table entries
    mov word [cs:lib_thunk_sel + ecx], 0
    mov word [cs:lib_thunk_data_sel + ecx], 0
    mov word [cs:lib_thunk_seg + ecx], 0
    shr cx, 1
    shl cx, 2                           ; *4 for dword array
    mov dword [cs:lib_thunk_linear + ecx], 0
    
.no_thunk_to_free:
    ; TODO: Call 32-bit unload to free library memory
    ; For now, just return success
    xor ax, ax
    jmp .done

.not_init:
    mov ax, -1
    
.done:
    pop dx
    pop cx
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
; Serial Port Debug Output (legacy aliases)
; ============================================================================

; Aliases for backward compatibility with existing code (only if D32_DEBUG)
%ifdef D32_DEBUG
serial_putchar  equ _debug16_putc
serial_puts     equ _debug16_puts
serial_hex_byte equ _debug16_hex8
serial_hex_word equ _debug16_hex16
serial_crlf     equ _debug16_crlf
%endif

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
    
    ; Create a selector for this memory block
    ; DPMI 0x0000: Allocate selector
    mov ax, 0x0000
    mov cx, 1
    int 0x31
    jc .fail
    mov [cs:ext_mem_sel], ax
    
    ; DPMI 0x0007: Set selector base address
    mov ax, 0x0007
    mov bx, [cs:ext_mem_sel]
    mov cx, [cs:ext_mem_addr+2]     ; High word of linear address
    mov dx, [cs:ext_mem_addr]       ; Low word of linear address
    int 0x31
    jc .fail
    
    ; DPMI 0x0008: Set selector limit (heap_size_actual - 1)
    mov eax, [cs:heap_size_actual]
    dec eax                         ; Limit = size - 1
    mov dx, ax                      ; Low word
    shr eax, 16
    mov cx, ax                      ; High word
    mov ax, 0x0008
    mov bx, [cs:ext_mem_sel]
    int 0x31
    jc .fail
    
    ; DPMI 0x0009: Set access rights (32-bit data, writable)
    mov ax, 0x0009
    mov bx, [cs:ext_mem_sel]
    mov cx, 0xC0F3                  ; 32-bit, present, DPL 3, data, writable
    int 0x31
    jc .fail
    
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
; Internal: Load LOADER.SRL and RUNTIME.D32X
; ============================================================================

load_runtime_bin:
    push bx
    push cx
    push dx
    push si
    push di
    
    DEBUG_PUTS msg_serial_load_loader
    
    ; ========================================
    ; Step 1: Load LOADER.SRL
    ; ========================================
    
    ; Copy "LOADER.SRL" to xfer buffer
    push ds
    push es
    mov ax, [cs:xfer_selector]
    mov es, ax
    xor di, di
    mov si, loader_filename
    mov cx, 11                      ; "LOADER.SRL" + null = 11 bytes
.copy_loader_fname:
    lodsb
    stosb
    loop .copy_loader_fname
    pop es
    pop ds
    
    ; Open LOADER.SRL
    call open_file_16
    cmp ax, -1
    je .fail_loader_open
    mov [cs:rt_file_handle], ax
    
    DEBUG_PUTS msg_serial_opened
    DEBUG_HEX16 ax
    DEBUG_CRLF
    
    ; Get file size
    mov bx, [cs:rt_file_handle]
    call get_file_size_16
    cmp ax, -1
    je .fail_loader_size
    mov [cs:loader_file_size], ax
    mov [cs:loader_file_size+2], dx
    
    DEBUG_PUTS msg_serial_size
    DEBUG_HEX16 dx
    DEBUG_HEX16 ax
    DEBUG_CRLF
    
    ; Read LOADER.SRL into extended memory
    mov bx, [cs:rt_file_handle]
    mov cx, [cs:loader_file_size]
    mov dx, [cs:loader_file_size+2]
    mov edi, [cs:ext_mem_addr]
    call read_file_16
    cmp ax, -1
    je .fail_loader_read
    
    ; Close file
    mov bx, [cs:rt_file_handle]
    call close_file_16
    
    DEBUG_PUTS msg_serial_loader_loaded
    
    ; ========================================
    ; Step 2: Parse SREL header and apply relocations
    ; ========================================
    
    call apply_srel_relocs
    test ax, ax
    jnz .fail_srel
    
    ; ========================================
    ; Step 3: Load RUNTIME.D32X
    ; ========================================
    
    DEBUG_PUTS msg_serial_load_rt
    
    ; Copy "RUNTIME.D32X" to xfer buffer
    push ds
    push es
    mov ax, [cs:xfer_selector]
    mov es, ax
    xor di, di
    mov si, runtime_filename
    mov cx, 13                      ; "RUNTIME.D32X" + null = 13 bytes
.copy_runtime_fname:
    lodsb
    stosb
    loop .copy_runtime_fname
    pop es
    pop ds
    
    ; Open RUNTIME.D32X
    call open_file_16
    cmp ax, -1
    je .fail_runtime_open
    mov [cs:rt_file_handle], ax
    
    DEBUG_PUTS msg_serial_opened
    DEBUG_HEX16 ax
    DEBUG_CRLF
    
    ; Get file size
    mov bx, [cs:rt_file_handle]
    call get_file_size_16
    cmp ax, -1
    je .fail_runtime_size
    mov [cs:runtime_file_size], ax
    mov [cs:runtime_file_size+2], dx
    
    DEBUG_PUTS msg_serial_size
    DEBUG_HEX16 dx
    DEBUG_HEX16 ax
    DEBUG_CRLF
    
    ; Calculate where to load RUNTIME.D32X (after loader, aligned to 16 bytes)
    ; runtime_file_base = loader_base + loader_size (already aligned by apply_srel_relocs)
    mov eax, [cs:loader_base]
    add eax, [cs:loader_size]
    add eax, 15
    and eax, 0xFFFFFFF0             ; Align to 16 bytes
    mov [cs:runtime_file_base], eax
    
    DEBUG_PUTS msg_serial_rt_at
    DEBUG_HEX32 eax
    DEBUG_CRLF
    
    ; Read RUNTIME.D32X into extended memory
    mov bx, [cs:rt_file_handle]
    mov cx, [cs:runtime_file_size]
    mov dx, [cs:runtime_file_size+2]
    mov edi, [cs:runtime_file_base]
    call read_file_16
    cmp ax, -1
    je .fail_runtime_read
    
    ; Close file
    mov bx, [cs:rt_file_handle]
    call close_file_16
    
    DEBUG_PUTS msg_serial_rt_ok
    
    xor ax, ax
    jmp .done

.fail_loader_open:
    DEBUG_PUTS msg_serial_fail_loader
    mov ax, 1
    jmp .done

.fail_loader_size:
.fail_loader_read:
    mov bx, [cs:rt_file_handle]
    call close_file_16
    DEBUG_PUTS msg_serial_fail_loader
    mov ax, 2
    jmp .done

.fail_srel:
    DEBUG_PUTS msg_serial_fail_srel
    mov ax, 3
    jmp .done

.fail_runtime_open:
    DEBUG_PUTS msg_serial_fail_open
    mov ax, 4
    jmp .done

.fail_runtime_size:
.fail_runtime_read:
    mov bx, [cs:rt_file_handle]
    call close_file_16
    DEBUG_PUTS msg_serial_fail_read
    mov ax, 5

.done:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    ret

; Temp storage for runtime loading
rt_file_handle: dw 0
rt_file_size:   dd 0

; ============================================================================
; Internal: Apply SREL relocations to loader
;
; SREL format:
;   Header (12 bytes):
;     magic:       2 bytes ("SR")
;     entry:       2 bytes (entry offset)
;     code_size:   4 bytes
;     reloc_count: 4 bytes
;   Reloc table:  reloc_count * 2 bytes (offsets)
;   Code:         code_size bytes
;
; Relocations: For each offset, add loader_base to the 32-bit value at that offset.
;
; Returns: AX = 0 on success, non-zero on error
; ============================================================================

apply_srel_relocs:
    push bx
    push cx
    push dx
    push si
    push di
    
    DEBUG_PUTS msg_serial_srel_start
    
    ; Get pointer to SREL file in extended memory
    ; We need to use 32-bit addressing via flat selector
    mov eax, [cs:ext_mem_addr]
    
    ; We'll work in 32-bit PM briefly using flat selectors
    ; Save current segments
    push ds
    push es
    
    ; Load flat data selector
    mov bx, [cs:flat_ds]
    mov ds, bx
    mov es, bx
    
    ; EAX = file base, read header
    mov esi, eax
    
    ; Check magic
    mov cx, [esi]                   ; magic
    cmp cx, SREL_MAGIC
    jne .bad_magic
    
    ; Read header fields
    movzx edx, word [esi+2]         ; entry offset
    mov [cs:loader_entry], dx
    
    mov ecx, [esi+4]                ; code_size
    mov [cs:loader_size], ecx
    
    mov ebx, [esi+8]                ; reloc_count
    
    DEBUG_PUTS msg_serial_srel_hdr
    DEBUG_HEX32 ecx                 ; code_size
    DEBUG_PUTC ' '
    DEBUG_HEX16 bx                  ; reloc_count (low word)
    DEBUG_CRLF
    
    ; Calculate code offset = header_size + reloc_table_size
    ; = 12 + reloc_count * 2
    mov eax, ebx
    shl eax, 1                      ; reloc_count * 2
    add eax, SREL_HDR_SIZE          ; + 12
    
    ; loader_base = file_base + code_offset
    mov edi, [cs:ext_mem_addr]
    add edi, eax
    mov [cs:loader_base], edi
    
    DEBUG_PUTS msg_serial_srel_code
    DEBUG_HEX32 edi
    DEBUG_CRLF
    
    ; Copy code section to its final location
    ; Actually, for SREL the code stays in place - we just relocate it
    ; (The code is already at file_base + code_offset)
    
    ; Apply relocations
    ; ESI = file_base
    ; EDI = loader_base (code start)
    ; EBX = reloc_count
    mov esi, [cs:ext_mem_addr]
    add esi, SREL_HDR_SIZE          ; ESI = reloc table start
    
    test ebx, ebx
    jz .no_relocs
    
    DEBUG_PUTS msg_serial_srel_relocs
    
.reloc_loop:
    ; Read reloc offset (16-bit)
    movzx eax, word [esi]
    add esi, 2
    
    ; Patch location = loader_base + offset
    mov ecx, edi
    add ecx, eax
    
    ; Add loader_base to the 32-bit value at that location
    add dword [ecx], edi
    
    dec ebx
    jnz .reloc_loop
    
.no_relocs:
    ; Restore segments
    pop es
    pop ds
    
    DEBUG_PUTS msg_serial_srel_done
    
    xor ax, ax
    jmp .done_srel

.bad_magic:
    pop es
    pop ds
    DEBUG_PUTS msg_serial_srel_bad_magic
    mov ax, 1

.done_srel:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    ret

; ============================================================================
; Internal: Call loader _start
;
; The loader is called with:
;   _start(heap_base, heap_size, rt_file_base, rt_file_size)
;
; The loader will then load RUNTIME.D32X and call its _start.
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
    
    ; Calculate all linear addresses BEFORE switching to flat selectors
    ; (Need DPMI calls which require normal selectors)
    
    ; Get CS base using DPMI 0x0006
    mov ax, 0x0006
    mov bx, [cs:pm_cs]
    int 0x31                        ; CX:DX = linear base of CS
    jc .fail
    
    ; Save CS linear base
    movzx eax, cx
    shl eax, 16
    mov ax, dx
    mov [cs:cs_linear_base], eax
    
    ; Linear address of trampoline = base + trampoline_32
    add eax, trampoline_32
    mov [cs:trampoline_linear], eax
    
    ; Return offset (within our code segment, not linear address!)
    ; For retf, we need the offset within pm_cs, which is just .return_from_32
    mov eax, .return_from_32
    mov [cs:return_linear], eax
    
    ; Now switch to flat data segments
    mov ax, [cs:flat_ds]
    mov ds, ax
    mov es, ax
    mov ss, ax
    
    ; Set up 32-bit stack at top of allocated memory
    mov eax, [cs:ext_mem_addr]
    add eax, [cs:heap_size_actual]
    sub eax, 0x100
    mov esp, eax
    
    ; Stack layout for trampoline (pushed in reverse order):
    ; [esp+0]  = flat_cs         (target for our retf)
    ; [esp+4]  = trampoline_linear
    ; [esp+8]  = pm_cs           (return selector)
    ; [esp+12] = return_linear   (return offset)
    ; [esp+16] = loader_base
    ; [esp+20] = heap_base
    ; [esp+24] = heap_size
    ; [esp+28] = rt_file_base
    ; [esp+32] = rt_file_size
    
    ; Push rt_file_size
    push dword [cs:runtime_file_size]
    
    ; Push rt_file_base
    push dword [cs:runtime_file_base]
    
    ; Push heap_size
    push dword [cs:heap_size_actual]
    
    ; Push heap_base = ext_mem_addr + runtime_file_base + runtime_file_size (aligned)
    ; Actually, heap starts after both loader and runtime file
    mov eax, [cs:runtime_file_base]
    add eax, [cs:runtime_file_size]
    add eax, 0xFFF
    and eax, 0xFFFFF000             ; Align to 4KB
    push eax
    
    ; Push loader_base
    push dword [cs:loader_base]
    
    ; Push return address (for trampoline to retf back)
    push dword [cs:return_linear]
    movzx eax, word [cs:pm_cs]
    push eax                        ; Push as dword for alignment
    
    ; Push target address (for our retf)
    push dword [cs:trampoline_linear]
    movzx eax, word [cs:flat_cs]
    push eax                        ; Push as dword for alignment
    
    ; Debug: print 'J' before jump
    push eax
    push edx
    mov edx, 0x3FD
.wait_j:
    in al, dx
    test al, 0x20
    jz .wait_j
    mov edx, 0x3F8
    mov al, 'J'
    out dx, al
    pop edx
    pop eax
    
    ; Far jump via retf (will pop target from stack)
    ; Note: retf expects [esp]=offset, [esp+4]=selector in 32-bit mode
    ; But we pushed selector then offset... let me fix
    ; Actually with o32 retf in 16-bit mode: pops 32-bit EIP then 16-bit CS
    ; Our stack: [esp]=flat_cs(dword), [esp+4]=trampoline_linear
    ; Need to swap!
    pop eax                         ; flat_cs
    pop ebx                         ; trampoline_linear
    push eax                        ; Now: [esp]=flat_cs
    push ebx                        ; Now: [esp]=trampoline_linear, [esp+4]=flat_cs
    ; Wait, that's still wrong for retf which pops offset THEN selector
    ; Let me think: retf pops EIP first, then CS
    ; So we need: [esp]=offset, [esp+4]=selector
    ; After my swap: [esp]=trampoline_linear(offset), [esp+4]=flat_cs(selector)
    ; That's correct!
    
    o32 retf
    
.return_from_32:
    ; Return here after trampoline does far return
    ; NOTE: SS:ESP still points to extended memory!
    ; Don't use stack until we restore SS:SP
    ; EAX contains return value from loader - MUST PRESERVE IT!
    
    ; Save return value in EBX (not used by debug code)
    mov ebx, eax
    
    ; Debug without stack (clobbers AX, DX)
    mov dx, 0x3FD
.wait_z:
    in al, dx
    test al, 0x20
    jz .wait_z
    mov dx, 0x3F8
    mov al, 'Z'
    out dx, al
    
    ; Restore return value
    mov eax, ebx
    
    ; Restore 16-bit segments and stack (use BX to preserve EAX)
    mov bx, [cs:pm_ds]
    mov ds, bx
    mov es, bx
    
    ; Clear high bits of ESP before restoring SP
    ; (In 16-bit mode, mov sp only sets low 16 bits!)
    movzx esp, word [cs:saved_sp]
    mov ss, bx                      ; SS must be set AFTER ESP is valid
    
    ; EAX contains return value from _start (code_base or 0 on error)
    mov [cs:init_result], eax
    
    ; Store code_base as runtime_base (for runtime function calls)
    ; If 0, runtime init failed
    test eax, eax
    jz .loader_failed
    mov [cs:runtime_base], eax
    
    xor ax, ax                      ; Success
    jmp .done
    
.loader_failed:
    mov ax, 1                       ; Error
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
; 32-bit Trampoline (executed with CS=flat_cs)
; Stack on entry after retf jump:
;   [esp+0]  = pm_cs (dword, return selector)
;   [esp+4]  = return_linear (return offset)
;   [esp+8]  = loader_base
;   [esp+12] = heap_base  
;   [esp+16] = heap_size
;   [esp+20] = rt_file_base
;   [esp+24] = rt_file_size
; ============================================================================
[BITS 32]
trampoline_32:
    ; Debug: print '3' to confirm we're in 32-bit mode
    push eax
    push edx
    mov edx, 0x3FD
.wait_3:
    in al, dx
    test al, 0x20
    jz .wait_3
    mov edx, 0x3F8
    mov al, '3'
    out dx, al
    pop edx
    pop eax
    
    ; Get loader_base from stack
    mov eax, [esp+8]                ; loader_base
    add eax, LOADER_START           ; _start offset (always 0 for SREL)
    
    ; Debug: print 'A' and the address we'll call
    push eax
    push edx
    mov edx, 0x3FD
.wait_a:
    in al, dx
    test al, 0x20
    jz .wait_a
    mov edx, 0x3F8
    mov al, 'A'
    out dx, al
    pop edx
    pop eax
    
    ; Set up arguments for loader._start(heap_base, heap_size, rt_file_base, rt_file_size)
    ; cdecl: push rightmost arg first
    push dword [esp+24]             ; rt_file_size
    push dword [esp+24]             ; rt_file_base (offset adjusted after first push)
    push dword [esp+24]             ; heap_size (offset adjusted after two pushes)
    push dword [esp+24]             ; heap_base (offset adjusted after three pushes)
    
    ; Debug: print 'B' before call
    push eax
    push edx
    mov edx, 0x3FD
.wait_b:
    in al, dx
    test al, 0x20
    jz .wait_b
    mov edx, 0x3F8
    mov al, 'B'
    out dx, al
    pop edx
    pop eax
    
    ; Call loader._start
    call eax
    add esp, 16                     ; Clean up 4 arguments
    
    ; Debug: print 'R' if we returned from _start
    push eax
    push edx
    mov edx, 0x3FD
.wait_r:
    in al, dx
    test al, 0x20
    jz .wait_r
    mov edx, 0x3F8
    mov al, 'R'
    out dx, al
    pop edx
    pop eax
    
    ; Return value is in EAX - save it
    mov ebx, eax
    
    ; Debug: print 'X' before return setup
    push eax
    push edx
    mov edx, 0x3FD
.wait_x:
    in al, dx
    test al, 0x20
    jz .wait_x
    mov edx, 0x3F8
    mov al, 'X'
    out dx, al
    pop edx
    pop eax
    
    ; Return to 16-bit code
    ; Stack is now: [esp+0]=pm_cs, [esp+4]=return_linear, [esp+8]=loader_base, ...
    ; (args were cleaned up, debug pushes were popped)
    ; For o32 retf we need: [esp]=32-bit offset, [esp+4]=32-bit selector
    mov ecx, [esp+4]                ; return_linear (offset)
    mov edx, [esp+0]                ; pm_cs (selector)
    
    ; Debug: print return values
    ; Print low byte of selector (should be 0x87)
    push eax
    push edx
    mov eax, edx
    and al, 0x0F
    add al, '0'
    cmp al, '9'
    jbe .sel_ok
    add al, 7
.sel_ok:
    push eax
    mov dx, 0x3FD
.wait_sel:
    in al, dx
    test al, 0x20
    jz .wait_sel
    pop eax
    mov dx, 0x3F8
    out dx, al
    pop edx
    pop eax
    
    ; Skip: pm_cs, return_linear, loader_base, heap_base, heap_size, rt_file_base, rt_file_size
    add esp, 28
    push edx                        ; selector (32-bit push)
    push ecx                        ; offset (32-bit push)
    ; Now: [esp]=offset, [esp+4]=selector
    
    mov eax, ebx                    ; Restore return value
    
    ; Debug: print 'Y' right before retf
    push eax
    push edx
    mov edx, 0x3FD
.wait_y:
    in al, dx
    test al, 0x20
    jz .wait_y
    mov edx, 0x3F8
    mov al, 'Y'
    out dx, al
    pop edx
    pop eax
    
    o32 retf                        ; Far return to 16-bit code

[BITS 16]
; ============================================================================

; ============================================================================
; Generic Runtime Function Call
; ============================================================================
;
; call_runtime_func - Call a 32-bit runtime function
;
; Before calling, set up call_desc:
;   call_desc.func_offset = offset from runtime_base
;   call_desc.arg_count = number of arguments (0-4)
;   call_desc.args[0..3] = arguments (32-bit each)
;
; Returns:
;   call_desc.result = return value from function
;   AX = 0 on success, -1 on error
;
; ============================================================================

call_runtime_func:
    push bx
    push cx
    push dx
    push si
    push di
    
    ; Save 16-bit state
    mov [cs:saved_sp], sp
    mov [cs:saved_ss], ss
    
    ; Calculate linear address of generic trampoline
    ; Use previously calculated CS base
    mov eax, [cs:cs_linear_base]
    add eax, trampoline_32_generic
    mov [cs:trampoline_linear], eax
    
    ; Return offset (within pm_cs)
    mov eax, .return_from_32
    mov [cs:return_linear], eax
    
    ; Calculate target function address: runtime_base + func_offset
    mov eax, [cs:runtime_base]
    add eax, [cs:call_desc.func_offset]
    mov [cs:call_target], eax
    
    ; Get arg count for later
    mov ecx, [cs:call_desc.arg_count]
    cmp ecx, 4
    ja .bad_args
    mov [cs:call_arg_count], ecx
    
    ; Switch to flat data segments
    mov ax, [cs:flat_ds]
    mov ds, ax
    mov es, ax
    mov ss, ax
    
    ; Set up 32-bit stack at top of allocated memory
    mov eax, [cs:ext_mem_addr]
    add eax, [cs:heap_size_actual]
    sub eax, 0x200                      ; Leave space (different from init_runtime)
    mov esp, eax
    
    ; Stack layout (pushed in reverse):
    ; [top]    = flat_cs (for our retf)
    ; [top+4]  = trampoline_linear
    ; [top+8]  = pm_cs (return selector)
    ; [top+12] = return_linear (return offset)
    ; [top+16] = call_target (32-bit func address)
    ; [top+20] = arg_count
    ; [top+24+] = args...
    
    ; Push arguments from call_desc (right to left for cdecl)
    mov ecx, [cs:call_arg_count]
    test ecx, ecx
    jz .args_done
    
    ; Push args in reverse order
    cmp ecx, 4
    jb .skip_arg3
    push dword [cs:call_desc.args + 12]
.skip_arg3:
    cmp ecx, 3
    jb .skip_arg2
    push dword [cs:call_desc.args + 8]
.skip_arg2:
    cmp ecx, 2
    jb .skip_arg1
    push dword [cs:call_desc.args + 4]
.skip_arg1:
    push dword [cs:call_desc.args + 0]
    
.args_done:
    ; Push arg_count
    push dword [cs:call_arg_count]
    
    ; Push target address
    push dword [cs:call_target]
    
    ; Push return info
    push dword [cs:return_linear]
    movzx eax, word [cs:pm_cs]
    push eax
    
    ; Push target info for retf
    push dword [cs:trampoline_linear]
    movzx eax, word [cs:flat_cs]
    push eax
    
    ; Swap for retf (needs offset then selector)
    pop eax                             ; flat_cs
    pop ebx                             ; trampoline_linear
    push eax                            ; selector
    push ebx                            ; offset
    
    o32 retf
    
.return_from_32:
    ; Return from 32-bit code
    ; EAX contains return value
    
    ; Restore 16-bit segments and stack
    mov bx, [cs:pm_ds]
    mov ds, bx
    mov es, bx
    movzx esp, word [cs:saved_sp]
    mov ss, bx
    
    ; Store result
    mov [cs:call_desc.result], eax
    
    xor ax, ax                          ; Success
    jmp .done

.bad_args:
    ; Restore segments first
    mov ax, [cs:pm_ds]
    mov ds, ax
    mov es, ax
    movzx esp, word [cs:saved_sp]
    mov ss, ax
    mov ax, -1

.done:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    ret

; ============================================================================
; Generic 32-bit Trampoline
; ============================================================================
; Stack on entry after retf:
;   [esp+0]  = pm_cs (return selector)
;   [esp+4]  = return_linear (return offset)
;   [esp+8]  = call_target (32-bit func address)
;   [esp+12] = arg_count
;   [esp+16+] = function arguments
;
[BITS 32]
trampoline_32_generic:
    ; Debug: print 'G' to confirm we're in generic trampoline
    push eax
    push edx
    mov edx, 0x3FD
.wait_g:
    in al, dx
    test al, 0x20
    jz .wait_g
    mov edx, 0x3F8
    mov al, 'G'
    out dx, al
    pop edx
    pop eax
    
    ; Stack on entry:
    ;   [esp+0]  = pm_cs (return selector)
    ;   [esp+4]  = return_linear (return offset)
    ;   [esp+8]  = call_target (32-bit func address)
    ;   [esp+12] = arg_count
    ;   [esp+16+] = function arguments
    
    ; Save return info for later (ESI, EDI are callee-saved in cdecl)
    mov esi, [esp+0]                    ; pm_cs
    mov edi, [esp+4]                    ; return_linear
    
    ; Get target function and arg count
    mov eax, [esp+8]                    ; call_target
    mov ecx, [esp+12]                   ; arg_count
    
    ; We need to rearrange stack so args are at top for the call
    ; Currently: [pm_cs][return_linear][call_target][arg_count][arg0][arg1]...
    ; Need:      [arg0][arg1]... (with return info saved elsewhere)
    
    ; Skip the header to get to args
    add esp, 16                         ; Now ESP points to arg0
    
    ; Save arg_count in EBP (callee-saved in cdecl)
    ; We'll use EBP to hold arg_count across the call
    push ebp
    mov ebp, ecx                        ; Save arg_count in EBP
    
    ; Debug: print 'C' before call
    push eax
    push edx
    mov edx, 0x3FD
.wait_c:
    in al, dx
    test al, 0x20
    jz .wait_c
    mov edx, 0x3F8
    mov al, 'C'
    out dx, al
    pop edx
    pop eax
    
    ; Stack now: [saved_ebp][arg0][arg1]...
    ; But cdecl expects args at [esp], we have them at [esp+4]
    ; Two options: 
    ; 1. Accept the extra 4 bytes overhead (args at wrong offset)
    ; 2. Restructure to save EBP elsewhere
    ; Let's try option 2: save/restore EBP around just the call
    
    ; Restore EBP temporarily, save arg_count elsewhere
    ; Use EBX since it's also callee-saved
    pop ebp                             ; Restore original EBP
    mov ebx, ecx                        ; Save arg_count in EBX
    
    ; Call the function - args are now at [esp], [esp+4], etc.
    call eax
    
    ; Debug: print 'r' after return
    push eax
    push edx
    mov edx, 0x3FD
.wait_r:
    in al, dx
    test al, 0x20
    jz .wait_r
    mov edx, 0x3F8
    mov al, 'r'
    out dx, al
    pop edx
    pop eax
    
    ; EAX = return value
    ; EBX = arg_count (preserved by callee per cdecl)
    ; ESI = pm_cs (preserved)
    ; EDI = return_linear (preserved)
    
    ; Clean up args from stack
    mov ecx, ebx                        ; Get arg_count back
    shl ecx, 2                          ; arg_count * 4
    add esp, ecx
    
    ; Set up far return using saved ESI (pm_cs) and EDI (return_linear)
    push esi                            ; selector
    push edi                            ; offset
    
    o32 retf

[BITS 16]

; ============================================================================
; Internal: Call rt_load_library (LEGACY - to be removed)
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
    
    ; Switch to 32-bit stack (use top of allocated memory)
    mov ss, [cs:flat_ds]
    mov eax, [cs:ext_mem_addr]
    add eax, [cs:heap_size_actual]
    sub eax, 0x100
    mov esp, eax
    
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
    
    ; Switch to 32-bit stack (use top of allocated memory)
    mov ss, [cs:flat_ds]
    mov eax, [cs:ext_mem_addr]
    add eax, [cs:heap_size_actual]
    sub eax, 0x100
    mov esp, eax
    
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
; 16-bit PM File I/O (using DPMI 0x0300 real-mode interrupt simulation)
; ============================================================================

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
    
    DEBUG_PUTC '['
    
    ; Zero the DPMI regs structure (DS already points to data segment)
    mov di, dpmi_regs
    mov cx, 26
    xor ax, ax
.zero_open:
    mov [di], ax
    add di, 2
    loop .zero_open
    
    DEBUG_PUTC '1'
    
    ; AH=3Dh AL=00h (open for reading)
    mov word [dpmi_regs+28], 0x3D00
    
    ; DS:DX = xfer buffer (filename)
    mov ax, [cs:xfer_segment]
    mov [dpmi_regs+36], ax       ; DS = xfer segment
    mov word [dpmi_regs+20], 0   ; DX = 0
    
    DEBUG_PUTC '2'
    
    ; Debug: print xfer segment
    DEBUG_PUTS msg_dbg_xfer
    DEBUG_HEX16 [cs:xfer_segment]
    DEBUG_CRLF
    
    ; Debug: print ES:DI
    push ds
    pop es
    mov di, dpmi_regs
    DEBUG_PUTS msg_dbg_esdi
    DEBUG_HEX16 es
    DEBUG_PUTC ':'
    DEBUG_HEX16 di
    DEBUG_CRLF
    
    ; Debug: print dpmi_regs contents (AX, DS, DX)
    DEBUG_PUTS msg_dbg_regs
    DEBUG_PUTS msg_dbg_ax
    DEBUG_HEX16 [dpmi_regs+28]
    DEBUG_PUTC ' '
    DEBUG_PUTS msg_dbg_ds
    DEBUG_HEX16 [dpmi_regs+36]
    DEBUG_PUTC ' '
    DEBUG_PUTS msg_dbg_dx
    DEBUG_HEX16 [dpmi_regs+20]
    DEBUG_CRLF
    
    ; Call INT 21h via DPMI 0x0300
    ; Zero high bits of all registers to prevent GPF in CWSDPMI
    xor eax, eax
    xor ebx, ebx
    xor ecx, ecx
    xor edi, edi
    
    mov ax, 0x0300
    mov bl, 0x21
    push ds
    pop es
    mov di, dpmi_regs
    
    int 0x31
    
    ; Debug: DPMI returned
    pushf
    DEBUG_PUTS msg_dbg_dpmi_ret
    popf
    
    jc .open_fail_carry
    
    DEBUG_PUTC '3'
    
    ; Check carry in returned flags
    test word [dpmi_regs+32], 1
    jnz .open_fail_flags
    
    mov ax, [dpmi_regs+28]       ; AX = file handle
    jmp .open_done

.open_fail_carry:
    DEBUG_PUTS msg_dbg_fail_carry
    DEBUG_PUTS msg_dbg_dos_err
    DEBUG_HEX16 [dpmi_regs+28]
    DEBUG_CRLF
    DEBUG_PUTC 'C'
    mov ax, -1
    jmp .open_exit

.open_fail_flags:
    DEBUG_PUTS msg_dbg_fail_flags
    DEBUG_PUTC 'F'
    mov ax, -1
    jmp .open_exit

.open_done:
    DEBUG_PUTC ']'

.open_exit:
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
    
    ; Debug: print handle
    DEBUG_PUTS msg_dbg_size_entry
    DEBUG_HEX16 bx
    DEBUG_CRLF
    
    mov [cs:temp_handle], bx
    
    ; Zero regs (DS points to data segment where dpmi_regs is)
    mov di, dpmi_regs
    mov cx, 26
    xor ax, ax
.zero_size:
    mov [di], ax                    ; Use DS:DI, not CS:DI!
    add di, 2
    loop .zero_size
    
    ; Seek to end: AH=42h AL=02h
    mov word [dpmi_regs+28], 0x4202
    mov ax, [cs:temp_handle]
    mov [dpmi_regs+16], ax          ; BX = handle
    mov word [dpmi_regs+20], 0      ; DX = 0
    mov word [dpmi_regs+24], 0      ; CX = 0
    
    ; Debug: print dpmi_regs setup
    DEBUG_PUTS msg_dbg_size_regs
    DEBUG_HEX16 [dpmi_regs+28]
    DEBUG_PUTC ' '
    DEBUG_HEX16 [dpmi_regs+16]
    DEBUG_CRLF
    
    ; Zero high bits of all registers to prevent GPF in CWSDPMI
    xor eax, eax
    xor ebx, ebx
    xor ecx, ecx
    xor edi, edi
    
    mov ax, 0x0300
    mov bl, 0x21
    push ds
    pop es
    mov di, dpmi_regs
    int 0x31
    
    ; Debug: DPMI returned
    pushf
    DEBUG_PUTS msg_dbg_size_dpmi
    popf
    
    jc .size_fail
    
    test word [dpmi_regs+32], 1
    jnz .size_fail
    
    ; Save size (DX:AX)
    mov ax, [dpmi_regs+28]          ; AX
    mov [cs:temp_size], ax
    mov ax, [dpmi_regs+20]          ; DX
    mov [cs:temp_size+2], ax
    
    ; Seek back to start: AH=42h AL=00h
    mov di, dpmi_regs
    mov cx, 26
    xor ax, ax
.zero_size2:
    mov [di], ax                    ; Use DS:DI
    add di, 2
    loop .zero_size2
    
    mov word [dpmi_regs+28], 0x4200
    mov ax, [cs:temp_handle]
    mov [dpmi_regs+16], ax
    mov word [dpmi_regs+20], 0
    mov word [dpmi_regs+24], 0
    
    ; Zero high bits of all registers to prevent GPF in CWSDPMI
    xor eax, eax
    xor ebx, ebx
    xor ecx, ecx
    xor edi, edi
    
    mov ax, 0x0300
    mov bl, 0x21
    push ds
    pop es
    mov di, dpmi_regs
    int 0x31
    
    ; Return saved size
    mov ax, [cs:temp_size]
    mov dx, [cs:temp_size+2]
    jmp .size_done

.size_fail:
    DEBUG_PUTS msg_dbg_size_fail
    ; Print error info from dpmi_regs (AX=error, FLAGS)
    DEBUG_PUTS msg_dbg_size_err
    DEBUG_HEX16 [dpmi_regs+28]
    DEBUG_PUTC ' '
    DEBUG_HEX16 [dpmi_regs+32]
    DEBUG_CRLF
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
; BX = handle, EDI = dest (flat 32-bit address), DX:CX = size
; xfer buffer used for transfer
; Returns: DX:AX = bytes read or AX=-1
; Read file via DPMI 0x0300 into extended memory
; BX = handle, CX:DX = size, EDI = 32-bit destination address
; Returns: DX:AX = bytes read, or AX=-1 on error
read_file_16:
    push bx
    push si
    push di
    push bp
    push es
    
    mov [rf_handle], bx
    mov [rf_dest], edi
    mov [rf_remaining], cx
    mov [rf_remaining+2], dx
    mov word [rf_total], 0
    mov word [rf_total+2], 0
    
    DEBUG_PUTS msg_dbg_read_seek_ok
    DEBUG_CRLF
    
    ; Debug: print ext_mem_addr (destination base)
    DEBUG_PUTC 'D'
    DEBUG_PUTC '='
    mov eax, [ext_mem_addr]
    push eax
    shr eax, 16
    DEBUG_HEX16 ax
    pop eax
    DEBUG_HEX16 ax
    DEBUG_CRLF
    
.rf_loop:
    ; Check if done
    mov ax, [rf_remaining]
    or ax, [rf_remaining+2]
    jz .rf_ok
    
    ; Chunk size = min(remaining, 4096)
    mov cx, [rf_remaining]
    mov dx, [rf_remaining+2]
    test dx, dx
    jnz .rf_big_chunk
    cmp cx, 4096
    jbe .rf_chunk_ok
.rf_big_chunk:
    mov cx, 4096
.rf_chunk_ok:
    mov [rf_chunk], cx
    
    ; Zero regs
    mov di, dpmi_regs
    push cx
    mov cx, 26
    xor ax, ax
.rf_zero:
    mov [di], ax
    add di, 2
    loop .rf_zero
    pop cx
    
    ; AH=3Fh (read file)
    mov word [dpmi_regs+28], 0x3F00
    mov ax, [rf_handle]
    mov [dpmi_regs+16], ax
    mov ax, [rf_chunk]
    mov [dpmi_regs+24], ax
    mov ax, [xfer_segment]
    mov [dpmi_regs+36], ax
    mov [dpmi_regs+34], ax
    mov word [dpmi_regs+20], 0
    
    ; Zero high bits
    xor eax, eax
    xor ebx, ebx
    xor ecx, ecx
    xor edx, edx
    xor esi, esi
    xor edi, edi
    xor ebp, ebp
    movzx esp, sp
    
    ; DPMI call
    mov ax, 0x0300
    mov bl, 0x21
    push ds
    pop es
    mov di, dpmi_regs
    
    int 0x31
    
    jc .rf_fail
    test word [dpmi_regs+32], 1
    jnz .rf_fail
    
    mov cx, [dpmi_regs+28]
    test cx, cx
    jz .rf_ok
    
    ; Print progress dot (serial only)
    push ax
    push dx
    mov dx, 0x3FD
.wait_dot:
    in al, dx
    test al, 0x20
    jz .wait_dot
    mov dx, 0x3F8
    mov al, '.'
    out dx, al
    pop dx
    pop ax
    
    ; Copy from xfer buffer to extended memory
    push cx
    push ds
    push es
    
    ; Source: offset 0 in xfer_selector
    xor si, si
    
    ; Destination: offset within ext_mem_sel
    ; rf_dest is absolute, convert to offset
    mov edi, [cs:rf_dest]
    sub edi, [cs:ext_mem_addr]
    mov di, di                      ; Use 16-bit DI (low word)
    
    ; DS = xfer_selector, ES = ext_mem_sel
    mov ax, [cs:xfer_selector]
    mov ds, ax
    mov ax, [cs:ext_mem_sel]
    mov es, ax
    
    ; CX still has bytes to copy
    rep movsb
    
    ; Debug: print 'C' after copy
    push ax
    push dx
    mov dx, 0x3FD
.wait_c:
    in al, dx
    test al, 0x20
    jz .wait_c
    mov dx, 0x3F8
    mov al, 'C'
    out dx, al
    pop dx
    pop ax
    
    pop es
    pop ds
    pop cx
    
    ; Update counters
    add [rf_dest], cx
    adc word [rf_dest+2], 0
    add [rf_total], cx
    adc word [rf_total+2], 0
    sub [rf_remaining], cx
    sbb word [rf_remaining+2], 0
    
    ; If read less than requested, EOF
    cmp cx, [rf_chunk]
    jb .rf_ok
    
    jmp .rf_loop

.rf_seek_fail:
    DEBUG_PUTS msg_dbg_read_seek_fail
    mov ax, -1
    mov dx, -1
    jmp .rf_done

.rf_fail:
    mov ax, -1
    mov dx, -1
    jmp .rf_done

.rf_ok:
    DEBUG_PUTS msg_dbg_read_ok
    DEBUG_HEX16 [rf_total+2]
    DEBUG_HEX16 [rf_total]
    DEBUG_CRLF
    mov ax, [rf_total]
    mov dx, [rf_total+2]

.rf_done:
    pop es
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
    
    ; Zero regs (dpmi_regs is in data segment, use DS)
    mov di, dpmi_regs
    mov cx, 26
    xor ax, ax
.zero_close:
    mov [di], ax                        ; Use DS:DI, not CS:DI
    add di, 2
    loop .zero_close
    
    mov word [dpmi_regs+28], 0x3E00     ; AH=3Eh
    mov [dpmi_regs+16], bx              ; BX = handle
    
    ; Zero high bits of all registers to prevent GPF in CWSDPMI
    xor eax, eax
    xor ebx, ebx
    xor ecx, ecx
    xor edi, edi
    
    mov ax, 0x0300
    mov bl, 0x21
    push ds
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
msg_init:       db "DOS32X Init...", 13, 10, 0
msg_ok:         db "DOS32X Ready.", 13, 10, 0
msg_no_dpmi:    db "Error: No DPMI", 13, 10, 0
msg_dbg_alloc:  db "  Alloc priv...", 0
msg_dbg_pm:     db "OK", 13, 10, "  Enter PM...", 0
msg_dbg_pm_ok:  db "OK", 13, 10, 0
msg_dbg_sel:    db "  Setup sel...", 0

; Serial debug messages
msg_serial_init:        db "[DOS32X] d32_init() called", 13, 10, 0
msg_serial_dpmi_ok:     db "[DOS32X] DPMI host detected", 13, 10, 0
msg_serial_pm_enter:    db "[DOS32X] Entering protected mode...", 13, 10, 0
msg_serial_pm_ok:       db "[DOS32X] Now in PM - ", 0
msg_serial_load:        db "[DOS32X] d32_load() called", 13, 10, 0
msg_serial_getfunc:     db "[DOS32X] d32_get_func() called", 13, 10, 0
msg_serial_stub:        db "[DOS32X] Returning stub function at ", 0
msg_serial_err:         db "[DOS32X] ERROR: ", 0
msg_serial_load_result: db "[DOS32X] Library loaded, handle=", 0
msg_serial_func_result: db "[DOS32X] Callback allocated: ", 0
msg_not_init:           db "not initialized", 13, 10, 0
msg_call_fail:          db "runtime call failed", 13, 10, 0
msg_func_not_found:     db "function not found", 13, 10, 0
msg_cb_alloc_fail:      db "callback alloc failed", 13, 10, 0
msg_serial_export_found: db "[DOS32X] Export found at ", 0
msg_load_fail:          db "library load failed", 13, 10, 0
msg_thunk_alloc_fail:   db "thunk alloc failed", 13, 10, 0
msg_dbg_export_count:   db "[DOS32X] Export count: ", 0
msg_dbg_thunk_alloc:    db "[DOS32X] Thunks allocated for lib ", 0
msg_dbg_thunk_write:    db "[DOS32X] Writing thunk for lib ", 0
msg_no_thunk:           db "no thunk memory", 13, 10, 0
msg_cb_full:            db "callback table full", 13, 10, 0

; Runtime loading messages
msg_serial_load_loader: db "[DOS32X] Loading LOADER.SRL...", 13, 10, 0
msg_serial_load_rt:     db "[DOS32X] Loading RUNTIME.D32X...", 13, 10, 0
msg_serial_opened:      db "[DOS32X] File opened, handle=", 0
msg_serial_size:        db "[DOS32X] File size=", 0
msg_serial_read:        db "[DOS32X] Bytes read=", 0
msg_serial_rt_ok:       db "[DOS32X] Runtime loaded OK", 13, 10, 0
msg_serial_rt_at:       db "[DOS32X] Runtime at ", 0
msg_serial_loader_loaded: db "[DOS32X] Loader loaded, applying SREL relocs", 13, 10, 0
msg_serial_fail_loader: db "[DOS32X] FAIL: Cannot load LOADER.SRL", 13, 10, 0
msg_serial_fail_srel:   db "[DOS32X] FAIL: SREL relocation failed", 13, 10, 0
msg_serial_srel_start:  db "[DOS32X] SREL: parsing header...", 13, 10, 0
msg_serial_srel_hdr:    db "[DOS32X] SREL: code_size=", 0
msg_serial_srel_code:   db "[DOS32X] SREL: code at ", 0
msg_serial_srel_relocs: db "[DOS32X] SREL: applying relocs", 13, 10, 0
msg_serial_srel_done:   db "[DOS32X] SREL: done", 13, 10, 0
msg_serial_srel_bad_magic: db "[DOS32X] SREL: bad magic", 13, 10, 0
msg_rt_skip:            db "[DOS32X] Skipping runtime init (TODO)", 13, 10, 0
msg_serial_fail_open:   db "[DOS32X] FAIL: Cannot open RUNTIME.D32X", 13, 10, 0
msg_serial_fail_size:   db "[DOS32X] FAIL: Cannot get file size", 13, 10, 0
msg_serial_fail_read:   db "[DOS32X] FAIL: Cannot read file", 13, 10, 0
msg_dbg_xfer:           db "[DOS32X] xfer_segment=", 0
msg_dbg_esdi:           db "[DOS32X] ES:DI=", 0
msg_dbg_dpmi_ret:       db "[DOS32X] DPMI 0300 returned", 13, 10, 0
msg_dbg_fail_carry:     db "[DOS32X] FAIL: Carry set", 13, 10, 0
msg_dbg_fail_flags:     db "[DOS32X] FAIL: Flags carry", 13, 10, 0
msg_dbg_fname:          db "[DOS32X] Filename in xfer: ", 0
msg_dbg_dos_err:        db "[DOS32X] DOS error code: ", 0
msg_dbg_regs:           db "[DOS32X] dpmi_regs: ", 0
msg_dbg_ax:             db "AX=", 0
msg_dbg_ds:             db "DS=", 0
msg_dbg_dx:             db "DX=", 0
msg_dbg_size_entry:     db "[DOS32X] get_file_size handle=", 0
msg_dbg_size_regs:      db "[DOS32X] seek AX:BX=", 0
msg_dbg_size_dpmi:      db "[DOS32X] seek DPMI returned", 13, 10, 0
msg_dbg_size_fail:      db "[DOS32X] seek DPMI FAIL", 13, 10, 0
msg_dbg_size_err:       db "[DOS32X] seek err AX:FLAGS=", 0
msg_dbg_read_entry:     db "[DOS32X] read_file handle=", 0
msg_dbg_read_full:      db "[DOS32X] regs EDI:ESI:EBP:res=", 0
msg_dbg_read_regs:      db "[DOS32X] regs BX:DX:CX:AX=", 0
msg_dbg_read_segs:      db "[DOS32X] segs FL:ES:DS:FS:GS=", 0
msg_dbg_read_esdi:      db "[DOS32X] read ES:DI=", 0
msg_dbg_read_seek:      db "[DOS32X] seek to start...", 0
msg_dbg_read_seek_ok:   db "[DOS32X] seek OK", 0
msg_dbg_read_seek_fail: db "[DOS32X] seek FAILED", 0
msg_dbg_read_seek2:     db "[DOS32X] seek ES:DI=", 0
msg_dbg_read_ok:        db "[DOS32X] Read complete, bytes=", 0

; Loader and runtime filenames
loader_filename:  db "LOADER.SRL", 0
runtime_filename: db "RUNTIME.D32X", 0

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
rt_call_addr:       dd 0            ; Far call address
rt_call_seg:        dw 0            ; Far call segment
trampoline_linear:  dd 0            ; Linear address of 32-bit trampoline
return_linear:      dd 0            ; Linear address of return point
cs_linear_base:     dd 0            ; Linear base of our CS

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
ext_mem_sel:        dw 0            ; Selector for extended memory block
heap_size_actual:   dd 0
runtime_base:       dd 0            ; Where runtime is actually loaded

; SREL loader state
loader_base:        dd 0            ; Where LOADER.SRL is loaded
loader_size:        dd 0            ; Size of LOADER.SRL code
loader_entry:       dw 0            ; Entry offset in loader
loader_file_size:   dd 0            ; Total LOADER.SRL file size

; Runtime D32 file (passed to loader)
runtime_file_base:  dd 0            ; Where RUNTIME.D32X file is loaded
runtime_file_size:  dd 0            ; Size of RUNTIME.D32X file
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
temp_func_addr:     dd 0

; Call descriptor for call_runtime_func
call_desc:
.func_offset:       dd 0                ; Offset from runtime_base
.arg_count:         dd 0                ; Number of 32-bit arguments (0-4)
.args:              dd 0, 0, 0, 0       ; Up to 4 arguments
.result:            dd 0                ; Return value

; Calculated values for call_runtime_func
call_target:        dd 0                ; Calculated target = runtime_base + func_offset
call_arg_count:     dd 0                ; Copy of arg_count for use after segment switch

; Per-library thunk tracking (MAX_LIBRARIES = 16)
MAX_LIBRARIES       equ 16
THUNK_SIZE          equ 8               ; 8 bytes per thunk

lib_thunk_seg:      times MAX_LIBRARIES dw 0   ; DOS segment for thunk memory
lib_thunk_sel:      times MAX_LIBRARIES dw 0   ; PM CODE selector (for execution)
lib_thunk_data_sel: times MAX_LIBRARIES dw 0   ; PM DATA selector (for writing)
lib_thunk_linear:   times MAX_LIBRARIES dd 0   ; Linear address of thunk memory
lib_export_count:   times MAX_LIBRARIES dw 0   ; Export count per library

; Temporary storage for selector allocation
temp_data_sel:      dw 0
temp_rm_seg:        dw 0
temp_code_sel:      dw 0
temp_thunk_linear:  dd 0

; Result from rt_get_export (64-bit: index in high 32, addr in low 32)
export_result_lo:   dd 0                ; Function address (EAX)
export_result_hi:   dd 0                ; Export index (EDX)

; Stub function target - DEPRECATED, replaced by per-library thunks
stub_target:        dd 0

; Callback table for dynamic thunks
MAX_CALLBACKS       equ 256
callback_targets:   times MAX_CALLBACKS dd 0   ; Function addresses
callback_count:     dw 0                        ; Number of allocated callbacks

section .bss
