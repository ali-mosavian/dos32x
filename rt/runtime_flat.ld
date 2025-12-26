/*
 * Linker script for RUNTIME.BIN - Fixed address flat binary
 *
 * This produces a flat binary that loads at address 0x400000.
 * No relocations are needed because all addresses are absolute.
 *
 * Memory Layout:
 *   0x400000 - Entry point (_start)
 *   0x400000 - .text section (code)
 *   followed by .rodata (read-only data)
 *   followed by .data (initialized data)
 *   followed by .bss (uninitialized data, zeroed)
 */

OUTPUT_FORMAT("elf32-i386")
OUTPUT_ARCH(i386)

/* Fixed load address */
RUNTIME_BASE = 0x400000;

SECTIONS
{
    /* Start at fixed address */
    . = RUNTIME_BASE;
    
    /* Code section - entry point must be first */
    .text : {
        /* _start must be at the very beginning */
        *(.text._start)
        *(.text.startup)
        *(.text)
        *(.text.*)
    }
    
    /* Read-only data */
    .rodata : {
        *(.rodata)
        *(.rodata.*)
        *(.rodata.str1.1)
        *(.rodata.str1.4)
    }
    
    /* Initialized data */
    .data : {
        *(.data)
        *(.data.*)
    }
    
    /* Uninitialized data (BSS) */
    .bss : {
        __bss_start = .;
        *(.bss)
        *(.bss.*)
        *(COMMON)
        __bss_end = .;
    }
    
    /* End of binary */
    _end = .;
    
    /* Discard unwanted sections */
    /DISCARD/ : {
        *(.note*)
        *(.comment*)
        *(.eh_frame*)
        *(.rel.*)
        *(.rela.*)
    }
}

/* Entry point */
ENTRY(_start)

