; D32 Protected Mode Runtime
;
; 32-bit protected mode code that:
; - Initializes the runtime environment
; - Loads and relocates D32 code
; - Provides system call interface
;
; This code is entered from rmstub.asm after DPMI mode switch.

[BITS 32]

%include "../include/d32defs.inc"

; ============================================================================
; Exported Symbols
; ============================================================================

global _pm_entry
global _pm_exit
global _dpmi_int
global _dos_print

; ============================================================================
; External Symbols (from loader.c)
; ============================================================================

extern _d32_load
extern _d32_relocate
extern _d32_get_entry

; ============================================================================
; Constants
; ============================================================================

VIDEO_BASE      equ 0xB8000     ; Text mode video memory
VIDEO_ATTR      equ 0x07        ; Light gray on black

; ============================================================================
; Protected Mode Entry Point
; ============================================================================

section .text

_pm_entry:
    ; Stack contains:
    ;   [esp+4] = heap base address
    ;   [esp+0] = d32 linear address (file loaded by real mode stub)

    ; Save parameters
    mov eax, [esp]
    mov [d32_file_base], eax
    mov eax, [esp+4]
    mov [heap_base], eax

    ; Set up heap pointer
    mov eax, [heap_base]
    mov [heap_ptr], eax

    ; Print startup message
    mov esi, msg_pm_started
    call print_string

    ; Initialize the loader
    call init_loader
    test eax, eax
    jnz .load_failed

    ; Get entry point from loaded D32
    call _d32_get_entry
    test eax, eax
    jz .no_entry

    ; Call the user's entry point
    ; Prototype: int main(void)
    call eax

    ; EAX contains return value
    push eax
    mov esi, msg_user_returned
    call print_string
    pop eax

    ; Exit to DOS
    jmp _pm_exit

.load_failed:
    mov esi, msg_load_failed
    call print_string
    mov eax, 1
    jmp _pm_exit

.no_entry:
    mov esi, msg_no_entry
    call print_string
    mov eax, 1
    jmp _pm_exit

; ============================================================================
; Initialize Loader
; Returns: EAX = 0 on success, non-zero on error
; ============================================================================

init_loader:
    push ebx
    push ecx
    push edx

    ; Load the D32 file
    mov eax, [d32_file_base]
    push eax
    call _d32_load
    add esp, 4
    test eax, eax
    jnz .failed

    ; Apply relocations
    call _d32_relocate
    test eax, eax
    jnz .failed

    xor eax, eax                ; Success

.done:
    pop edx
    pop ecx
    pop ebx
    ret

.failed:
    mov eax, 1
    jmp .done

; ============================================================================
; Exit to DOS
; EAX = exit code
; ============================================================================

_pm_exit:
    push eax                    ; Save exit code

    ; Use DPMI to terminate
    ; INT 21h, AH=4Ch
    mov eax, 0x4C00
    pop ebx
    mov al, bl                  ; Exit code in AL
    call _dos_int21

    ; Should not reach here
    cli
    hlt

; ============================================================================
; Call DOS INT 21h via DPMI
; EAX = AX value for INT 21h
; Returns: EAX = result
; ============================================================================

_dos_int21:
    push ebx
    push ecx
    push edx
    push esi
    push edi
    push ebp

    ; Build real mode call structure on stack
    sub esp, 50

    mov edi, esp
    mov [edi+0], eax            ; AX (register save area)
    mov dword [edi+4], 0        ; BX
    mov dword [edi+8], 0        ; CX
    mov dword [edi+12], 0       ; DX
    mov dword [edi+16], 0       ; SI
    mov dword [edi+20], 0       ; DI
    mov dword [edi+24], 0       ; BP
    mov dword [edi+28], 0       ; DS
    mov dword [edi+32], 0       ; ES
    mov dword [edi+36], 0       ; FS
    mov dword [edi+40], 0       ; GS
    mov dword [edi+44], 0       ; Flags
    mov dword [edi+48], 0       ; SS:SP (use DPMI host stack)

    ; Call DPMI simulate real mode interrupt
    mov ax, 0x0300              ; Simulate real mode interrupt
    mov bl, 0x21                ; INT 21h
    xor bh, bh                  ; Flags
    xor cx, cx                  ; Words to copy from PM stack
    int 0x31

    mov eax, [edi+0]            ; Get returned AX

    add esp, 50

    pop ebp
    pop edi
    pop esi
    pop edx
    pop ecx
    pop ebx
    ret

; ============================================================================
; General DPMI Interrupt Call
; void dpmi_int(uint8_t intno, dpmi_regs_t *regs)
; ============================================================================

_dpmi_int:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    mov bl, [ebp+8]             ; Interrupt number
    mov edi, [ebp+12]           ; Pointer to register structure

    mov ax, 0x0300              ; Simulate real mode interrupt
    xor bh, bh
    xor cx, cx
    int 0x31

    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ============================================================================
; Print String to Console
; ESI = pointer to null-terminated string
; Uses BIOS INT 10h via DPMI
; ============================================================================

print_string:
    push eax
    push ebx
    push ecx
    push edx
    push edi

.loop:
    lodsb
    test al, al
    jz .done

    ; Build real mode call structure
    sub esp, 50
    mov edi, esp
    mov ah, 0x0E                ; Teletype output
    mov [edi+0], ax             ; AX
    mov dword [edi+4], 0x0007   ; BX = page 0, color 7
    mov dword [edi+8], 0        ; CX
    mov dword [edi+12], 0       ; DX
    mov dword [edi+44], 0       ; Flags

    mov ax, 0x0300
    mov bl, 0x10                ; INT 10h
    xor bh, bh
    xor cx, cx
    int 0x31

    add esp, 50
    jmp .loop

.done:
    pop edi
    pop edx
    pop ecx
    pop ebx
    pop eax
    ret

; ============================================================================
; Print String using DOS
; void dos_print(const char *str)
; ============================================================================

_dos_print:
    push ebp
    mov ebp, esp
    push esi

    mov esi, [ebp+8]
    call print_string

    pop esi
    pop ebp
    ret

; ============================================================================
; Simple Heap Allocator (bump allocator)
; void *pm_alloc(size_t size)
; ============================================================================

global _pm_alloc

_pm_alloc:
    push ebp
    mov ebp, esp

    mov eax, [heap_ptr]         ; Current heap pointer
    mov ecx, [ebp+8]            ; Size requested
    
    ; Align to 16 bytes
    add ecx, 15
    and ecx, 0xFFFFFFF0

    ; Check if we have space (simple check - 1MB heap)
    mov edx, eax
    add edx, ecx
    mov ebx, [heap_base]
    add ebx, 0x100000           ; 1MB heap limit
    cmp edx, ebx
    ja .no_memory

    ; Update heap pointer
    mov [heap_ptr], edx

    ; Return old pointer (allocated block)
    pop ebp
    ret

.no_memory:
    xor eax, eax                ; Return NULL
    pop ebp
    ret

; ============================================================================
; Data Section
; ============================================================================

section .data

msg_pm_started:   db "Protected mode runtime initialized.", 13, 10, 0
msg_load_failed:  db "Error: D32 load/relocate failed.", 13, 10, 0
msg_no_entry:     db "Error: No entry point found.", 13, 10, 0
msg_user_returned: db "User code returned.", 13, 10, 0

section .bss

d32_file_base:  resd 1          ; Linear address of loaded D32 file
heap_base:      resd 1          ; Base of heap memory
heap_ptr:       resd 1          ; Current heap allocation pointer

