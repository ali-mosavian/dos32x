; D32 Micro libc - DPMI Syscall Wrappers
;
; Low-level system call interface for DPMI operations.
; These functions are called from C code.

[BITS 32]

section .text

; ============================================================================
; DOS File Operations via DPMI
; ============================================================================

; Structure for real mode call (50 bytes)
; Offset  Size  Register
; 0       4     EDI
; 4       4     ESI
; 8       4     EBP
; 12      4     Reserved
; 16      4     EBX
; 20      4     EDX
; 24      4     ECX
; 28      4     EAX
; 32      2     Flags
; 34      2     ES
; 36      2     DS
; 38      2     FS
; 40      2     GS
; 42      2     IP (ignored)
; 44      2     CS (ignored)
; 46      2     SP (0 = use DPMI host stack)
; 48      2     SS (0 = use DPMI host stack)

; ----------------------------------------------------------------------------
; int dos_open(const char *path, int mode)
; Opens a file. Returns file handle or -1 on error.
; mode: 0 = read, 1 = write, 2 = read/write
; ----------------------------------------------------------------------------
global _dos_open
_dos_open:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi
    sub esp, 52                 ; Real mode call structure

    ; We need to copy the path to conventional memory
    ; For now, assume path is already in conventional memory (< 1MB)
    ; A proper implementation would allocate DOS memory and copy

    mov edi, esp
    mov dword [edi+28], 0x3D00  ; AX = 3D00h (open file)
    mov eax, [ebp+12]           ; mode
    or [edi+28], eax            ; AL = mode
    mov eax, [ebp+8]            ; path pointer
    mov [edi+20], eax           ; DX = offset
    ; DS would need to be set to segment of path
    ; For flat model, assume it's in first 1MB

    mov ax, 0x0300              ; Simulate real mode interrupt
    mov bl, 0x21                ; INT 21h
    xor bh, bh
    xor cx, cx
    push ss
    pop es
    int 0x31

    ; Check carry flag in returned flags
    test word [edi+32], 1       ; CF set?
    jnz .error

    mov eax, [edi+28]           ; Get AX (file handle)
    and eax, 0xFFFF
    jmp .done

.error:
    mov eax, -1

.done:
    add esp, 52
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ----------------------------------------------------------------------------
; int dos_close(int handle)
; Closes a file. Returns 0 on success, -1 on error.
; ----------------------------------------------------------------------------
global _dos_close
_dos_close:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi
    sub esp, 52

    mov edi, esp
    xor eax, eax
    mov ecx, 13                 ; Clear structure
    rep stosd
    mov edi, esp

    mov dword [edi+28], 0x3E00  ; AX = 3E00h (close file)
    mov eax, [ebp+8]            ; handle
    mov [edi+16], eax           ; BX = handle

    mov ax, 0x0300
    mov bl, 0x21
    xor bh, bh
    xor cx, cx
    push ss
    pop es
    int 0x31

    test word [edi+32], 1
    jnz .error
    xor eax, eax
    jmp .done

.error:
    mov eax, -1

.done:
    add esp, 52
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ----------------------------------------------------------------------------
; int dos_read(int handle, void *buf, int count)
; Reads from a file. Returns bytes read or -1 on error.
; ----------------------------------------------------------------------------
global _dos_read
_dos_read:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi
    sub esp, 52

    mov edi, esp
    xor eax, eax
    mov ecx, 13
    rep stosd
    mov edi, esp

    mov dword [edi+28], 0x3F00  ; AX = 3F00h (read file)
    mov eax, [ebp+8]            ; handle
    mov [edi+16], eax           ; BX = handle
    mov eax, [ebp+16]           ; count
    mov [edi+24], eax           ; CX = count
    mov eax, [ebp+12]           ; buffer
    mov [edi+20], eax           ; DX = buffer offset

    mov ax, 0x0300
    mov bl, 0x21
    xor bh, bh
    xor cx, cx
    push ss
    pop es
    int 0x31

    test word [edi+32], 1
    jnz .error
    mov eax, [edi+28]           ; AX = bytes read
    and eax, 0xFFFF
    jmp .done

.error:
    mov eax, -1

.done:
    add esp, 52
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ----------------------------------------------------------------------------
; int dos_write(int handle, const void *buf, int count)
; Writes to a file. Returns bytes written or -1 on error.
; ----------------------------------------------------------------------------
global _dos_write
_dos_write:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi
    sub esp, 52

    mov edi, esp
    xor eax, eax
    mov ecx, 13
    rep stosd
    mov edi, esp

    mov dword [edi+28], 0x4000  ; AX = 4000h (write file)
    mov eax, [ebp+8]            ; handle
    mov [edi+16], eax           ; BX = handle
    mov eax, [ebp+16]           ; count
    mov [edi+24], eax           ; CX = count
    mov eax, [ebp+12]           ; buffer
    mov [edi+20], eax           ; DX = buffer offset

    mov ax, 0x0300
    mov bl, 0x21
    xor bh, bh
    xor cx, cx
    push ss
    pop es
    int 0x31

    test word [edi+32], 1
    jnz .error
    mov eax, [edi+28]           ; AX = bytes written
    and eax, 0xFFFF
    jmp .done

.error:
    mov eax, -1

.done:
    add esp, 52
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

; ----------------------------------------------------------------------------
; void dos_exit(int code)
; Terminates the program.
; ----------------------------------------------------------------------------
global _dos_exit
_dos_exit:
    push ebp
    mov ebp, esp
    sub esp, 52

    mov edi, esp
    xor eax, eax
    mov ecx, 13
    rep stosd
    mov edi, esp

    mov eax, 0x4C00             ; AX = 4C00h (exit)
    mov ebx, [ebp+8]            ; exit code
    or al, bl                   ; AL = exit code
    mov [edi+28], eax

    mov ax, 0x0300
    mov bl, 0x21
    xor bh, bh
    xor cx, cx
    push ss
    pop es
    int 0x31

    ; Should not return
    cli
    hlt

; ============================================================================
; DPMI Memory Operations
; ============================================================================

; ----------------------------------------------------------------------------
; void *dpmi_alloc_dos(int paragraphs)
; Allocates DOS conventional memory.
; Returns segment address or 0 on error.
; ----------------------------------------------------------------------------
global _dpmi_alloc_dos
_dpmi_alloc_dos:
    push ebp
    mov ebp, esp
    push ebx

    mov ax, 0x0100              ; Allocate DOS memory block
    mov bx, [ebp+8]             ; paragraphs
    int 0x31

    jc .error
    movzx eax, ax               ; Return selector
    jmp .done

.error:
    xor eax, eax

.done:
    pop ebx
    pop ebp
    ret

; ----------------------------------------------------------------------------
; void dpmi_free_dos(int selector)
; Frees DOS conventional memory.
; ----------------------------------------------------------------------------
global _dpmi_free_dos
_dpmi_free_dos:
    push ebp
    mov ebp, esp
    push ebx

    mov ax, 0x0101              ; Free DOS memory block
    mov dx, [ebp+8]             ; selector
    int 0x31

    pop ebx
    pop ebp
    ret

; ----------------------------------------------------------------------------
; void *dpmi_alloc_ext(unsigned int size, unsigned int *handle)
; Allocates extended memory.
; Returns linear address or 0 on error. Handle stored at *handle.
; ----------------------------------------------------------------------------
global _dpmi_alloc_ext
_dpmi_alloc_ext:
    push ebp
    mov ebp, esp
    push ebx
    push esi
    push edi

    mov ax, 0x0501              ; Allocate memory block
    mov ecx, [ebp+8]            ; size (low word)
    mov ebx, ecx
    shr ebx, 16                 ; size (high word)
    and ecx, 0xFFFF
    int 0x31

    jc .error

    ; BX:CX = linear address
    ; SI:DI = handle
    mov eax, ebx
    shl eax, 16
    or eax, ecx                 ; Linear address

    ; Store handle
    mov edx, [ebp+12]           ; handle pointer
    test edx, edx
    jz .done
    mov ecx, esi
    shl ecx, 16
    or ecx, edi
    mov [edx], ecx

.done:
    pop edi
    pop esi
    pop ebx
    pop ebp
    ret

.error:
    xor eax, eax
    jmp .done

; ----------------------------------------------------------------------------
; void dpmi_free_ext(unsigned int handle)
; Frees extended memory.
; ----------------------------------------------------------------------------
global _dpmi_free_ext
_dpmi_free_ext:
    push ebp
    mov ebp, esp
    push esi
    push edi

    mov ax, 0x0502              ; Free memory block
    mov edi, [ebp+8]            ; handle (low word)
    mov esi, edi
    shr esi, 16                 ; handle (high word)
    and edi, 0xFFFF
    int 0x31

    pop edi
    pop esi
    pop ebp
    ret

