; D32 Real Mode / Protected Mode Thunks
;
; This module provides the glue code for calling between real mode
; and protected mode:
;
; 1. Real mode -> Protected mode: Callbacks from real mode code
; 2. Protected mode -> Real mode: Calling BIOS/DOS interrupts
;
; These thunks use DPMI services for the mode transitions.

[BITS 32]

section .text

; ============================================================================
; Constants
; ============================================================================

; Real mode call structure offsets
RMC_EDI     equ 0
RMC_ESI     equ 4
RMC_EBP     equ 8
RMC_RES     equ 12
RMC_EBX     equ 16
RMC_EDX     equ 20
RMC_ECX     equ 24
RMC_EAX     equ 28
RMC_FLAGS   equ 32
RMC_ES      equ 34
RMC_DS      equ 36
RMC_FS      equ 38
RMC_GS      equ 40
RMC_IP      equ 42
RMC_CS      equ 44
RMC_SP      equ 46
RMC_SS      equ 48
RMC_SIZE    equ 50

; ============================================================================
; Real Mode Interrupt Call
; ============================================================================

;------------------------------------------------------------------------------
; int rm_int(uint8_t intno, rm_regs_t *regs)
;
; Calls a real mode interrupt using DPMI function 0300h.
; 
; Parameters:
;   intno - Interrupt number (0-255)
;   regs  - Pointer to register structure
;
; Returns:
;   0 on success, -1 on error
;------------------------------------------------------------------------------

global _rm_int
_rm_int:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    ; Copy register structure to stack
    mov esi, [ebp+12]           ; regs pointer
    sub esp, RMC_SIZE
    mov edi, esp

    ; Copy 50 bytes
    mov ecx, RMC_SIZE
.copy_in:
    mov al, [esi]
    mov [edi], al
    inc esi
    inc edi
    dec ecx
    jnz .copy_in

    ; Set up DPMI call
    mov ax, 0x0300              ; Simulate real mode interrupt
    mov bl, [ebp+8]             ; Interrupt number
    xor bh, bh                  ; Flags (0)
    xor cx, cx                  ; Words to copy from PM stack

    mov edi, esp                ; ES:EDI -> call structure
    push ss
    pop es

    int 0x31
    jc .error

    ; Copy registers back
    mov esi, esp
    mov edi, [ebp+12]           ; regs pointer
    mov ecx, RMC_SIZE
.copy_out:
    mov al, [esi]
    mov [edi], al
    inc esi
    inc edi
    dec ecx
    jnz .copy_out

    add esp, RMC_SIZE
    xor eax, eax                ; Success
    jmp .done

.error:
    add esp, RMC_SIZE
    mov eax, -1

.done:
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ============================================================================
; Real Mode Far Call
; ============================================================================

;------------------------------------------------------------------------------
; int rm_call(uint16_t seg, uint16_t off, rm_regs_t *regs)
;
; Calls a real mode far procedure using DPMI function 0301h.
;
; Parameters:
;   seg   - Real mode segment
;   off   - Real mode offset
;   regs  - Pointer to register structure
;
; Returns:
;   0 on success, -1 on error
;------------------------------------------------------------------------------

global _rm_call
_rm_call:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    ; Copy register structure to stack
    mov esi, [ebp+16]           ; regs pointer
    sub esp, RMC_SIZE
    mov edi, esp

    mov ecx, RMC_SIZE
.copy_in:
    mov al, [esi]
    mov [edi], al
    inc esi
    inc edi
    dec ecx
    jnz .copy_in

    ; Set CS:IP in call structure
    mov ax, [ebp+8]             ; segment
    mov [esp+RMC_CS], ax
    mov ax, [ebp+12]            ; offset
    mov [esp+RMC_IP], ax

    ; Set up DPMI call
    mov ax, 0x0301              ; Call real mode procedure with far return
    xor bh, bh                  ; Flags
    xor cx, cx                  ; Words to copy from PM stack

    mov edi, esp
    push ss
    pop es

    int 0x31
    jc .error

    ; Copy registers back
    mov esi, esp
    mov edi, [ebp+16]
    mov ecx, RMC_SIZE
.copy_out:
    mov al, [esi]
    mov [edi], al
    inc esi
    inc edi
    dec ecx
    jnz .copy_out

    add esp, RMC_SIZE
    xor eax, eax
    jmp .done

.error:
    add esp, RMC_SIZE
    mov eax, -1

.done:
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ============================================================================
; Real Mode Callback Allocation
; ============================================================================

;------------------------------------------------------------------------------
; int rm_alloc_callback(void *pm_proc, rm_regs_t *regs, 
;                       uint16_t *seg_out, uint16_t *off_out)
;
; Allocates a real mode callback using DPMI function 0303h.
; When real mode code calls this callback, it will switch to protected
; mode and call pm_proc.
;
; Parameters:
;   pm_proc - Protected mode procedure to call
;   regs    - Pointer to register structure (used for callback info)
;   seg_out - Output: real mode segment of callback
;   off_out - Output: real mode offset of callback
;
; Returns:
;   0 on success, -1 on error
;------------------------------------------------------------------------------

global _rm_alloc_callback
_rm_alloc_callback:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    mov ax, 0x0303              ; Allocate real mode callback
    mov esi, [ebp+8]            ; DS:ESI = protected mode procedure
    mov edi, [ebp+12]           ; ES:EDI = register structure
    push ds
    pop es                      ; ES = DS

    int 0x31
    jc .error

    ; CX:DX = real mode callback address
    mov eax, [ebp+16]           ; seg_out
    mov [eax], cx
    mov eax, [ebp+20]           ; off_out
    mov [eax], dx

    xor eax, eax
    jmp .done

.error:
    mov eax, -1

.done:
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

;------------------------------------------------------------------------------
; int rm_free_callback(uint16_t seg, uint16_t off)
;
; Frees a real mode callback using DPMI function 0304h.
;
; Parameters:
;   seg - Real mode segment of callback
;   off - Real mode offset of callback
;
; Returns:
;   0 on success, -1 on error
;------------------------------------------------------------------------------

global _rm_free_callback
_rm_free_callback:
    push ebp
    mov ebp, esp

    mov ax, 0x0304              ; Free real mode callback
    mov cx, [ebp+8]             ; CX = segment
    mov dx, [ebp+12]            ; DX = offset

    int 0x31
    jc .error

    xor eax, eax
    jmp .done

.error:
    mov eax, -1

.done:
    pop ebp
    ret

; ============================================================================
; Common Interrupt Wrappers
; ============================================================================

;------------------------------------------------------------------------------
; void int10h(rm_regs_t *regs)
; Video BIOS interrupt
;------------------------------------------------------------------------------

global _int10h
_int10h:
    push ebp
    mov ebp, esp

    push dword [ebp+8]          ; regs
    push dword 0x10             ; INT 10h
    call _rm_int
    add esp, 8

    pop ebp
    ret

;------------------------------------------------------------------------------
; void int13h(rm_regs_t *regs)
; Disk BIOS interrupt
;------------------------------------------------------------------------------

global _int13h
_int13h:
    push ebp
    mov ebp, esp

    push dword [ebp+8]
    push dword 0x13
    call _rm_int
    add esp, 8

    pop ebp
    ret

;------------------------------------------------------------------------------
; void int16h(rm_regs_t *regs)
; Keyboard BIOS interrupt
;------------------------------------------------------------------------------

global _int16h
_int16h:
    push ebp
    mov ebp, esp

    push dword [ebp+8]
    push dword 0x16
    call _rm_int
    add esp, 8

    pop ebp
    ret

;------------------------------------------------------------------------------
; void int21h(rm_regs_t *regs)
; DOS interrupt
;------------------------------------------------------------------------------

global _int21h
_int21h:
    push ebp
    mov ebp, esp

    push dword [ebp+8]
    push dword 0x21
    call _rm_int
    add esp, 8

    pop ebp
    ret

;------------------------------------------------------------------------------
; void int33h(rm_regs_t *regs)
; Mouse driver interrupt
;------------------------------------------------------------------------------

global _int33h
_int33h:
    push ebp
    mov ebp, esp

    push dword [ebp+8]
    push dword 0x33
    call _rm_int
    add esp, 8

    pop ebp
    ret

; ============================================================================
; Register Structure Type Definition (for C header)
; ============================================================================

; typedef struct {
;     uint32_t edi, esi, ebp, reserved;
;     uint32_t ebx, edx, ecx, eax;
;     uint16_t flags, es, ds, fs, gs;
;     uint16_t ip, cs, sp, ss;
; } rm_regs_t;

section .data

; Exported size of register structure
global _rm_regs_size
_rm_regs_size: dd RMC_SIZE

