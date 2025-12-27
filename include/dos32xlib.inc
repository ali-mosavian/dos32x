; DOS32X Library API Declarations
;
; Include this file in your 16-bit assembly programs to use DOS32X.
;
; Usage:
;   %include "dos32xlib.inc"
;
;   start:
;       call d32_init           ; Initialize DOS32X (enters PM)
;       test ax, ax
;       jnz error
;
;       mov dx, lib_name
;       call d32_load           ; Load library -> AX = handle
;       test ax, ax
;       jz error
;       mov [handle], ax
;
;       mov bx, [handle]
;       mov dx, func_name
;       call d32_get_func       ; Get callback -> DX:AX
;       mov [func_ptr], ax
;       mov [func_ptr+2], dx
;
;       push word 3             ; arg2
;       push word 5             ; arg1
;       call far [func_ptr]     ; Returns in AX
;       add sp, 4
;
;       call d32_exit           ; Clean up
;       mov ax, 0x4C00
;       int 0x21

; ============================================================================
; External Function Declarations
; ============================================================================

; d32_init - Initialize DOS32X Runtime
;
; Must be called first. Enters protected mode, loads RUNTIME.D32X.
;
; Parameters: None
; Returns:    AX = 0 success, non-zero = error code
; Clobbers:   All except segment registers
extern d32_init

; d32_load - Load a D32X Library
;
; Parameters: DX = pointer to filename (null-terminated)
; Returns:    AX = handle (1-based), 0 on error
; Clobbers:   BX, CX, DX
extern d32_load

; d32_get_func - Get RM-Callable Function Pointer
;
; Parameters: BX = library handle
;             DX = pointer to function name (null-terminated)
; Returns:    DX:AX = FAR pointer to callback
;             DX:AX = 0:0 on error
; Clobbers:   BX, CX
extern d32_get_func

; d32_unload - Unload a D32X Library
;
; Parameters: BX = library handle
; Returns:    AX = 0 success, -1 error
extern d32_unload

; d32_exit - Clean Up DOS32X
;
; Should be called before program exit.
;
; Parameters: None
; Returns:    AX = 0
extern d32_exit

; ============================================================================
; Error Codes (from d32_init)
; ============================================================================

D32_OK              equ 0   ; Success
D32_ERR_NO_DPMI     equ 1   ; No DPMI host found
D32_ERR_PM_FAIL     equ 2   ; Protected mode entry failed
D32_ERR_RUNTIME     equ 3   ; Failed to load RUNTIME.D32X

