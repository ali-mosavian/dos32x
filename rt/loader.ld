/*
 * Linker script for LOADER.SRL
 *
 * Links at address 0 - the loader is position-independent
 * and gets relocated at runtime by dos32xlib.asm.
 *
 * All sections are merged into one contiguous block.
 * _start must be at offset 0.
 */

OUTPUT_FORMAT("elf32-i386")
OUTPUT_ARCH(i386)
ENTRY(_start)

SECTIONS
{
    /* Start at address 0 - will be relocated */
    . = 0;

    /* Code section - _start must be first */
    .text : {
        *(.text._start)
        *(.text)
        *(.text.*)
    }

    /* Read-only data merged with code */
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

    /* BSS - zero initialized
     * Note: For SREL, BSS is included in the file and must be
     * zeroed by the SREL loader (dos32xlib.asm) */
    .bss : {
        __bss_start = .;
        *(.bss)
        *(.bss.*)
        *(COMMON)
        __bss_end = .;
    }

    _end = .;

    /* Discard unwanted sections */
    /DISCARD/ : {
        *(.note*)
        *(.comment*)
        *(.eh_frame*)
    }
}

