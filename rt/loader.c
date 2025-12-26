/*
 * D32 Loader
 *
 * Loads and relocates D32 binaries at runtime.
 * This code runs in 32-bit protected mode under DPMI.
 *
 * Note: This file is compiled with -ffreestanding and cannot use
 * standard library functions. All required functions are provided
 * by the micro libc or implemented inline.
 */

#include "../include/d32.h"

/* Forward declarations of libc functions we'll use */
extern void *memcpy(void *dest, const void *src, unsigned int n);
extern void *memset(void *s, int c, unsigned int n);

/* External assembly functions */
extern void dos_print(const char *str);
extern void *pm_alloc(unsigned int size);

/* ========================================================================== */
/* Loader State */
/* ========================================================================== */

/* Loaded D32 information */
static struct {
    uint32_t file_base;         /* Linear address of loaded D32 file */
    uint32_t code_base;         /* Linear address of code in memory */
    uint32_t data_base;         /* Linear address of data in memory */
    uint32_t bss_base;          /* Linear address of BSS */
    uint32_t entry_point;       /* Entry point address */
    int loaded;                 /* Non-zero if loaded successfully */
} d32_state;

/* ========================================================================== */
/* Helper Functions */
/* ========================================================================== */

static void print_hex(uint32_t value) {
    static const char hex[] = "0123456789ABCDEF";
    char buf[12];
    buf[0] = '0';
    buf[1] = 'x';
    for (int i = 0; i < 8; i++) {
        buf[2 + i] = hex[(value >> (28 - i * 4)) & 0xF];
    }
    buf[10] = 0;
    dos_print(buf);
}

static void print_dec(uint32_t value) {
    char buf[12];
    char *p = buf + 11;
    *p = 0;
    if (value == 0) {
        *--p = '0';
    } else {
        while (value) {
            *--p = '0' + (value % 10);
            value /= 10;
        }
    }
    dos_print(p);
}

/* ========================================================================== */
/* D32 Loading */
/* ========================================================================== */

/*
 * Load a D32 file into memory.
 *
 * The file is already loaded into DOS memory by the real mode stub.
 * We just need to:
 * 1. Validate the header
 * 2. Allocate memory for code, data, and BSS
 * 3. Copy sections to allocated memory
 *
 * Returns 0 on success, non-zero on error.
 */
int d32_load(uint32_t file_base) {
    d32_header_t *hdr = (d32_header_t *)file_base;

    dos_print("D32 Loader: Loading from ");
    print_hex(file_base);
    dos_print("\r\n");

    /* Validate magic */
    if (hdr->magic != D32_MAGIC) {
        dos_print("D32 Loader: Invalid magic number\r\n");
        return 1;
    }

    /* Validate version */
    if (hdr->version != D32_VERSION) {
        dos_print("D32 Loader: Unsupported version\r\n");
        return 1;
    }

    dos_print("D32 Loader: Header validated\r\n");
    dos_print("  Code size: ");
    print_dec(hdr->code_size);
    dos_print(" bytes\r\n");
    dos_print("  Data size: ");
    print_dec(hdr->data_size);
    dos_print(" bytes\r\n");
    dos_print("  BSS size:  ");
    print_dec(hdr->bss_size);
    dos_print(" bytes\r\n");

    /* Save file base */
    d32_state.file_base = file_base;

    /* Calculate total memory needed */
    uint32_t total_size = hdr->code_size + hdr->data_size + hdr->bss_size;

    /* Align each section to 16 bytes */
    uint32_t code_alloc = (hdr->code_size + 15) & ~15;
    uint32_t data_alloc = (hdr->data_size + 15) & ~15;
    uint32_t bss_alloc = (hdr->bss_size + 15) & ~15;

    total_size = code_alloc + data_alloc + bss_alloc;

    /* Allocate memory */
    void *mem = pm_alloc(total_size);
    if (!mem) {
        dos_print("D32 Loader: Failed to allocate memory\r\n");
        return 1;
    }

    dos_print("D32 Loader: Allocated ");
    print_dec(total_size);
    dos_print(" bytes at ");
    print_hex((uint32_t)mem);
    dos_print("\r\n");

    /* Set up section bases */
    d32_state.code_base = (uint32_t)mem;
    d32_state.data_base = d32_state.code_base + code_alloc;
    d32_state.bss_base = d32_state.data_base + data_alloc;

    /* Copy code section */
    if (hdr->code_size > 0) {
        memcpy((void *)d32_state.code_base,
               (void *)(file_base + hdr->code_offset),
               hdr->code_size);
    }

    /* Copy data section */
    if (hdr->data_size > 0) {
        memcpy((void *)d32_state.data_base,
               (void *)(file_base + hdr->data_offset),
               hdr->data_size);
    }

    /* Zero BSS */
    if (hdr->bss_size > 0) {
        memset((void *)d32_state.bss_base, 0, hdr->bss_size);
    }

    /* Save entry point */
    d32_state.entry_point = d32_state.code_base + hdr->entry_point;

    d32_state.loaded = 1;

    dos_print("D32 Loader: Sections loaded\r\n");
    dos_print("  Code at ");
    print_hex(d32_state.code_base);
    dos_print("\r\n");
    dos_print("  Data at ");
    print_hex(d32_state.data_base);
    dos_print("\r\n");
    dos_print("  BSS at  ");
    print_hex(d32_state.bss_base);
    dos_print("\r\n");
    dos_print("  Entry:  ");
    print_hex(d32_state.entry_point);
    dos_print("\r\n");

    return 0;
}

/* ========================================================================== */
/* Relocation */
/* ========================================================================== */

/*
 * Apply relocations to the loaded code.
 *
 * For each relocation:
 * - Read the current value at the relocation offset
 * - Add the appropriate base address
 * - Write back the fixed value
 *
 * Returns 0 on success, non-zero on error.
 */
int d32_relocate(void) {
    if (!d32_state.loaded) {
        dos_print("D32 Loader: No file loaded\r\n");
        return 1;
    }

    d32_header_t *hdr = (d32_header_t *)d32_state.file_base;

    dos_print("D32 Loader: Applying ");
    print_dec(hdr->reloc_count);
    dos_print(" relocations\r\n");

    /* Process each relocation */
    d32_reloc_t *relocs = (d32_reloc_t *)(d32_state.file_base + hdr->reloc_offset);

    for (uint16_t i = 0; i < hdr->reloc_count; i++) {
        d32_reloc_t *r = &relocs[i];

        /* Determine base address for this relocation */
        uint32_t *patch_addr;
        uint32_t base;

        if (r->section == D32_SECTION_CODE) {
            patch_addr = (uint32_t *)(d32_state.code_base + r->offset);
        } else if (r->section == D32_SECTION_DATA) {
            patch_addr = (uint32_t *)(d32_state.data_base + r->offset);
        } else {
            dos_print("D32 Loader: Invalid relocation section\r\n");
            continue;
        }

        if (r->type == D32_R_ABS32) {
            /*
             * Absolute relocation:
             * The value at patch_addr is an offset from the start of code.
             * We need to add the code base to make it an absolute address.
             *
             * Note: The original value might reference code or data.
             * For simplicity, we assume all absolute refs are to code base.
             * A more complete implementation would track which section
             * each symbol is in.
             */
            uint32_t old_value = *patch_addr;
            uint32_t new_value = old_value + d32_state.code_base;
            *patch_addr = new_value;

            /* Debug output for first few relocations */
            if (i < 3) {
                dos_print("  Reloc ");
                print_dec(i);
                dos_print(": ");
                print_hex(old_value);
                dos_print(" -> ");
                print_hex(new_value);
                dos_print("\r\n");
            }
        }
        /* D32_R_REL32: PC-relative relocations don't need fixup */
    }

    dos_print("D32 Loader: Relocations complete\r\n");
    return 0;
}

/* ========================================================================== */
/* Entry Point Access */
/* ========================================================================== */

/*
 * Get the entry point address.
 * Returns 0 if no file is loaded.
 */
uint32_t d32_get_entry(void) {
    if (!d32_state.loaded) {
        return 0;
    }
    return d32_state.entry_point;
}

/* ========================================================================== */
/* Symbol Lookup */
/* ========================================================================== */

/*
 * Find an exported symbol by name.
 * Returns the symbol's address, or 0 if not found.
 */
uint32_t d32_find_symbol(const char *name) {
    if (!d32_state.loaded) {
        return 0;
    }

    d32_header_t *hdr = (d32_header_t *)d32_state.file_base;

    /* Walk the export table */
    uint8_t *ptr = (uint8_t *)(d32_state.file_base + hdr->export_offset);

    for (uint16_t i = 0; i < hdr->export_count; i++) {
        d32_export_t *exp = (d32_export_t *)ptr;
        const char *exp_name = (const char *)(ptr + 8);  /* After offset and namelen */

        /* Compare names */
        const char *a = name;
        const char *b = exp_name;
        while (*a && *a == *b) {
            a++;
            b++;
        }

        if (*a == 0 && *b == 0) {
            /* Found it */
            return d32_state.code_base + exp->offset;
        }

        /* Move to next export */
        ptr += 8 + exp->namelen;
    }

    return 0;  /* Not found */
}

