; VDUMP.COM - Dump video buffer (0xB8000) to SCREEN.TXT
; Converts to readable text (strips attributes)

[BITS 16]
[ORG 0x100]

start:
    ; Create/open file for writing
    mov ah, 0x3C            ; Create file
    xor cx, cx              ; Normal attributes
    mov dx, filename
    int 0x21
    jc error
    mov [handle], ax
    
    ; Set up video segment
    mov ax, 0xB800
    mov ds, ax
    xor si, si              ; DS:SI = B800:0000
    
    mov cx, 25              ; 25 rows
.row_loop:
    push cx
    
    ; Read 80 characters from video memory
    mov cx, 80
    mov di, buffer
.col_loop:
    lodsb                   ; Get character
    stosb                   ; Store in buffer
    lodsb                   ; Skip attribute byte
    loop .col_loop
    
    ; Add CR+LF
    mov byte [di], 13
    inc di
    mov byte [di], 10
    inc di
    
    ; Write buffer to file
    push ds
    push cs
    pop ds
    mov ah, 0x40            ; Write to file
    mov bx, [handle]
    mov cx, 82              ; 80 chars + CR + LF
    mov dx, buffer
    int 0x21
    pop ds
    
    pop cx
    loop .row_loop
    
    ; Close file
    push cs
    pop ds
    mov ah, 0x3E
    mov bx, [handle]
    int 0x21
    
    ; Exit
    mov ax, 0x4C00
    int 0x21
    
error:
    mov ax, 0x4C01
    int 0x21

section .data
filename: db "SCREEN.TXT", 0
handle:   dw 0
buffer:   times 84 db 0

