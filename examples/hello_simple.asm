; hello_simple.asm - Simplest possible COM file
[BITS 16]
[ORG 0x100]

    mov dx, msg
    mov ah, 9
    int 0x21
    mov ax, 0x4C00
    int 0x21

msg: db "Hello from simple COM!", 13, 10, '$'

