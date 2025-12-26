; DOS Syscall Assembly Helpers for D32 Runtime
;
; These functions use DPMI to call DOS interrupts from 32-bit protected mode.
;
; Build: nasm -f elf32 dossys_asm.asm -o dossys_asm.o

[BITS 32]

section .text

; ============================================================================
; _dos_int21 - Simulate real mode INT 21h
;
; int _dos_int21(uint32_t ax, uint32_t bx, uint32_t cx, uint32_t dx,
;                uint32_t ds, uint32_t es);
;
; Returns AX on success, -1 on error (carry set)
; ============================================================================

global _dos_int21
_dos_int21:
    push ebp
    mov ebp, esp
    push ebx
    push ecx
    push edx
    push esi
    push edi
    
    ; Build DPMI real mode call structure on stack (52 bytes)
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
    
    ; Fill in register values
    ; Structure layout:
    ;   +0:  EDI
    ;   +4:  ESI
    ;   +8:  EBP
    ;   +12: reserved
    ;   +16: EBX
    ;   +20: EDX
    ;   +24: ECX
    ;   +28: EAX
    ;   +32: Flags
    ;   +34: ES
    ;   +36: DS
    ;   +38: FS
    ;   +40: GS
    ;   +42: IP (ignored)
    ;   +44: CS (ignored)
    ;   +46: SP (0 = use DPMI stack)
    ;   +48: SS (0 = use DPMI stack)
    
    mov eax, [ebp+8]            ; AX parameter
    mov [edi+28], eax
    mov eax, [ebp+12]           ; BX parameter
    mov [edi+16], eax
    mov eax, [ebp+16]           ; CX parameter
    mov [edi+24], eax
    mov eax, [ebp+20]           ; DX parameter
    mov [edi+20], eax
    mov eax, [ebp+24]           ; DS parameter
    mov [edi+36], ax
    mov eax, [ebp+28]           ; ES parameter
    mov [edi+34], ax
    
    ; DPMI function 0x0300: Simulate real mode interrupt
    mov ax, 0x0300
    mov bl, 0x21                ; INT 21h
    xor bh, bh                  ; Flags = 0
    xor cx, cx                  ; Words to copy from PM stack = 0
    push ds
    pop es                      ; ES:EDI = call structure
    int 0x31
    jc .error
    
    ; Check carry flag in returned flags
    test word [edi+32], 1
    jnz .error
    
    ; Return AX (or DX:AX for seek)
    mov eax, [edi+28]           ; Get returned AX
    movzx edx, word [edi+20]    ; Get returned DX
    
    ; For file size/seek, combine DX:AX
    ; Check if this was a seek call (AH=42h)
    mov ecx, [ebp+8]
    and ecx, 0xFF00
    cmp ecx, 0x4200
    jne .not_seek
    
    ; Combine DX:AX into EAX
    shl edx, 16
    and eax, 0xFFFF
    or eax, edx
    jmp .done
    
.not_seek:
    and eax, 0xFFFF             ; Just return AX
    jmp .done
    
.error:
    mov eax, -1
    
.done:
    add esp, 52
    pop edi
    pop esi
    pop edx
    pop ecx
    pop ebx
    pop ebp
    ret

; ============================================================================
; _dos_alloc - Allocate DOS memory block (DPMI 0x0100)
;
; int _dos_alloc(uint32_t paragraphs);
; Returns: Low 16 bits = segment, high 16 bits = selector, or -1 on error
; ============================================================================

global _dos_alloc
_dos_alloc:
    push ebx
    
    mov ebx, [esp+8]            ; Paragraphs to allocate
    mov ax, 0x0100
    int 0x31
    jc .error
    
    ; AX = real mode segment, DX = selector
    movzx eax, ax
    movzx edx, dx
    shl edx, 16
    or eax, edx                 ; Return segment | (selector << 16)
    jmp .done
    
.error:
    mov eax, -1
    
.done:
    pop ebx
    ret

; ============================================================================
; _dos_free - Free DOS memory block (DPMI 0x0101)
;
; void _dos_free(uint16_t selector);
; ============================================================================

global _dos_free
_dos_free:
    mov dx, [esp+4]             ; Selector
    mov ax, 0x0101
    int 0x31
    ret

; ============================================================================
; _video_putchar - Write character directly to video memory
;
; void _video_putchar(char c);
;
; This writes to text mode video memory at 0xB8000 and updates the cursor.
; ============================================================================

global _video_putchar
_video_putchar:
    push ebx
    push edx
    push edi
    
    movzx ebx, byte [esp+16]    ; Character
    
    ; Get cursor position from VGA registers
    mov dx, 0x3D4
    mov al, 0x0F                ; Cursor low register
    out dx, al
    mov dx, 0x3D5
    in al, dx
    movzx edi, al               ; Low byte of position
    
    mov dx, 0x3D4
    mov al, 0x0E                ; Cursor high register
    out dx, al
    mov dx, 0x3D5
    in al, dx
    shl eax, 8
    or edi, eax                 ; EDI = cursor position (0-1999)
    
    ; Handle special characters
    cmp bl, 13                  ; CR
    je .do_cr
    cmp bl, 10                  ; LF
    je .do_lf
    cmp bl, 8                   ; Backspace
    je .do_bs
    
    ; Write character to video memory
    mov eax, 0xB8000
    lea eax, [eax + edi*2]
    mov byte [eax], bl
    mov byte [eax+1], 0x07      ; Light gray on black
    
    ; Advance cursor
    inc edi
    
    ; Check for line wrap
    mov eax, edi
    xor edx, edx
    mov ecx, 80
    div ecx                     ; EAX = row, EDX = col
    ; Let scroll handle overflow
    jmp .update_cursor
    
.do_cr:
    ; Move to start of current line
    mov eax, edi
    xor edx, edx
    mov ecx, 80
    div ecx                     ; EAX = row
    imul edi, eax, 80           ; EDI = row * 80
    jmp .update_cursor
    
.do_lf:
    ; Move down one line
    add edi, 80
    jmp .check_scroll
    
.do_bs:
    ; Move cursor back one (if not at start)
    test edi, edi
    jz .update_cursor
    dec edi
    ; Optionally clear character
    mov eax, 0xB8000
    lea eax, [eax + edi*2]
    mov byte [eax], ' '
    jmp .update_cursor
    
.check_scroll:
    ; Disabled scrolling for debugging - just wrap cursor
    cmp edi, 2000               ; 80 * 25
    jb .update_cursor
    mov edi, 0                  ; Wrap to top of screen instead of scrolling
    jmp .update_cursor
    
    ; Original scroll code (disabled):
    nop
    nop
    
    ; Scroll screen up one line
    push esi
    mov esi, 0xB8000 + 160      ; Start of line 1
    mov eax, 0xB8000            ; Start of line 0
.scroll_loop:
    mov edx, [esi]
    mov [eax], edx
    add esi, 4
    add eax, 4
    cmp esi, 0xB8000 + 4000     ; End of screen
    jb .scroll_loop
    
    ; Clear last line
    mov edi, 0xB8000 + 3840     ; Start of line 24
    mov eax, 0x07200720         ; Two spaces with attribute 0x07
    mov ecx, 40                 ; 80 chars / 2 = 40 dwords
.clear_loop:
    mov [edi], eax
    add edi, 4
    dec ecx
    jnz .clear_loop
    
    pop esi
    mov edi, 1920               ; Cursor at start of last line
    
.update_cursor:
    ; Update cursor position in VGA registers
    mov dx, 0x3D4
    mov al, 0x0F
    out dx, al
    mov dx, 0x3D5
    mov eax, edi
    out dx, al                  ; Low byte
    
    mov dx, 0x3D4
    mov al, 0x0E
    out dx, al
    mov dx, 0x3D5
    mov eax, edi
    shr eax, 8
    out dx, al                  ; High byte
    
    pop edi
    pop edx
    pop ebx
    ret

section .data

section .bss

