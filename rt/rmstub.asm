; D32 Real Mode Stub
; 
; This is the entry point for the D32 loader. It runs in real mode,
; initializes DPMI, switches to protected mode, then the PM runtime
; loads the D32 file using extended memory.
;
; Build: nasm -f bin rmstub.asm -o d32load.com
; Usage: d32load.com <filename.d32>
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
    jc .no_file

    ; Print startup message
    mov si, msg_starting
    call print_string

    ; Check for DPMI host
    call check_dpmi
    jc .no_dpmi

    ; Enter protected mode and run
    call enter_protected_mode
    jc .pm_error

    ; Should not return here normally
    jmp exit_success

.no_file:
    mov si, msg_usage
    call print_string
    jmp exit_error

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

; ============================================================================
; Back to 16-bit code
; ============================================================================

[BITS 16]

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

; End of program marker
program_end:
