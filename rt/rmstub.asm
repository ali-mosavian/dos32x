; D32 Real Mode Stub
; 
; This is the entry point for the D32 loader. It runs in real mode,
; initializes DPMI, switches to protected mode, then the PM runtime
; loads the D32 file using extended memory.
;
; Two modes of operation:
; 1. Program mode: d32load.com <file.d32> - loads and runs a D32 program
; 2. TSR mode:     d32load.com           - installs INT D3h API, stays resident
;
; Build: nasm -f bin rmstub.asm -o d32load.com
;
; Requires a DPMI host (e.g., CWSDPMI.EXE) to be present.

[BITS 16]
[ORG 0x100]                     ; COM file origin

%include "../include/d32defs.inc"

; ============================================================================
; Constants
; ============================================================================

STACK_SIZE      equ 0x1000      ; 4KB stack for PM
HEAP_SIZE       equ 0x100000    ; 1MB heap
D32_INT         equ 0xD3        ; Our API interrupt number
MAX_LIBRARIES   equ 16          ; Maximum loaded libraries

; ============================================================================
; Entry Point
; ============================================================================

start:
    ; Save original stack
    mov [rm_sp], sp
    mov [rm_ss], ss

    ; Shrink our memory block - COM files get all memory by default
    ; We need to release some so DPMI can allocate its private data
    call shrink_memory

    ; Parse command line to get filename
    call parse_cmdline
    jc .tsr_mode            ; No filename = TSR mode

    ; ========== PROGRAM MODE ==========
    ; Print startup message
    mov si, msg_starting
    call print_string

    ; Check for DPMI host
    call check_dpmi
    jc .no_dpmi

    ; Enter protected mode and run program
    call enter_protected_mode
    jc .pm_error

    ; Should not return here normally (runtime calls dos_exit)
    jmp exit_success

.tsr_mode:
    ; ========== TSR MODE ==========
    ; Simple approach: Install real-mode TSR directly
    ; The INT D3h handler will run in real mode
    ; On API calls, it will enter PM as needed
    
    ; Check if already installed
    call check_tsr_installed
    jc .already_installed
    
    ; Print TSR startup message
    mov si, msg_tsr_starting
    call print_string

    ; Check for DPMI host (save for later use)
    call check_dpmi
    jc .no_dpmi

    ; Install real-mode INT D3h handler directly
    call install_rm_int_handler

    ; Print success message
    mov si, msg_tsr_installed
    call print_string

    ; Mark that 32-bit runtime needs initialization on first call
    mov byte [tsr_32bit_ready], 0

    ; Terminate and Stay Resident
    mov dx, tsr_end
    add dx, 0x100           ; Add PSP size
    add dx, 15              ; Round up
    shr dx, 4               ; Convert to paragraphs
    
    mov ax, 0x3100          ; TSR with exit code 0
    int 0x21

.already_installed:
    mov si, msg_already_installed
    call print_string
    jmp exit_success

.no_dpmi:
    mov si, msg_no_dpmi
    call print_string
    jmp exit_error

.pm_error:
    mov si, msg_pm_error
    call print_string
    jmp exit_error

; ============================================================================
; Shrink Memory Block
; COM files are allocated all available memory by DOS.
; We need to shrink our block to allow other allocations.
; ============================================================================

shrink_memory:
    ; Calculate size we need: end of BSS + stack
    mov bx, program_end
    sub bx, start               ; Size of program
    add bx, 0x100               ; Add PSP (256 bytes)
    add bx, 0x200               ; Add 512 bytes for stack
    shr bx, 4                   ; Convert to paragraphs
    add bx, 1                   ; Round up
    add bx, 0x10                ; Add some extra paragraphs

    ; ES = PSP segment (same as CS for COM)
    push cs
    pop es

    ; Resize memory block
    mov ah, 0x4A
    int 0x21
    ; Ignore errors - just try our best
    ret

; ============================================================================
; Parse Command Line
; Copies filename to filename_buf
; Returns: CF=0 success, CF=1 no filename given
; ============================================================================

parse_cmdline:
    mov si, 0x81                ; Command line starts at PSP:0x81
    mov di, filename_buf
    
    ; Skip leading spaces
.skip_spaces:
    lodsb
    cmp al, ' '
    je .skip_spaces
    cmp al, 0x0D                ; CR = end of line
    je .no_filename
    cmp al, 0                   
    je .no_filename

    ; Copy filename to buffer
.copy_loop:
    cmp al, ' '
    je .done
    cmp al, 0x0D
    je .done
    cmp al, 0
    je .done
    stosb
    lodsb
    jmp .copy_loop

.done:
    mov byte [di], 0            ; Null-terminate
    clc
    ret

.no_filename:
    stc
    ret

; ============================================================================
; Check for DPMI Host
; Returns: CF=0 DPMI available, CF=1 no DPMI host
; ============================================================================

check_dpmi:
    mov ax, 0x1687              ; DPMI detection
    int 0x2F
    
    or ax, ax                   ; AX=0 means DPMI present
    jnz .not_found

    ; Save DPMI info
    mov [dpmi_flags], bx        ; Flags (bit 0 = 32-bit support)
    mov [dpmi_para], si         ; Paragraphs needed for private data
    mov [dpmi_entry], di        ; Entry point offset
    mov [dpmi_entry+2], es      ; Entry point segment

    ; Check for 32-bit support
    test bx, 1
    jz .not_found               ; Need 32-bit DPMI

    mov si, msg_dpmi_found
    call print_string
    clc
    ret

.not_found:
    stc
    ret

; ============================================================================
; Check if TSR Already Installed
; Looks for our signature at the INT D3h handler
; Returns: CF=0 not installed, CF=1 already installed
; ============================================================================

check_tsr_installed:
    push es
    push bx
    
    ; Get current INT D3h vector
    mov ax, 0x35D3              ; Get interrupt vector D3h
    int 0x21
    ; ES:BX = current handler address
    
    ; Check for our signature 4 bytes before the handler
    ; (We place signature just before int_d3_handler)
    sub bx, 4
    cmp word [es:bx], 'D3'      ; First 2 bytes of signature
    jne .not_installed
    cmp word [es:bx+2], '2!'    ; Last 2 bytes
    jne .not_installed
    
    ; Already installed
    pop bx
    pop es
    stc
    ret

.not_installed:
    pop bx
    pop es
    clc
    ret

; ============================================================================
; Install INT D3h Handler
; Saves old vector and installs our handler
; ============================================================================

install_int_handler:
    ; For 16-bit PM - install PM handler
    push es
    
    ; Get current INT D3h vector
    mov ax, 0x35D3
    int 0x21
    mov [old_int_d3], bx
    mov [old_int_d3+2], es
    
    ; Set new INT D3h vector to our handler
    push ds
    push cs
    pop ds
    mov dx, int_d3_handler
    mov ax, 0x25D3
    int 0x21
    pop ds
    
    pop es
    ret

; Real mode version of INT handler install
install_rm_int_handler:
    push es
    
    ; Get current INT D3h vector
    mov ax, 0x35D3
    int 0x21
    mov [old_int_d3], bx
    mov [old_int_d3+2], es
    
    ; Set new INT D3h vector to our real-mode handler
    push ds
    push cs
    pop ds
    mov dx, int_d3_rm_handler
    mov ax, 0x25D3
    int 0x21
    pop ds
    
    pop es
    ret

; ============================================================================
; Uninstall INT D3h Handler
; Restores original vector
; ============================================================================

uninstall_int_handler:
    push ds
    
    ; Restore original INT D3h vector
    lds dx, [old_int_d3]
    mov ax, 0x25D3
    int 0x21
    
    pop ds
    ret

; ============================================================================
; Real Mode INT D3h Handler
; 
; This handler runs in real mode. For functions that need 32-bit PM,
; it will switch to PM on demand.
;
; AH = Function number:
;   FEh - Ping:             -> AX = 0xD332 (signature)
;   FFh - Uninstall:        -> AX = 0 success
;   Others require 32-bit runtime (not implemented in RM yet)
; ============================================================================

; Signature placed just before handler so caller can verify TSR presence
tsr_rm_signature: db 'D32!'

int_d3_rm_handler:
    ; Real mode interrupt handler
    ; Save caller's state
    push bp
    mov bp, sp
    push bx
    push cx
    push dx
    push si
    push di
    push ds
    push es
    
    ; Set DS to our segment
    push cs
    pop ds
    
    ; Check function number
    cmp ah, 0x00
    je .rm_load
    cmp ah, 0x01
    je .rm_unload
    cmp ah, 0x02
    je .rm_getproc
    cmp ah, 0xFE
    je .rm_ping
    cmp ah, 0xFF
    je .rm_uninstall
    
    ; Unknown function - return error
    mov ax, 0xFFFF
    jmp .rm_done

.rm_ping:
    ; Return D32 signature to confirm TSR is alive
    mov ax, 0xD332
    jmp .rm_done

.rm_uninstall:
    ; Uninstall TSR - restore old INT vector
    push ds
    lds dx, [cs:old_int_d3]
    mov ax, 0x25D3
    int 0x21
    pop ds
    xor ax, ax
    jmp .rm_done

.rm_load:
    ; Load library: DS:DX = filename from caller
    ; Get caller's DS:DX from stack
    ; Stack: [bp-14]=ES, [bp-12]=DS, [bp-10]=DI, [bp-8]=SI, [bp-6]=DX, [bp-4]=CX, [bp-2]=BX, [bp]=old_bp, [bp+2]=IP, [bp+4]=CS, [bp+6]=FLAGS
    mov ax, [bp-12]             ; Caller's DS
    mov [rm_api_ds], ax
    mov ax, [bp-6]              ; DX (offset of filename)
    mov [rm_api_dx], ax
    
    ; Enter PM and call library load
    call rm_enter_pm_and_load
    ; AX = handle or 0 on error
    jmp .rm_done

.rm_unload:
    ; Unload library: BX = handle
    mov ax, [bp-2]              ; BX = handle
    mov [rm_api_bx], ax
    
    call rm_enter_pm_and_unload
    jmp .rm_done

.rm_getproc:
    ; Get export address: BX = handle, DS:DX = name
    mov ax, [bp-2]              ; BX = handle
    mov [rm_api_bx], ax
    mov ax, [bp-12]             ; Caller's DS
    mov [rm_api_ds], ax
    mov ax, [bp-6]              ; DX = name offset
    mov [rm_api_dx], ax
    
    call rm_enter_pm_and_getproc
    ; DX:AX = address
    jmp .rm_done

.rm_done:
    ; Restore and return
    ; Result is in AX (and possibly DX)
    pop es
    pop ds
    pop di
    pop si
    add sp, 2                   ; Skip saved DX (we're returning in AX/DX)
    pop cx
    pop bx
    pop bp
    iret

; Variables for API calls
rm_api_ds:   dw 0
rm_api_dx:   dw 0
rm_api_bx:   dw 0

; ============================================================================
; Real Mode API Helpers
; For now, library operations return "not implemented" error
; Full PM switching will be implemented later
; ============================================================================

rm_enter_pm_and_load:
rm_enter_pm_and_unload:
rm_enter_pm_and_getproc:
    ; Not implemented yet - return error
    mov ax, 0xFFFF
    xor dx, dx
    ret

; ============================================================================
; INT D3h Handler - D32 Bridge API (16-bit PM version)
;
; AH = Function number:
;   00h - Load library:     DS:DX = filename -> AX = handle (0=error)
;   01h - Unload library:   BX = handle -> AX = 0 success
;   02h - Get proc address: BX = handle, DS:DX = name -> DX:AX = callback
;   03h - Direct call:      BX = handle, DS:DX = name, ES:DI = args -> EAX
;   FFh - Uninstall TSR:    -> AX = 0 success
; ============================================================================

tsr_signature: db 'D32!'        ; Signature for detection (must be just before handler)

int_d3_handler:
    ; Save registers we'll modify
    push bp
    mov bp, sp
    push bx
    push cx
    push si
    push di
    push ds
    push es
    
    ; Save DS in CS (we're in 16-bit PM, CS points to our segment)
    push cs
    pop ds
    
    ; Dispatch based on AH
    cmp ah, 0x00
    je .api_load
    cmp ah, 0x01
    je .api_unload
    cmp ah, 0x02
    je .api_getproc
    cmp ah, 0x03
    je .api_call
    cmp ah, 0xFE
    je .api_ping
    cmp ah, 0xFF
    je .api_uninstall
    
    ; Unknown function - return error
    mov ax, 0xFFFF
    jmp .done

.api_ping:
    ; Ping - return signature to confirm TSR is alive
    mov ax, 0xD332              ; Return D32 signature
    jmp .done

.api_load:
    ; DS:DX = filename (caller's DS:DX)
    ; We need to convert to linear address
    ; The caller's DS is on the stack
    mov ax, [bp-14]             ; Get caller's DS from stack
    movzx eax, ax               ; Zero-extend
    shl eax, 4                  ; Convert segment to linear (seg * 16)
    movzx edx, word [bp-6]      ; Get DX (offset) from stack
    add eax, edx                ; Linear address = seg*16 + offset
    mov [int_d3_arg1], eax      ; Filename linear address
    mov dword [int_d3_arg2], 0
    mov eax, [pm_d32_load_library]
    mov [int_d3_func], eax
    call switch_to_pm_and_call
    ; AX = handle from PM function
    jmp .done

.api_unload:
    ; BX = handle
    movzx eax, word [bp-4]      ; Get BX from stack
    mov [int_d3_arg1], eax
    mov dword [int_d3_arg2], 0
    mov eax, [pm_d32_unload_library]
    mov [int_d3_func], eax
    call switch_to_pm_and_call
    ; AX = result
    jmp .done

.api_getproc:
    ; BX = handle, DS:DX = name
    movzx eax, word [bp-4]      ; BX = handle
    mov [int_d3_arg1], eax
    ; Convert DS:DX to linear for name
    mov ax, [bp-14]             ; Caller's DS
    movzx eax, ax
    shl eax, 4
    movzx edx, word [bp-6]      ; DX = offset
    add eax, edx
    mov [int_d3_arg2], eax
    mov eax, [pm_d32_get_export]
    mov [int_d3_func], eax
    call switch_to_pm_and_call
    ; DX:AX = export address
    jmp .done

.api_call:
    ; Direct call not implemented yet - requires callback mechanism
    mov ax, 0xFFFF
    jmp .done

.api_uninstall:
    ; Uninstall TSR
    call uninstall_int_handler
    xor ax, ax                  ; Success
    jmp .done

.done:
    ; Result is in AX (and DX for 32-bit values)
    ; Need to store in stack frame before restoring registers
    mov [bp-6], dx              ; Store DX result
    ; (AX is returned directly)
    
    pop es
    pop ds
    pop di
    pop si
    pop cx
    pop bx
    pop bp
    iret

; ============================================================================
; Switch to PM and Call API Function
; 
; Called from INT D3h handler (16-bit PM mode)
; Switches to 32-bit PM, calls the appropriate API function, returns result
;
; On entry (from handler after dispatch):
;   [int_d3_func] = function to call
;   [int_d3_arg1] = first argument (e.g., handle)
;   [int_d3_arg2] = second argument (e.g., linear address of string)
;
; Returns: result in EAX (truncated to AX/DX:AX for 16-bit caller)
; ============================================================================

switch_to_pm_and_call:
    ; Check if TSR is initialized
    cmp dword [tsr_initialized], 0
    je .not_ready
    
    ; Save 16-bit stack pointer
    mov [saved_sp], sp
    mov [saved_ss], ss
    
    ; Switch to 32-bit segments
    mov ax, [pm_data_sel]
    mov ds, ax
    mov es, ax
    
    ; Set up 32-bit stack (use existing heap stack)
    mov ss, ax
    mov eax, [ext_mem_addr]
    add eax, [heap_size]
    sub eax, 0x100              ; Leave some room at top
    mov esp, eax
    
    ; Push arguments for the function
    push dword [int_d3_arg2]
    push dword [int_d3_arg1]
    
    ; Far call to 32-bit wrapper
    push dword [pm_code_sel]
    push dword call_pm_api_32
    db 0x66                     ; Operand size prefix
    retf

.not_ready:
    xor ax, ax                  ; Return 0 = error
    xor dx, dx
    ret

; 16-bit return point for API calls (called from call_pm_api_32)
api_call_return_16:
    ; Restore 16-bit stack
    mov ss, [saved_ss]
    mov sp, [saved_sp]
    
    ; AX and DX contain result from call_pm_api_32
    ret

; ============================================================================
; Enter Protected Mode for TSR
; Similar to enter_protected_mode but doesn't run a program
; Just initializes the runtime for library management
; ============================================================================

enter_protected_mode_tsr:
    mov si, msg_entering_pm
    call print_string

    ; Allocate memory for DPMI private data if needed
    mov bx, [dpmi_para]
    or bx, bx
    jz .no_private_needed

    mov si, msg_alloc_private
    call print_string

    mov ah, 0x48                ; Allocate memory
    int 0x21
    jc .alloc_fail
    mov es, ax                  ; ES = segment of allocated block

    mov si, msg_private_ok
    call print_string

.no_private_needed:
    ; Switch to protected mode
    mov si, msg_mode_switch
    call print_string

    mov ax, 0x0001              ; 32-bit app flag
    call far [dpmi_entry]
    jc .switch_fail

    mov si, msg_in_pm
    call print_string_pm

    ; Save the selector for our real mode segment
    mov [rm_cs_sel], cs
    mov [rm_ds_sel], ds

    ; Allocate LDT descriptors for 32-bit segments
    mov ax, 0x0000              ; Allocate LDT descriptors
    mov cx, 2                   ; Need 2 (code + data)
    int 0x31
    jc .desc_fail
    mov [pm_code_sel], ax
    add ax, 8
    mov [pm_data_sel], ax

    mov si, msg_desc_ok
    call print_string_pm

    ; Set up 32-bit data segment (flat 4GB from base 0)
    mov ax, 0x0007              ; Set segment base
    mov bx, [pm_data_sel]
    xor cx, cx                  ; Base = 0
    xor dx, dx
    int 0x31
    jc .setup_fail_data_base

    mov ax, 0x0008              ; Set segment limit
    mov bx, [pm_data_sel]
    mov cx, 0x000F              ; 4GB limit (with granularity)
    mov dx, 0xFFFF
    int 0x31
    jc .setup_fail_data_limit

    mov ax, 0x0009              ; Set access rights
    mov bx, [pm_data_sel]
    mov cx, 0xC0F3              ; 32-bit, big, data, writable, present, DPL=3
    int 0x31
    jc .setup_fail_data_access

    mov si, msg_data_ok
    call print_string_pm

    ; Set up 32-bit code segment (flat 4GB from base 0)
    mov ax, 0x0007              ; Set segment base
    mov bx, [pm_code_sel]
    xor cx, cx                  ; Base = 0
    xor dx, dx
    int 0x31
    jc .setup_fail_code_base

    mov ax, 0x0008              ; Set segment limit
    mov bx, [pm_code_sel]
    mov cx, 0x000F              ; 4GB limit
    mov dx, 0xFFFF
    int 0x31
    jc .setup_fail_code_limit

    mov ax, 0x0009              ; Set access rights
    mov bx, [pm_code_sel]
    mov cx, 0xC0FB              ; 32-bit, big, code, readable, present, DPL=3
    int 0x31
    jc .setup_fail_code_access

    mov si, msg_code_ok
    call print_string_pm

    ; Query and allocate extended memory for heap
    push es
    push ds
    pop es
    mov ax, 0x0500              ; Get free memory info
    mov di, mem_info
    int 0x31
    pop es

    mov eax, [mem_info]         ; Largest free block
    cmp eax, 0x10000
    jbe .mem_fail
    sub eax, 0x10000            ; Reserve 64KB for system

    cmp eax, 0x1000000          ; Cap at 16MB
    jbe .mem_size_ok
    mov eax, 0x1000000
.mem_size_ok:
    mov [heap_size], eax

    mov ax, 0x0501              ; Allocate memory block
    mov cx, [heap_size]
    mov bx, [heap_size+2]
    int 0x31
    jc .mem_fail
    mov [ext_mem_addr], cx
    mov [ext_mem_addr+2], bx
    mov [ext_mem_handle], di
    mov [ext_mem_handle+2], si

    ; Get segment base for linear address calculation
    mov ax, 0x0006
    mov bx, [rm_ds_sel]
    int 0x31
    mov [seg_base_lo], dx
    mov [seg_base_hi], cx

    movzx eax, word [seg_base_hi]
    shl eax, 16
    mov ax, [seg_base_lo]
    mov [seg_base_full], eax

    ; Now jump to 32-bit TSR initialization code
    ; Save 16-bit SP before switching to 32-bit mode
    mov [rm_sp], sp
    mov [rm_ss], ss
    
    ; Set up 32-bit data segments
    mov ax, [pm_data_sel]
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax

    ; Set up stack in extended memory
    mov ss, ax
    mov eax, [cs:ext_mem_addr]
    add eax, [cs:heap_size]
    mov esp, eax

    ; Push parameters for TSR init
    push dword [cs:seg_base_full]
    push dword [cs:heap_size]
    push dword [cs:ext_mem_addr]

    ; Calculate linear address of pm_entry32_tsr
    mov ax, 0x0006
    mov bx, [cs:rm_cs_sel]
    int 0x31
    mov eax, ecx
    shl eax, 16
    mov ax, dx
    add eax, pm_entry32_tsr

    ; Push far pointer for retf: selector:offset
    push dword [cs:pm_code_sel]
    push eax

    ; 32-bit far return to jump to pm_entry32_tsr
    db 0x66
    retf

.alloc_fail:
    mov si, msg_alloc_fail
    call print_string
    stc
    ret

.switch_fail:
    mov si, msg_switch_fail
    call print_string
    stc
    ret

.desc_fail:
    mov si, msg_desc_fail
    call print_string_pm
    stc
    ret

.setup_fail_data_base:
    mov si, msg_data_base_fail
    call print_string_pm
    stc
    ret

.setup_fail_data_limit:
    mov si, msg_data_limit_fail
    call print_string_pm
    stc
    ret

.setup_fail_data_access:
    mov si, msg_data_access_fail
    call print_string_pm
    stc
    ret

.setup_fail_code_base:
    mov si, msg_code_base_fail
    call print_string_pm
    stc
    ret

.setup_fail_code_limit:
    mov si, msg_code_limit_fail
    call print_string_pm
    stc
    ret

.setup_fail_code_access:
    mov si, msg_code_access_fail
    call print_string_pm
    stc
    ret

.mem_fail:
    mov si, msg_mem_fail
    call print_string_pm
    stc
    ret

.load_fail:
    mov si, msg_load_fail
    call print_string_pm
    stc
    ret

; ============================================================================
; Enter Protected Mode via DPMI
; Sets up 32-bit environment and jumps to PM runtime
; ============================================================================

enter_protected_mode:
    mov si, msg_entering_pm
    call print_string

    ; Allocate memory for DPMI private data if needed
    mov bx, [dpmi_para]
    or bx, bx
    jz .no_private_data

    mov si, msg_alloc_private
    call print_string

    mov ah, 0x48                ; Allocate DOS memory
    int 0x21
    jc .alloc_fail
    mov es, ax                  ; ES = private data segment

    mov si, msg_private_ok
    call print_string

.no_private_data:
    mov si, msg_mode_switch
    call print_string

    ; Switch to protected mode (request 32-bit)
    mov ax, 0x0001              ; 32-bit application
    call far [dpmi_entry]
    jc .switch_fail

    ; =========================================
    ; Now in 16-bit protected mode!
    ; CS, DS, ES, SS are now selectors
    ; =========================================

    mov si, msg_in_pm
    call print_string_pm

    ; Save our code segment selector (for accessing filename later)
    mov [rm_cs_sel], cs
    mov [rm_ds_sel], ds

    ; Allocate LDT descriptors for 32-bit code and data
    mov cx, 2                   ; 2 descriptors
    xor ax, ax                  ; Allocate LDT descriptors
    int 0x31
    jc .desc_fail
    mov [pm_code_sel], ax
    add ax, 8
    mov [pm_data_sel], ax

    mov si, msg_desc_ok
    call print_string_pm

    ; Set up 32-bit data segment (flat 4GB from base 0)
    mov ax, 0x0007              ; Set segment base
    mov bx, [pm_data_sel]
    xor cx, cx                  ; Base = 0
    xor dx, dx
    int 0x31
    jc .setup_fail_data_base

    mov ax, 0x0008              ; Set segment limit
    mov bx, [pm_data_sel]
    mov cx, 0x000F              ; 4GB limit (with granularity)
    mov dx, 0xFFFF
    int 0x31
    jc .setup_fail_data_limit

    mov ax, 0x0009              ; Set access rights
    mov bx, [pm_data_sel]
    mov cx, 0xC0F3              ; 32-bit, big, data, writable, present, DPL=3
    int 0x31
    jc .setup_fail_data_access

    mov si, msg_data_ok
    call print_string_pm

    ; Set up 32-bit code segment (flat 4GB from base 0)
    mov ax, 0x0007              ; Set segment base
    mov bx, [pm_code_sel]
    xor cx, cx                  ; Base = 0
    xor dx, dx
    int 0x31
    jc .setup_fail_code_base

    mov ax, 0x0008              ; Set segment limit
    mov bx, [pm_code_sel]
    mov cx, 0x000F              ; 4GB limit
    mov dx, 0xFFFF
    int 0x31
    jc .setup_fail_code_limit

    mov ax, 0x0009              ; Set access rights
    mov bx, [pm_code_sel]
    mov cx, 0xC0FB              ; 32-bit, big, code, readable, present, DPL=3
    int 0x31
    jc .setup_fail_code_access

    mov si, msg_code_ok
    call print_string_pm

    ; Query available extended memory
    ; DPMI 0500h: Get Free Memory Information
    push es
    push ds
    pop es
    mov ax, 0x0500
    mov di, mem_info            ; ES:DI = buffer for info
    int 0x31
    pop es
    ; mem_info[0] = largest available block in bytes

    ; Get the largest available block size
    mov eax, [mem_info]         ; Largest free block
    
    ; Reserve 64KB for system, allocate rest for us
    cmp eax, 0x10000
    jbe .mem_fail               ; Need at least 64KB
    sub eax, 0x10000            ; Leave 64KB for system
    
    ; Cap at 16MB to avoid issues
    cmp eax, 0x1000000
    jbe .mem_size_ok
    mov eax, 0x1000000          ; Max 16MB
.mem_size_ok:
    
    ; Save the size we're going to allocate
    mov [heap_size], eax
    
    ; Allocate the memory block
    ; DPMI 0501h: Allocate Memory Block
    mov ax, 0x0501
    mov cx, [heap_size]         ; Low word of size
    mov bx, [heap_size+2]       ; High word of size
    int 0x31
    jc .mem_fail
    ; BX:CX = linear address, SI:DI = handle
    mov [ext_mem_addr], cx
    mov [ext_mem_addr+2], bx
    mov [ext_mem_handle], di
    mov [ext_mem_handle+2], si

    ; Calculate linear base of our code/data segment
    ; All our variables and messages are in this segment
    mov ax, 0x0006              ; Get segment base
    mov bx, [rm_ds_sel]
    int 0x31
    ; CX:DX = linear base
    mov [seg_base_lo], dx
    mov [seg_base_hi], cx
    
    ; Calculate linear address of filename buffer
    mov ax, dx
    mov dx, cx                  ; DX:AX = base
    add ax, filename_buf        ; Add offset
    adc dx, 0
    mov [filename_linear], ax
    mov [filename_linear+2], dx

    ; Now jump to 32-bit protected mode
    ; We need to set up segments and do a far jump

    ; Calculate full segment base before switching selectors
    ; Combine seg_base_hi:seg_base_lo into a 32-bit value
    movzx eax, word [seg_base_hi]
    shl eax, 16
    mov ax, [seg_base_lo]
    mov [seg_base_full], eax    ; Store combined value
    
    ; Set up 32-bit data segments
    mov ax, [pm_data_sel]
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax

    ; Set up stack in extended memory (at top of allocated block)
    ; Stack is at the top, heap is below
    mov ss, ax
    mov eax, [cs:ext_mem_addr]
    add eax, [cs:heap_size]     ; Stack at top of allocated block
    mov esp, eax

    ; Push parameters for PM entry point:
    ;   - Segment base (for message linear address calculation)
    ;   - Heap size (for malloc)
    ;   - Linear address of heap base
    ;   - Linear address of filename
    push dword [cs:seg_base_full]
    push dword [cs:heap_size]
    push dword [cs:ext_mem_addr]
    push dword [cs:filename_linear]

    ; Far jump to 32-bit code
    ; Target: pm_entry32 at linear address
    ; We need to calculate linear address of pm_entry32
    
    ; Get linear address of our code
    mov ax, 0x0006
    mov bx, [cs:rm_cs_sel]
    int 0x31
    ; CX:DX = base of code segment
    
    ; Calculate linear address of pm_entry32
    mov eax, ecx
    shl eax, 16
    mov ax, dx
    add eax, pm_entry32
    
    ; Push far pointer for retf: selector:offset
    push dword [cs:pm_code_sel]
    push eax
    
    ; 32-bit far return
    db 0x66                     ; Operand size prefix
    retf

.alloc_fail:
    mov si, msg_alloc_fail
    call print_string
    stc
    ret

.switch_fail:
    mov si, msg_switch_fail
    call print_string
    stc
    ret

.desc_fail:
    mov si, msg_desc_fail
    call print_string_pm
    stc
    ret

.setup_fail_data_base:
    mov si, msg_data_base_fail
    call print_string_pm
    stc
    ret

.setup_fail_data_limit:
    mov si, msg_data_limit_fail
    call print_string_pm
    stc
    ret

.setup_fail_data_access:
    mov si, msg_data_access_fail
    call print_string_pm
    stc
    ret

.setup_fail_code_base:
    mov si, msg_code_base_fail
    call print_string_pm
    stc
    ret

.setup_fail_code_limit:
    mov si, msg_code_limit_fail
    call print_string_pm
    stc
    ret

.setup_fail_code_access:
    mov si, msg_code_access_fail
    call print_string_pm
    stc
    ret

.mem_fail:
    mov si, msg_mem_fail
    call print_string_pm
    stc
    ret

; ============================================================================
; 32-bit Protected Mode Entry Point
; ============================================================================

[BITS 32]

pm_entry32:
    ; Stack has:
    ;   [esp+12] = segment base (for linear address conversion)
    ;   [esp+8]  = heap size
    ;   [esp+4]  = heap base  
    ;   [esp+0]  = filename linear address

    ; Store parameters at FIXED locations in heap (first 64 bytes reserved)
    ; This avoids the problem of DS base=0 corrupting our variables
    ; Heap layout: [0-63] = runtime state, [64+] = available for allocation
    ;   heap+0:  seg_base
    ;   heap+4:  heap_base
    ;   heap+8:  heap_size
    ;   heap+12: heap_ptr (current allocation pointer)
    ;   heap+16: filename
    ;   heap+20: runtime_fn
    
    mov ebp, [esp+4]            ; EBP = heap_base (our state structure)
    
    ; Store segment base at heap+0
    mov eax, [esp+12]
    mov [ebp+0], eax            ; seg_base
    
    ; Store heap parameters
    mov eax, [esp+4]
    mov [ebp+4], eax            ; heap_base
    mov eax, [esp+8]
    mov [ebp+8], eax            ; heap_size
    
    ; Initialize heap pointer (skip first 64 bytes for state)
    mov eax, [esp+4]
    add eax, 64
    mov [ebp+12], eax           ; heap_ptr
    
    ; Store filename
    mov eax, [esp+0]
    mov [ebp+16], eax           ; filename
    
    ; Calculate runtime filename linear address
    mov eax, runtime_filename
    add eax, [ebp+0]            ; + seg_base
    mov [ebp+20], eax           ; runtime_fn

    ; Print 32-bit mode message
    mov esi, msg_pm32_ok
    call get_linear_addr        ; Convert offset to linear
    call print_string_32
    
    ; Print heap info
    mov esi, msg_heap_at
    call get_linear_addr
    call print_string_32
    mov eax, [ebp+4]            ; heap_base
    call print_hex_32
    mov esi, msg_heap_size_str
    call get_linear_addr
    call print_string_32
    mov eax, [ebp+8]            ; heap_size
    call print_dec_32
    mov esi, msg_bytes
    call get_linear_addr
    call print_string_32
    
    ; Print in KB/MB for readability
    mov esi, msg_paren
    call get_linear_addr
    call print_string_32
    mov eax, [ebp+8]            ; heap_size from state
    shr eax, 10                 ; Divide by 1024 for KB
    cmp eax, 1024
    jb .print_kb
    ; Print in MB
    shr eax, 10                 ; Divide by 1024 again for MB
    call print_dec_32
    mov esi, msg_mb
    call get_linear_addr
    call print_string_32
    jmp .heap_info_done
.print_kb:
    call print_dec_32
    mov esi, msg_kb
    call get_linear_addr
    call print_string_32
.heap_info_done:

    ; Debug: compare addresses
    mov esi, msg_loading
    call get_linear_addr
    call print_string_32
    
    ; Print pm_filename address
    mov eax, [ebp+16]           ; filename
    call print_hex_32
    mov al, ' '
    call print_char_32
    
    ; Print pm_runtime_fn address
    mov eax, [ebp+20]           ; runtime_fn
    call print_hex_32
    mov esi, msg_newline
    call get_linear_addr
    call print_string_32
    
    ; Print runtime filename
    mov esi, [ebp+20]           ; runtime_fn
    call print_string_32
    mov esi, msg_newline
    call get_linear_addr
    call print_string_32
    
    ; Open RUNTIME.D32 using DOS (via DPMI)
    mov esi, [ebp+20]           ; runtime_fn
    call dos_open_file
    test eax, eax
    js .open_failed
    mov [pm_file_handle], eax
    
    ; Get file size
    mov ebx, eax
    call dos_file_size
    test eax, eax
    js .read_failed
    mov [pm_file_size], eax
    
    ; Print file size
    mov esi, msg_file_size
    call get_linear_addr
    call print_string_32
    mov eax, [pm_file_size]
    call print_dec_32
    mov esi, msg_bytes
    call get_linear_addr
    call print_string_32
    
    ; Allocate memory for file from our heap
    mov eax, [pm_file_size]
    call pm_alloc
    test eax, eax
    jz .alloc_failed
    mov [ebp+28], eax           ; file_buffer in state
    
    ; Read file into buffer (using extended memory transfer)
    mov ebx, [pm_file_handle]
    mov ecx, [ebp+28]           ; file_buffer
    mov edx, [pm_file_size]
    call dos_read_file_ext
    test eax, eax
    js .read_failed
    
    ; Close file
    mov ebx, [pm_file_handle]
    call dos_close_file
    
    ; Verify D32 magic
    mov esi, [ebp+28]           ; file_buffer
    cmp dword [esi], 0x21323344  ; "D32!"
    jne .bad_magic
    
    mov esi, msg_d32_valid
    call get_linear_addr
    call print_string_32
    
    ; Allocate and zero BSS section
    ; We need to allocate bss_size bytes and zero them
    mov esi, [ebp+28]           ; file_buffer (header)
    mov eax, [esi+24]           ; bss_size (offset 0x18)
    test eax, eax
    jz .no_bss
    
    ; Allocate BSS
    push eax                    ; Save bss_size
    call pm_alloc
    pop ecx                     ; ECX = bss_size
    test eax, eax
    jz .alloc_failed
    
    ; Save BSS base in state structure (use offset 32 which was unused)
    mov [ebp+32], eax           ; bss_base in state
    
    ; EAX = BSS base address, ECX = size
    ; Zero it using rep stosb
    push edi
    mov edi, eax
    xor eax, eax                ; Zero
    rep stosb                   ; Zero ECX bytes at EDI
    pop edi
    jmp .bss_done
    
.no_bss:
    ; No BSS - set bss_base to 0
    mov dword [ebp+32], 0
    
.bss_done:
    
    ; Apply relocations to RUNTIME.D32
    call apply_runtime_relocs
    test eax, eax
    jnz .reloc_failed
    
    ; Call _runtime_main(heap_base, heap_size, cmdline)
    ; Load all values into registers first
    mov eax, [ebp+12]           ; heap_ptr
    mov ebx, [ebp+8]            ; heap_size  
    mov ecx, [ebp+16]           ; filename
    mov edx, [ebp+24]           ; entry point
    
    ; Print what we're about to pass
    push eax
    mov al, '['
    call print_char_32
    mov eax, [esp]
    call print_hex_32
    mov al, ']'
    call print_char_32
    pop eax
    
    ; Call _runtime_main(heap_base, heap_size, cmdline)
    push ecx                    ; cmdline
    push ebx                    ; heap_size
    push eax                    ; heap_ptr as heap_base
    call edx                    ; entry point
    add esp, 12
    
    ; Exit with return code from runtime
    and eax, 0xFF
    or eax, 0x4C00
    call dos_int21
    cli
    hlt

.reloc_failed:
    mov esi, msg_reloc_fail
    call get_linear_addr
    call print_string_32
    jmp .exit_error

.open_failed:
    mov esi, msg_open_fail
    call get_linear_addr
    call print_string_32
    jmp .exit_error

.read_failed:
    mov esi, msg_read_fail
    call get_linear_addr
    call print_string_32
    jmp .exit_error

.alloc_failed:
    mov esi, msg_alloc_failed
    call get_linear_addr
    call print_string_32
    jmp .exit_error

.bad_magic:
    mov esi, msg_bad_magic32
    call get_linear_addr
    call print_string_32
    jmp .exit_error

.exit_error:
    mov eax, 0x4C01
    call dos_int21
    cli
    hlt

; ============================================================================
; 32-bit TSR Mode Entry Point
; Loads RUNTIME.D32, initializes for library management, returns to 16-bit PM
; ============================================================================

pm_entry32_tsr:
    ; Stack has:
    ;   [esp+8]  = segment base
    ;   [esp+4]  = heap size
    ;   [esp+0]  = heap base

    mov ebp, [esp+0]            ; EBP = heap_base (our state structure)
    
    ; Store segment base at heap+0
    mov eax, [esp+8]
    mov [ebp+0], eax            ; seg_base
    
    ; Store heap parameters
    mov eax, [esp+0]
    mov [ebp+4], eax            ; heap_base
    mov eax, [esp+4]
    mov [ebp+8], eax            ; heap_size
    
    ; Initialize heap pointer (skip first 64 bytes for state)
    mov eax, [esp+0]
    add eax, 64
    mov [ebp+12], eax           ; heap_ptr
    
    ; Calculate runtime filename linear address
    mov eax, runtime_filename
    add eax, [ebp+0]
    mov [ebp+20], eax           ; runtime_fn
    
    ; Print TSR init message
    mov esi, msg_tsr_init
    call get_linear_addr
    call print_string_32
    
    ; Print loading message
    mov esi, msg_tsr_loading
    call get_linear_addr
    call print_string_32
    
    ; Open RUNTIME.D32
    mov esi, [ebp+20]
    call dos_open_file
    test eax, eax
    js .tsr_open_failed
    mov [pm_file_handle], eax
    
    ; Get file size
    mov ebx, eax
    call dos_file_size
    test eax, eax
    js .tsr_read_failed
    mov [pm_file_size], eax
    
    ; Allocate memory for file
    mov eax, [pm_file_size]
    call pm_alloc
    test eax, eax
    jz .tsr_alloc_failed
    mov [ebp+28], eax           ; file_buffer
    
    ; Read file
    mov ebx, [pm_file_handle]
    mov ecx, [ebp+28]
    mov edx, [pm_file_size]
    call dos_read_file_ext
    test eax, eax
    js .tsr_read_failed
    
    ; Close file
    mov ebx, [pm_file_handle]
    call dos_close_file
    
    ; Verify D32 magic
    mov esi, [ebp+28]
    cmp dword [esi], 0x21323344
    jne .tsr_bad_magic
    
    ; Allocate and zero BSS section
    mov esi, [ebp+28]
    mov eax, [esi+24]           ; bss_size
    test eax, eax
    jz .tsr_no_bss
    
    push eax
    call pm_alloc
    pop ecx
    test eax, eax
    jz .tsr_alloc_failed
    
    mov [ebp+32], eax           ; bss_base
    
    ; Zero BSS
    push edi
    mov edi, eax
    xor eax, eax
    rep stosb
    pop edi
    jmp .tsr_bss_done

.tsr_no_bss:
    mov dword [ebp+32], 0

.tsr_bss_done:
    ; Apply relocations
    mov esi, msg_tsr_relocs
    call get_linear_addr
    call print_string_32
    
    call apply_runtime_relocs
    test eax, eax
    jnz .tsr_reloc_failed
    
    mov esi, msg_tsr_relocs_ok
    call get_linear_addr
    call print_string_32
    
    ; Find TSR API functions in runtime's export table
    ; d32_init_tsr, d32_load_library, d32_unload_library, d32_get_export
    mov esi, msg_tsr_finding
    call get_linear_addr
    call print_string_32
    
    call find_tsr_exports
    test eax, eax
    jnz .tsr_export_failed
    
    mov esi, msg_tsr_found
    call get_linear_addr
    call print_string_32
    
    ; Call d32_init_tsr(heap_base, heap_size)
    mov esi, msg_tsr_calling
    call get_linear_addr
    call print_string_32
    
    mov eax, [ebp+12]           ; heap_ptr (adjusted)
    mov ebx, [ebp+8]            ; heap_size
    
    push ebx                    ; heap_size
    push eax                    ; heap_base
    mov eax, [pm_d32_init_tsr]
    call eax
    add esp, 8
    
    ; Mark TSR as initialized
    mov dword [tsr_initialized], 1
    
    ; Print success
    mov esi, msg_tsr_ready
    call get_linear_addr
    call print_string_32
    
    ; For now, exit cleanly via DOS after successful TSR initialization
    ; The proper 32-bit to 16-bit return will be implemented later
    ; This allows us to verify the init code works
    
    ; Print success message
    mov esi, msg_tsr_installed
    call get_linear_addr
    call print_string_32
    
    ; Exit via DOS with code 0
    mov eax, 0x4C00
    call dos_int21
    cli
    hlt

.tsr_open_failed:
    mov esi, msg_open_fail
    call get_linear_addr
    call print_string_32
    jmp .tsr_error

.tsr_read_failed:
    mov esi, msg_read_fail
    call get_linear_addr
    call print_string_32
    jmp .tsr_error

.tsr_alloc_failed:
    mov esi, msg_alloc_failed
    call get_linear_addr
    call print_string_32
    jmp .tsr_error

.tsr_bad_magic:
    mov esi, msg_bad_magic32
    call get_linear_addr
    call print_string_32
    jmp .tsr_error

.tsr_reloc_failed:
    mov esi, msg_reloc_fail
    call get_linear_addr
    call print_string_32
    jmp .tsr_error

.tsr_export_failed:
    mov esi, msg_export_fail
    call get_linear_addr
    call print_string_32
    jmp .tsr_error

.tsr_error:
    ; Exit via DOS with error code 1
    mov eax, 0x4C01
    call dos_int21
    cli
    hlt

; ============================================================================
; Find TSR Export Functions in RUNTIME.D32
; Looks for d32_init_tsr, d32_load_library, d32_unload_library, d32_get_export
; Returns: EAX = 0 success, -1 error
; ============================================================================

find_tsr_exports:
    push ebx
    push ecx
    push edx
    push esi
    push edi
    
    ; Get header
    mov esi, [ebp+28]           ; file_buffer
    
    ; Get export info from header
    ; Header layout: magic(4) version(2) flags(2) code_offset(4) code_size(4)
    ;                data_offset(4) data_size(4) bss_size(4) entry_point(4)
    ;                reloc_offset(4) reloc_count(2) export_count(2) export_offset(4)
    ; export_count is at offset 38 (0x26), export_offset is at offset 40 (0x28)
    movzx ecx, word [esi+38]    ; export_count (offset 0x26)
    mov edx, [esi+40]           ; export_offset (offset 0x28)
    add edx, esi                ; EDX = pointer to export table
    
    test ecx, ecx
    jz .no_exports
    
    ; Iterate through exports
.export_loop:
    push ecx                    ; Save counter
    
    ; EDX points to export entry: offset(4), namelen(4), name(...)
    mov eax, [edx]              ; offset from code base
    add eax, [pm_rt_code_base]  ; absolute address
    
    ; Name starts at EDX+8
    lea esi, [edx+8]
    
    ; Check for d32_init_tsr
    push edx
    mov edi, str_d32_init_tsr
    call get_linear_addr_edi
    call strcmp_32
    pop edx
    test eax, eax
    jz .found_init_tsr
    
    ; Check for d32_load_library
    lea esi, [edx+8]
    push edx
    mov edi, str_d32_load_library
    call get_linear_addr_edi
    call strcmp_32
    pop edx
    test eax, eax
    jz .found_load_library
    
    ; Check for d32_unload_library
    lea esi, [edx+8]
    push edx
    mov edi, str_d32_unload_library
    call get_linear_addr_edi
    call strcmp_32
    pop edx
    test eax, eax
    jz .found_unload_library
    
    ; Check for d32_get_export
    lea esi, [edx+8]
    push edx
    mov edi, str_d32_get_export
    call get_linear_addr_edi
    call strcmp_32
    pop edx
    test eax, eax
    jz .found_get_export
    
.next_export:
    ; Move to next export
    mov eax, [edx+4]            ; namelen
    add edx, 8                  ; skip offset and namelen
    add edx, eax                ; skip name
    
    pop ecx
    dec ecx
    jnz .export_loop
    
    ; Check if we found all required exports
    cmp dword [pm_d32_init_tsr], 0
    je .no_exports
    cmp dword [pm_d32_load_library], 0
    je .no_exports
    
    ; d32_unload_library and d32_get_export are optional for basic testing
    
    xor eax, eax                ; Success
    jmp .done

.found_init_tsr:
    mov eax, [edx]
    add eax, [pm_rt_code_base]
    mov [pm_d32_init_tsr], eax
    jmp .next_export

.found_load_library:
    mov eax, [edx]
    add eax, [pm_rt_code_base]
    mov [pm_d32_load_library], eax
    jmp .next_export

.found_unload_library:
    mov eax, [edx]
    add eax, [pm_rt_code_base]
    mov [pm_d32_unload_library], eax
    jmp .next_export

.found_get_export:
    mov eax, [edx]
    add eax, [pm_rt_code_base]
    mov [pm_d32_get_export], eax
    jmp .next_export

.no_exports:
    mov eax, -1

.done:
    pop edi
    pop esi
    pop edx
    pop ecx
    pop ebx
    ret

; Get linear address of string at EDI (like get_linear_addr but for EDI)
get_linear_addr_edi:
    add edi, [ebp+0]            ; Add segment base
    ret

; Simple string compare (ESI = str1, EDI = str2)
; Returns EAX = 0 if equal
strcmp_32:
    push esi
    push edi
.cmp_loop:
    mov al, [esi]
    mov ah, [edi]
    cmp al, ah
    jne .not_equal
    test al, al
    jz .equal
    inc esi
    inc edi
    jmp .cmp_loop
.equal:
    xor eax, eax
    jmp .cmp_done
.not_equal:
    mov eax, 1
.cmp_done:
    pop edi
    pop esi
    ret

; ============================================================================
; 32-bit API Call Wrapper
; Called from switch_to_pm_and_call via far call
; Stack has: [esp+8] = arg2, [esp+4] = arg1, [esp+0] = return address
; ============================================================================

call_pm_api_32:
    push ebp
    mov ebp, esp
    push ebx
    push ecx
    push edx
    push esi
    push edi
    
    ; Get the function to call
    mov eax, [int_d3_func]
    test eax, eax
    jz .no_func
    
    ; Push arguments and call
    mov ebx, [ebp+12]           ; arg2
    mov ecx, [ebp+8]            ; arg1
    
    push ebx                    ; Second arg
    push ecx                    ; First arg
    call eax
    add esp, 8
    
    ; Store result
    mov [int_d3_result], eax
    jmp .done

.no_func:
    mov dword [int_d3_result], 0

.done:
    pop edi
    pop esi
    pop edx
    pop ecx
    pop ebx
    pop ebp
    
    ; Return to 16-bit mode
    ; Need to switch back to 16-bit segments
    mov ax, [cs:rm_ds_sel]
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, [cs:rm_sp]
    
    ; Load result into AX:DX for 16-bit code
    mov eax, [int_d3_result]
    mov edx, eax
    shr edx, 16                 ; High word to DX
    
    ; Far return to 16-bit code (to api_call_return_16)
    push word [cs:rm_cs_sel]
    push word api_call_return_16
    retf

; ============================================================================
; Apply Relocations to RUNTIME.D32
; Returns: EAX = 0 success, -1 error
; ============================================================================

apply_runtime_relocs:
    ; Use stack for local variables to avoid corrupted pm_* memory
    ; Stack frame:
    ;   [ebp-4]  = code_base
    ;   [ebp-8]  = data_base
    ;   [ebp-12] = reloc_count
    ;   [ebp-16] = entry_offset
    push ebx
    push ecx
    push edx
    push esi
    push edi
    
    sub esp, 16                 ; Local variables

    mov esi, [ebp+28]           ; file_buffer from state
    
    ; Read header fields into locals
    mov eax, [esi+8]            ; code_offset
    add eax, [ebp+28]           ; + file_buffer = code_base
    mov [esp+12], eax           ; code_base at esp+12
    
    mov eax, [esi+16]           ; data_offset  
    add eax, [ebp+28]           ; + file_buffer = data_base
    mov [esp+8], eax            ; data_base at esp+8
    
    mov eax, [esi+28]           ; entry_point offset
    mov [esp+0], eax            ; entry_offset at esp+0
    
    movzx eax, word [esi+36]    ; reloc_count
    mov [esp+4], eax            ; reloc_count at esp+4

    ; Entry point = code_base + entry_offset
    mov eax, [esp+12]           ; code_base
    add eax, [esp+0]            ; + entry_offset
    mov [ebp+24], eax           ; Store runtime_entry in state

    ; Process relocations
    mov ecx, [esp+4]            ; reloc_count
    test ecx, ecx
    jz .relocs_done

    ; ESI = file_buffer + reloc_offset
    mov esi, [ebp+28]           ; file_buffer (also is header pointer)
    mov edi, [esi+32]           ; reloc_offset from header
    add esi, edi                ; ESI = relocation table

.reloc_loop:
    ; Relocation entry: offset[4], type[1], section[1], target[1], reserved[1]
    mov eax, [esi]              ; offset
    movzx ebx, byte [esi+4]     ; type
    movzx edx, byte [esi+5]     ; section (0=code, 1=data)
    push ecx
    movzx ecx, byte [esi+6]     ; target (0=code, 1=data, 2=bss)

    ; Only handle ABS32 (type 1)
    cmp bl, 1
    jne .next_reloc

    ; Calculate patch address based on section
    test dl, dl
    jnz .patch_data
    mov edi, [esp+16]           ; code_base (esp+12 + 4 for pushed ecx)
    jmp .calc_patch
.patch_data:
    mov edi, [esp+12]           ; data_base (esp+8 + 4 for pushed ecx)
.calc_patch:
    add edi, eax                ; EDI = address to patch

    ; Determine which base to add based on target
    mov eax, [edi]              ; Get current value
    cmp cl, 1
    je .target_data
    cmp cl, 2
    je .target_bss
    ; Default: target is code
    add eax, [esp+16]           ; + code_base
    jmp .store_reloc
.target_data:
    add eax, [esp+12]           ; + data_base
    jmp .store_reloc
.target_bss:
    ; BSS is at separately allocated memory
    ; Get bss_base from state structure at [ebp+32]
    add eax, [ebp+32]           ; + bss_base
.store_reloc:
    mov [edi], eax

.next_reloc:
    pop ecx
    add esi, 8
    dec ecx
    jnz .reloc_loop

.relocs_done:
    ; Save code_base and data_base to global variables for later use
    mov eax, [esp+12]           ; code_base
    mov [pm_rt_code_base], eax
    mov eax, [esp+8]            ; data_base
    mov [pm_rt_data_base], eax
    
    add esp, 16                 ; Clean up local variables
    xor eax, eax
    jmp .done

.fail:
    mov eax, -1
.done:
    pop edi
    pop esi
    pop edx
    pop ecx
    pop ebx
    ret

; ============================================================================
; 32-bit Helper: Get Linear Address
; ESI = offset within our segment
; Returns: ESI = linear address
; ============================================================================

get_linear_addr:
    ; EBP must point to our state structure (at heap_base)
    add esi, [ebp+0]            ; seg_base is at heap+0
    ret

; ============================================================================
; Video constants
; ============================================================================

VIDEO_BASE      equ 0xB8000     ; Text mode video memory
VIDEO_COLS      equ 80          ; Columns per row
VIDEO_ROWS      equ 25          ; Rows on screen
VIDEO_ATTR      equ 0x07        ; Light gray on black

; VGA cursor ports
VGA_CRTC_ADDR   equ 0x3D4
VGA_CRTC_DATA   equ 0x3D5
VGA_CURSOR_HI   equ 0x0E
VGA_CURSOR_LO   equ 0x0F

; ============================================================================
; 32-bit Helper: Get Cursor Position
; Returns: EAX = cursor offset (row * 80 + col)
; ============================================================================

get_cursor_pos:
    push edx
    
    ; Read cursor high byte
    mov dx, VGA_CRTC_ADDR
    mov al, VGA_CURSOR_HI
    out dx, al
    mov dx, VGA_CRTC_DATA
    in al, dx
    movzx eax, al
    shl eax, 8
    
    ; Read cursor low byte
    mov dx, VGA_CRTC_ADDR
    mov al, VGA_CURSOR_LO
    out dx, al
    mov dx, VGA_CRTC_DATA
    in al, dx
    movzx edx, al
    or eax, edx
    
    pop edx
    ret

; ============================================================================
; 32-bit Helper: Set Cursor Position
; EAX = cursor offset (row * 80 + col)
; ============================================================================

set_cursor_pos:
    push edx
    push eax
    
    ; Write cursor low byte
    mov dx, VGA_CRTC_ADDR
    push eax
    mov al, VGA_CURSOR_LO
    out dx, al
    pop eax
    mov dx, VGA_CRTC_DATA
    out dx, al
    
    ; Write cursor high byte
    mov dx, VGA_CRTC_ADDR
    mov al, VGA_CURSOR_HI
    out dx, al
    pop eax
    shr eax, 8
    mov dx, VGA_CRTC_DATA
    out dx, al
    
    pop edx
    ret

; ============================================================================
; 32-bit Helper: Scroll Screen Up One Line
; ============================================================================

scroll_screen:
    push eax
    push ecx
    push esi
    push edi
    
    ; Copy lines 1-24 to lines 0-23
    mov edi, VIDEO_BASE
    mov esi, VIDEO_BASE + (VIDEO_COLS * 2)
    mov ecx, (VIDEO_COLS * (VIDEO_ROWS - 1) * 2) / 4
    rep movsd
    
    ; Clear last line
    mov edi, VIDEO_BASE + (VIDEO_COLS * (VIDEO_ROWS - 1) * 2)
    mov eax, (VIDEO_ATTR << 8) | ' '
    mov ah, VIDEO_ATTR
    mov al, ' '
    mov ecx, VIDEO_COLS
.clear_loop:
    mov [edi], ax
    add edi, 2
    dec ecx
    jnz .clear_loop
    
    pop edi
    pop esi
    pop ecx
    pop eax
    ret

; ============================================================================
; 32-bit Helper: Print Character with cursor update
; AL = character to print
; ============================================================================

print_char_32:
    push eax
    push ebx
    push edx
    push edi
    
    movzx ebx, al               ; Save character
    
    ; Get current cursor position
    call get_cursor_pos
    mov edi, eax                ; EDI = cursor offset
    
    ; Handle special characters
    cmp bl, 13                  ; CR
    je .do_cr
    cmp bl, 10                  ; LF
    je .do_lf
    
    ; Write character to video memory
    mov eax, VIDEO_BASE
    lea eax, [eax + edi*2]
    mov byte [eax], bl
    mov byte [eax+1], VIDEO_ATTR
    
    ; Advance cursor
    inc edi
    
    ; Check for end of line
    mov eax, edi
    xor edx, edx
    mov ebx, VIDEO_COLS
    div ebx                     ; EAX = row, EDX = col
    ; If wrapped to next row naturally, that's fine
    jmp .update_cursor

.do_cr:
    ; Move cursor to start of current line
    mov eax, edi
    xor edx, edx
    mov ebx, VIDEO_COLS
    div ebx                     ; EAX = row
    imul edi, eax, VIDEO_COLS   ; EDI = row * 80
    jmp .update_cursor

.do_lf:
    ; Move cursor down one line
    add edi, VIDEO_COLS
    jmp .update_cursor

.update_cursor:
    ; Check if we need to scroll
    cmp edi, VIDEO_COLS * VIDEO_ROWS
    jb .no_scroll
    
    ; Scroll screen up
    call scroll_screen
    
    ; Put cursor on last line
    mov edi, VIDEO_COLS * (VIDEO_ROWS - 1)

.no_scroll:
    mov eax, edi
    call set_cursor_pos
    
    pop edi
    pop edx
    pop ebx
    pop eax
    ret

; ============================================================================
; 32-bit Helper: Print String
; ESI = pointer to string (in low memory)
; ============================================================================

print_string_32:
    push eax
    push esi

.loop:
    mov al, [esi]
    test al, al
    jz .done
    inc esi
    call print_char_32
    jmp .loop

.done:
    pop esi
    pop eax
    ret

; ============================================================================
; 32-bit Helper: DOS INT 21h Call
; EAX = AX value for INT 21h
; ============================================================================

dos_int21:
    push ebx
    push ecx
    push edx
    push esi
    push edi
    push ebp

    ; Build real mode call structure
    sub esp, 52
    mov edi, esp
    
    mov [edi+28], eax           ; EAX
    mov dword [edi+16], 0       ; EBX
    mov dword [edi+24], 0       ; ECX
    mov dword [edi+20], 0       ; EDX
    mov dword [edi+32], 0       ; Flags

    mov ax, 0x0300
    mov bl, 0x21                ; INT 21h
    xor bh, bh
    xor cx, cx
    push ds
    pop es
    int 0x31

    add esp, 52

    pop ebp
    pop edi
    pop esi
    pop edx
    pop ecx
    pop ebx
    ret

; ============================================================================
; 32-bit Helper: Print Hex Number
; EAX = value to print
; ============================================================================

print_hex_32:
    push eax
    push ebx
    push ecx
    push edx
    push esi
    
    mov ecx, 8                  ; 8 hex digits
    mov ebx, eax
.loop:
    rol ebx, 4                  ; Get next nibble
    mov eax, ebx
    and eax, 0x0F
    cmp al, 10
    jb .digit
    add al, 'A' - 10
    jmp .print
.digit:
    add al, '0'
.print:
    call print_char_32
    dec ecx
    jnz .loop
    
    pop esi
    pop edx
    pop ecx
    pop ebx
    pop eax
    ret

; ============================================================================
; 32-bit Helper: Print Decimal Number
; EAX = value to print
; ============================================================================

print_dec_32:
    push eax
    push ebx
    push ecx
    push edx
    
    mov ecx, 0                  ; Digit count
    mov ebx, 10
    
    test eax, eax
    jnz .push_digits
    ; Handle zero specially
    mov al, '0'
    call print_char_32
    jmp .done
    
.push_digits:
    test eax, eax
    jz .pop_digits
    xor edx, edx
    div ebx                     ; EAX = quotient, EDX = remainder
    push edx
    inc ecx
    jmp .push_digits
    
.pop_digits:
    test ecx, ecx
    jz .done
    pop eax
    add al, '0'
    call print_char_32
    dec ecx
    jmp .pop_digits
    
.done:
    pop edx
    pop ecx
    pop ebx
    pop eax
    ret


; ============================================================================
; 32-bit Helper: Simple Heap Allocator
; EAX = size to allocate
; Returns: EAX = pointer or 0 on failure
; ============================================================================

pm_alloc:
    ; EBP must point to state structure
    ; State: heap+4=base, heap+8=size, heap+12=ptr
    push ebx
    push ecx
    
    ; Align size to 16 bytes
    add eax, 15
    and eax, ~15
    
    ; Check if we have enough space
    mov ebx, [ebp+12]           ; heap_ptr
    mov ecx, ebx
    add ecx, eax
    
    ; Check against heap end
    mov ebx, [ebp+4]            ; heap_base
    add ebx, [ebp+8]            ; + heap_size
    sub ebx, 4096               ; Leave 4KB for stack
    cmp ecx, ebx
    ja .no_mem
    
    ; Allocate
    mov eax, [ebp+12]           ; heap_ptr
    mov [ebp+12], ecx           ; Update heap_ptr
    jmp .done
    
.no_mem:
    xor eax, eax
    
.done:
    pop ecx
    pop ebx
    ret

; ============================================================================
; 32-bit Helper: DOS File Operations via DPMI
; These need the filename in conventional memory (< 1MB)
; ============================================================================

; dos_open_file: Open file for reading
; ESI = filename (must be in low memory)
; Returns: EAX = handle or -1 on error
dos_open_file:
    push ebx
    push ecx
    push edx
    push edi
    
    sub esp, 52
    mov edi, esp
    
    ; INT 21h AH=3Dh AL=00h (open for reading)
    mov dword [edi+28], 0x3D00  ; AX
    mov [edi+20], esi           ; DX = filename offset
    ; DS needs to be set for real mode - filename is in our segment
    ; Since we're using flat model, the linear address IS the offset
    ; We need to convert linear to seg:off
    ; For addresses < 1MB: segment = linear >> 4, offset = linear & 0xF
    ; But simpler: use segment 0, offset = linear (works for < 64KB)
    mov eax, esi
    shr eax, 4
    mov [edi+36], ax            ; DS = segment
    mov eax, esi
    and eax, 0x0F
    mov [edi+20], eax           ; DX = offset
    mov dword [edi+32], 0       ; Flags
    
    mov ax, 0x0300
    mov bl, 0x21
    xor bh, bh
    xor cx, cx
    push ds
    pop es
    int 0x31
    
    ; Check carry flag
    test word [edi+32], 1
    jnz .error
    
    mov eax, [edi+28]           ; Get AX (file handle)
    and eax, 0xFFFF
    jmp .done
    
.error:
    mov eax, -1
    
.done:
    add esp, 52
    pop edi
    pop edx
    pop ecx
    pop ebx
    ret

; dos_file_size: Get file size
; EBX = file handle
; Returns: EAX = file size or -1 on error
dos_file_size:
    push ebx
    push ecx
    push edx
    push edi
    
    sub esp, 52
    mov edi, esp
    
    ; Save current position first (seek to 0 from current)
    ; Then seek to end, get position
    ; Then seek back to start
    
    ; Seek to end: INT 21h AH=42h AL=02h
    mov dword [edi+28], 0x4202  ; AX (seek from end)
    mov [edi+16], ebx           ; BX = handle
    mov dword [edi+24], 0       ; CX:DX = offset (0)
    mov dword [edi+20], 0
    mov dword [edi+32], 0
    
    mov ax, 0x0300
    mov bl, 0x21
    xor bh, bh
    xor cx, cx
    push ds
    pop es
    int 0x31
    
    test word [edi+32], 1       ; Check CF
    jnz .error
    
    ; DX:AX = file position (= size since we seeked to end)
    mov eax, [edi+20]           ; DX
    shl eax, 16
    mov ax, [edi+28]            ; AX
    push eax                    ; Save size
    
    ; Seek back to start (handle still in [edi+16] from first seek)
    mov dword [edi+28], 0x4200  ; Seek from start
    mov dword [edi+24], 0
    mov dword [edi+20], 0
    
    mov ax, 0x0300
    mov bl, 0x21
    xor bh, bh
    xor cx, cx
    int 0x31
    
    pop eax                     ; Restore size
    jmp .done
    
.error:
    mov eax, -1
    
.done:
    add esp, 52
    pop edi
    pop edx
    pop ecx
    pop ebx
    ret

; dos_alloc_mem: Allocate DOS conventional memory
; EAX = paragraphs needed (16 bytes each)
; Returns: EAX = segment, EDX = selector (or 0 on error)
dos_alloc_mem:
    push ebx
    push ecx
    push edi
    
    ; DPMI function 0x0100: Allocate DOS memory block
    mov ebx, eax            ; BX = paragraphs
    mov ax, 0x0100
    int 0x31
    jc .fail
    
    ; AX = real mode segment, DX = selector
    movzx eax, ax
    movzx edx, dx
    jmp .done
    
.fail:
    xor eax, eax
    xor edx, edx
    
.done:
    pop edi
    pop ecx
    pop ebx
    ret

; dos_free_mem: Free DOS conventional memory
; EAX = selector
dos_free_mem:
    push edx
    mov dx, ax
    mov ax, 0x0101
    int 0x31
    pop edx
    ret

; dos_read_chunk: Read from file into LOW memory buffer
; EBX = file handle
; ECX = buffer segment (real mode)
; EDX = bytes to read (max 64KB)
; Returns: EAX = bytes read or -1 on error
dos_read_chunk:
    push ebx
    push ecx
    push edx
    push edi
    push esi
    
    sub esp, 52
    mov edi, esp
    
    ; Zero the structure
    push ecx
    mov ecx, 13
    xor eax, eax
.zero:
    mov [edi + ecx*4 - 4], eax
    loop .zero
    pop ecx
    
    ; INT 21h AH=3Fh
    mov dword [edi+28], 0x3F00  ; AX = 3F00h
    mov [edi+16], ebx           ; BX = handle
    mov [edi+24], edx           ; CX = count
    mov word [edi+36], cx       ; DS = buffer segment (ECX contains segment)
    mov dword [edi+20], 0       ; DX = offset 0
    
    mov ax, 0x0300
    mov bl, 0x21
    xor bh, bh
    xor cx, cx
    push ds
    pop es
    int 0x31
    
    ; Check carry in flags
    test word [edi+32], 1
    jnz .error
    
    ; AX = bytes read
    mov eax, [edi+28]
    and eax, 0xFFFF
    jmp .done
    
.error:
    mov eax, -1
    
.done:
    add esp, 52
    pop esi
    pop edi
    pop edx
    pop ecx
    pop ebx
    ret

; dos_read_file_ext: Read file to extended memory using transfer buffer
; EBX = file handle  
; ECX = dest buffer (extended memory linear address)
; EDX = bytes to read
; Returns: EAX = bytes read or -1 on error
TRANSFER_SIZE equ 0x1000    ; 4KB transfer buffer (256 paragraphs)

dos_read_file_ext:
    push ebx
    push ecx
    push edx
    push esi
    push edi
    push ebp
    
    mov ebp, esp
    sub esp, 16
    ; [ebp-4]  = total bytes read
    ; [ebp-8]  = dest pointer
    ; [ebp-12] = bytes remaining  
    ; [ebp-16] = transfer buffer selector
    
    mov dword [ebp-4], 0
    mov [ebp-8], ecx
    mov [ebp-12], edx
    
    ; Allocate DOS transfer buffer (256 paragraphs = 4KB)
    mov eax, TRANSFER_SIZE / 16
    call dos_alloc_mem
    test eax, eax
    jz .alloc_fail
    
    mov [pm_xfer_seg], eax      ; Save segment for reading
    mov [ebp-16], edx           ; Save selector for freeing
    
    ; Calculate linear address of transfer buffer
    shl eax, 4                  ; segment * 16 = linear address
    mov [pm_xfer_linear], eax
    
.read_loop:
    mov eax, [ebp-12]
    test eax, eax
    jz .done_ok
    
    ; Determine chunk size
    cmp eax, TRANSFER_SIZE
    jbe .size_ok
    mov eax, TRANSFER_SIZE
.size_ok:
    mov esi, eax                ; ESI = this chunk size
    
    ; Read chunk into transfer buffer
    mov ebx, [ebp+20]           ; File handle (saved on stack)
    mov ecx, [pm_xfer_seg]
    mov edx, esi
    call dos_read_chunk
    test eax, eax
    js .read_error
    test eax, eax
    jz .done_ok                 ; EOF
    
    ; EAX = bytes actually read
    mov edi, eax
    
    ; Copy from transfer buffer to destination
    push esi
    mov esi, [pm_xfer_linear]
    mov ecx, [ebp-8]            ; ECX = dest
    
    ; Copy EAX bytes from ESI to ECX
    push eax
    push ecx
    push edi
    mov ecx, edi
    mov edi, [ebp-8]
.copy:
    mov al, [esi]
    mov [edi], al
    inc esi
    inc edi
    dec ecx
    jnz .copy
    pop edi
    pop ecx
    pop eax
    pop esi
    
    ; Update counters
    add [ebp-4], edi            ; total += bytes read
    add dword [ebp-8], edi      ; dest += bytes read
    sub [ebp-12], edi           ; remaining -= bytes read
    
    ; If we read less than requested, EOF
    cmp edi, esi
    jb .done_ok
    
    jmp .read_loop

.done_ok:
    ; Free transfer buffer
    mov eax, [ebp-16]
    call dos_free_mem
    
    mov eax, [ebp-4]
    jmp .done

.alloc_fail:
.read_error:
    ; Try to free transfer buffer if allocated
    mov eax, [ebp-16]
    test eax, eax
    jz .skip_free
    call dos_free_mem
.skip_free:
    mov eax, -1

.done:
    mov esp, ebp
    pop ebp
    pop edi
    pop esi
    pop edx
    pop ecx
    pop ebx
    ret

; dos_close_file: Close file
; EBX = file handle
dos_close_file:
    push eax
    push ebx
    push ecx
    push edx
    push edi
    
    sub esp, 52
    mov edi, esp
    
    mov dword [edi+28], 0x3E00  ; AH=3Eh
    mov [edi+16], ebx           ; BX = handle
    mov dword [edi+32], 0
    
    mov ax, 0x0300
    mov bl, 0x21
    xor bh, bh
    xor cx, cx
    push ds
    pop es
    int 0x31
    
    add esp, 52
    
    pop edi
    pop edx
    pop ecx
    pop ebx
    pop eax
    ret

; ============================================================================
; 32-bit mode variables (in low memory)
; ============================================================================

pm_seg_base:     dd 0           ; Linear base of our code/data segment
pm_filename:     dd 0
pm_runtime_fn:   dd 0
pm_heap_base:    dd 0
pm_heap_size:    dd 0
pm_heap_ptr:     dd 0
pm_file_handle:  dd 0
pm_file_size:    dd 0
pm_file_buffer:  dd 0
pm_xfer_seg:     dd 0        ; Transfer buffer segment
pm_xfer_linear:  dd 0        ; Transfer buffer linear address

; Runtime relocation variables
pm_rt_code_off:   dd 0
pm_rt_data_off:   dd 0
pm_rt_data_size:  dd 0
pm_rt_entry_off:  dd 0
pm_rt_reloc_off:  dd 0
pm_rt_reloc_cnt:  dd 0
pm_rt_code_base:  dd 0
pm_rt_data_base:  dd 0
pm_runtime_entry: dd 0

; TSR mode function pointers (filled in by load_runtime_tsr)
pm_d32_load_library:    dd 0
pm_d32_unload_library:  dd 0
pm_d32_get_export:      dd 0
pm_d32_init_tsr:        dd 0

; TSR mode state
tsr_initialized:  dd 0       ; Non-zero if TSR runtime is ready
tsr_ret_ptr:      dd 0       ; Far pointer for return to 16-bit code
tsr_32bit_ready:  db 0       ; Non-zero if 32-bit runtime has been initialized

; ============================================================================
; Back to 16-bit code
; ============================================================================

[BITS 16]

; ============================================================================
; TSR Return Points (called from 32-bit TSR init code)
; ============================================================================

tsr_return_16:
    ; TSR init successful, return with CF=0
    mov si, msg_tsr_pm_ok
    call print_string_pm
    clc
    ret

tsr_error_16:
    ; TSR init failed, return with CF=1
    mov si, msg_load_fail
    call print_string_pm
    stc
    ret

; ============================================================================
; Print String (Real Mode)
; SI = pointer to null-terminated string
; ============================================================================

print_string:
    push ax
    push bx
.loop:
    lodsb
    or al, al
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
; Print String (16-bit Protected Mode - uses DPMI)
; SI = pointer to null-terminated string (in CS)
; ============================================================================

print_string_pm:
    push ax
    push bx
    push cx
    push dx
    push di
    push es
    push ds
    
    push cs
    pop ds
    
.loop:
    lodsb
    or al, al
    jz .done
    
    ; Build real mode call structure on stack
    sub sp, 52
    mov di, sp
    push ss
    pop es
    
    ; Set up for INT 10h AH=0E
    mov ah, 0x0E
    mov [es:di+28], ax          ; AX
    mov word [es:di+16], 0x0007 ; BX
    mov word [es:di+32], 0      ; Flags
    
    mov ax, 0x0300              ; Simulate real mode interrupt
    mov bl, 0x10
    xor bh, bh
    xor cx, cx
    int 0x31
    
    add sp, 52
    jmp .loop
    
.done:
    pop ds
    pop es
    pop di
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; ============================================================================
; Exit Routines
; ============================================================================

exit_success:
    mov ax, 0x4C00
    int 0x21

exit_error:
    mov ax, 0x4C01
    int 0x21

; ============================================================================
; Data Section
; ============================================================================

section .data

; Messages
msg_starting:    db "D32 Loader v1.0", 13, 10, 0
msg_usage:       db "Usage: d32load <file.d32>", 13, 10, 0
msg_tsr_starting: db "D32 Bridge v1.0 - Installing TSR...", 13, 10, 0
msg_tsr_installed: db "INT D3h API installed. TSR resident.", 13, 10, 0
msg_already_installed: db "D32 Bridge already installed.", 13, 10, 0
msg_tsr_pm_ok:   db "TSR protected mode ready.", 13, 10, 0
msg_load_fail:   db "Error: Failed to load runtime.", 13, 10, 0
msg_no_dpmi:     db "Error: No DPMI host found. Run CWSDPMI first.", 13, 10, 0
msg_dpmi_found:  db "DPMI host detected.", 13, 10, 0
msg_entering_pm: db "Entering PM...", 13, 10, 0
msg_alloc_private: db "Allocating private data...", 13, 10, 0
msg_private_ok:  db "Private data OK.", 13, 10, 0
msg_mode_switch: db "Switching to PM...", 13, 10, 0
msg_alloc_fail:  db "Error: Private data alloc failed.", 13, 10, 0
msg_pm_error:    db "Error: Failed to enter protected mode.", 13, 10, 0
msg_in_pm:       db "In 16-bit PM.", 13, 10, 0
msg_desc_ok:     db "Descriptors allocated.", 13, 10, 0
msg_data_ok:     db "Data seg OK.", 13, 10, 0
msg_code_ok:     db "Code seg OK.", 13, 10, 0
msg_switch_fail: db "Error: DPMI mode switch failed.", 13, 10, 0
msg_desc_fail:   db "Error: Descriptor alloc failed.", 13, 10, 0
msg_data_base_fail:   db "Error: Data base failed.", 13, 10, 0
msg_data_limit_fail:  db "Error: Data limit failed.", 13, 10, 0
msg_data_access_fail: db "Error: Data access failed.", 13, 10, 0
msg_code_base_fail:   db "Error: Code base failed.", 13, 10, 0
msg_code_limit_fail:  db "Error: Code limit failed.", 13, 10, 0
msg_code_access_fail: db "Error: Code access failed.", 13, 10, 0
msg_mem_fail:    db "Error: Extended memory alloc failed.", 13, 10, 0

; 32-bit messages (need to be in low memory)
msg_pm32_ok:     db "32-bit protected mode OK!", 13, 10, 0
msg_heap_at:     db "Heap at 0x", 0
msg_heap_size_str: db ", size: ", 0
msg_bytes:       db " bytes", 13, 10, 0
msg_paren:       db "(", 0
msg_kb:          db " KB)", 13, 10, 0
msg_mb:          db " MB)", 13, 10, 0
msg_loading:     db "Loading: ", 0
runtime_filename: db "D:", 0x5C, "RUNTIME.D32", 0  ; 0x5C = backslash
msg_newline:     db 13, 10, 0
msg_file_size:   db "File size: ", 0
msg_d32_valid:   db "D32 header valid. ", 0
msg_relocs_ok:   db "Relocations applied.", 0
msg_entry_at:    db "Entry point: ", 0
msg_reloc_fail:  db "Error: Relocation failed.", 13, 10, 0
msg_success:     db "D32 loaded successfully!", 13, 10, 0
msg_open_fail:   db "Error: Cannot open file.", 13, 10, 0
msg_read_fail:   db "Error: Cannot read file.", 13, 10, 0
msg_alloc_failed: db "Error: Heap allocation failed.", 13, 10, 0
msg_bad_magic32: db "Error: Invalid D32 file.", 13, 10, 0
msg_export_fail: db "Error: Required exports not found.", 13, 10, 0

; TSR mode messages
msg_tsr_init:    db "Initializing TSR runtime...", 13, 10, 0
msg_tsr_ready:   db "TSR runtime ready.", 13, 10, 0
msg_tsr_loading: db "Loading RUNTIME.D32...", 13, 10, 0
msg_tsr_relocs:  db "Applying relocations...", 13, 10, 0
msg_tsr_relocs_ok: db "Relocations OK.", 13, 10, 0
msg_tsr_finding: db "Finding TSR exports...", 13, 10, 0
msg_tsr_found:   db "TSR exports found.", 13, 10, 0
msg_tsr_calling: db "Calling d32_init_tsr...", 13, 10, 0

; TSR export names (for finding functions)
str_d32_init_tsr:       db "d32_init_tsr", 0
str_d32_load_library:   db "d32_load_library", 0
str_d32_unload_library: db "d32_unload_library", 0
str_d32_get_export:     db "d32_get_export", 0

section .bss

; Filename buffer (must be in low memory for PM access)
filename_buf:    resb 128
filename_linear: resd 1

; Segment base address (for converting offsets to linear addresses)
seg_base_lo:     resw 1
seg_base_hi:     resw 1
seg_base_full:   resd 1

; DPMI info
dpmi_flags:      resw 1
dpmi_para:       resw 1
dpmi_entry:      resd 1

; Selectors
rm_cs_sel:       resw 1
rm_ds_sel:       resw 1
pm_code_sel:     resw 1
pm_data_sel:     resw 1

; Extended memory
ext_mem_addr:    resd 1
ext_mem_handle:  resd 1
heap_size:       resd 1

; DPMI memory info buffer (48 bytes needed)
mem_info:        resd 12

; Real mode stack save
rm_sp:           resw 1
rm_ss:           resw 1

; TSR data
old_int_d3:      resd 1          ; Original INT D3h vector
tsr_mode:        resb 1          ; 1 if running in TSR mode

; API call state (used by switch_to_pm_and_call)
int_d3_func:     resd 1          ; Function pointer to call
int_d3_arg1:     resd 1          ; First argument
int_d3_arg2:     resd 1          ; Second argument
int_d3_result:   resd 1          ; Result from call
saved_sp:        resw 1          ; Saved 16-bit SP
saved_ss:        resw 1          ; Saved 16-bit SS

; End of program marker for memory calculation
program_end:

; TSR end marker (includes all resident code)
tsr_end:
