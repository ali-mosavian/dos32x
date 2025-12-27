/*
 * DOS32X Minimal Loader
 *
 * This is a tiny loader (~4KB) that bootstraps the main runtime.
 * It is compiled to SREL format and can be loaded at any address.
 *
 * Features:
 * - Self-contained (no libc dependencies)
 * - Loads and relocates a D32X file (RUNTIME.D32X)
 * - Passes control to runtime's entry point
 *
 * The loader is called by dos32xlib.asm with:
 *   _start(heap_base, heap_size, file_base, file_size)
 *
 * Where file_base points to RUNTIME.D32X already loaded in memory.
 */

#include "../include/d32.h"

/* ========================================================================== */
/* Inline Helper Functions (no external dependencies)                          */
/* ========================================================================== */

static void *memcpy_inline(void *dest, const void *src, uint32_t n) {
    uint8_t *d = (uint8_t *)dest;
    const uint8_t *s = (const uint8_t *)src;
    while (n--) {
        *d++ = *s++;
    }
    return dest;
}

static void *memset_inline(void *s, int c, uint32_t n) {
    uint8_t *p = (uint8_t *)s;
    while (n--) {
        *p++ = (uint8_t)c;
    }
    return s;
}

/* Simple serial output for debugging (COM1 at 0x3F8) */
static inline uint8_t inb(uint16_t port) {
    uint8_t val;
    __asm__ volatile("inb %1, %0" : "=a"(val) : "dN"(port));
    return val;
}

static inline void outb(uint16_t port, uint8_t val) {
    __asm__ volatile("outb %0, %1" : : "a"(val), "dN"(port));
}

static void serial_putc(char c) {
    /* Wait for transmit buffer empty */
    while ((inb(0x3FD) & 0x20) == 0);
    outb(0x3F8, c);
}

static void serial_puts(const char *s) {
    while (*s) {
        serial_putc(*s++);
    }
}

static void serial_hex(uint32_t val) {
    static const char hex[] = "0123456789ABCDEF";
    for (int i = 7; i >= 0; i--) {
        serial_putc(hex[(val >> (i * 4)) & 0xF]);
    }
}

/* ========================================================================== */
/* Simple Heap Allocator (no static variables - SREL doesn't zero BSS)        */
/* ========================================================================== */

typedef struct {
    uint32_t ptr;
    uint32_t end;
} heap_state_t;

static void heap_init(heap_state_t *heap, uint32_t base, uint32_t size) {
    heap->ptr = base;
    heap->end = base + size;
}

static void *heap_alloc(heap_state_t *heap, uint32_t size) {
    /* Align to 16 bytes */
    size = (size + 15) & ~15;

    if (heap->ptr + size > heap->end) {
        return (void *)0;
    }

    void *p = (void *)heap->ptr;
    heap->ptr += size;
    return p;
}

/* ========================================================================== */
/* DOS32X Loader                                                               */
/* ========================================================================== */

/* Load and relocate a D32X file
 *
 * heap: heap state for allocation
 * file_base: pointer to D32X file in memory
 * code_base_out: receives the code section base address
 *
 * Returns: entry point address, or 0 on error
 */
static uint32_t load_d32x(heap_state_t *heap,
                         uint32_t file_base,
                         uint32_t *code_base_out,
                         uint32_t *data_base_out,
                         uint32_t *bss_base_out) {
    d32_header_t *hdr = (d32_header_t *)file_base;

    /* Validate magic */
    if (hdr->magic != D32_MAGIC) {
        serial_puts("LOADER: Bad magic\r\n");
        return 0;
    }

    /* Validate version */
    if (hdr->version != D32_VERSION) {
        serial_puts("LOADER: Bad version\r\n");
        return 0;
    }

    serial_puts("LOADER: D32X valid, code=");
    serial_hex(hdr->code_size);
    serial_puts(" data=");
    serial_hex(hdr->data_size);
    serial_puts(" bss=");
    serial_hex(hdr->bss_size);
    serial_puts("\r\n");

    /* Calculate sizes (aligned to 16 bytes) */
    uint32_t code_alloc = (hdr->code_size + 15) & ~15;
    uint32_t data_alloc = (hdr->data_size + 15) & ~15;
    uint32_t bss_alloc = (hdr->bss_size + 15) & ~15;
    uint32_t total = code_alloc + data_alloc + bss_alloc;

    /* Allocate memory */
    void *mem = heap_alloc(heap, total);
    if (!mem) {
        serial_puts("LOADER: Alloc failed\r\n");
        return 0;
    }

    uint32_t code_base = (uint32_t)mem;
    uint32_t data_base = code_base + code_alloc;
    uint32_t bss_base = data_base + data_alloc;

    serial_puts("LOADER: Code at ");
    serial_hex(code_base);
    serial_puts("\r\n");

    /* Copy code section */
    if (hdr->code_size > 0) {
        memcpy_inline((void *)code_base,
                      (void *)(file_base + hdr->code_offset),
                      hdr->code_size);
    }

    /* Copy data section */
    if (hdr->data_size > 0) {
        memcpy_inline((void *)data_base,
                      (void *)(file_base + hdr->data_offset),
                      hdr->data_size);
    }

    /* Zero BSS */
    if (hdr->bss_size > 0) {
        memset_inline((void *)bss_base, 0, hdr->bss_size);
    }

    /* Apply relocations */
    d32_reloc_t *relocs = (d32_reloc_t *)(file_base + hdr->reloc_offset);

    serial_puts("LOADER: Applying ");
    serial_hex(hdr->reloc_count);
    serial_puts(" relocs\r\n");

    for (uint16_t i = 0; i < hdr->reloc_count; i++) {
        d32_reloc_t *r = &relocs[i];

        /* Only handle ABS32 */
        if (r->type != D32_R_ABS32) continue;

        /* Calculate patch address */
        uint32_t *patch;
        if (r->section == D32_SECTION_CODE) {
            patch = (uint32_t *)(code_base + r->offset);
        } else if (r->section == D32_SECTION_DATA) {
            patch = (uint32_t *)(data_base + r->offset);
        } else {
            continue;
        }

        /* Determine base to add */
        uint32_t base;
        if (r->target == D32_SECTION_CODE) {
            base = code_base;
        } else if (r->target == D32_SECTION_DATA) {
            base = data_base;
        } else {
            base = bss_base;
        }

        /* Apply relocation */
        *patch += base;
    }

    /* Return outputs */
    *code_base_out = code_base;
    *data_base_out = data_base;
    *bss_base_out = bss_base;

    /* Calculate entry point */
    uint32_t entry = code_base + hdr->entry_point;

    serial_puts("LOADER: Entry at ");
    serial_hex(entry);
    serial_puts("\r\n");

    return entry;
}

/* ========================================================================== */
/* Entry Point                                                                 */
/* ========================================================================== */

/*
 * _start - Loader entry point
 *
 * Called by dos32xlib.asm after loading LOADER.SRL and RUNTIME.D32X
 *
 * Parameters:
 *   heap_base  - Start of available heap memory
 *   heap_size  - Size of heap in bytes
 *   file_base  - Linear address of RUNTIME.D32X file data
 *   file_size  - Size of RUNTIME.D32X file
 *
 * Returns:
 *   0 on success (after runtime exits)
 *   Non-zero on error
 */
__attribute__((section(".text._start")))
int _start(uint32_t heap_base, uint32_t heap_size,
           uint32_t file_base, uint32_t file_size) {
    (void)file_size;  /* Currently unused */

    /* Immediate test - print single char to verify we're running */
    serial_putc('!');
    serial_putc('L');
    serial_putc('D');
    serial_putc('R');
    serial_putc('!');
    serial_putc('\r');
    serial_putc('\n');
    
    serial_puts("\r\n=== DOS32X LOADER ===\r\n");
    serial_puts("Heap: ");
    serial_hex(heap_base);
    serial_puts(" size ");
    serial_hex(heap_size);
    serial_puts("\r\n");

    /* Initialize heap on stack - reserve first 64KB for runtime's use */
    heap_state_t heap;
    uint32_t loader_heap = heap_base;
    uint32_t loader_heap_size = 0x10000;  /* 64KB for loader */
    uint32_t runtime_heap = heap_base + loader_heap_size;
    uint32_t runtime_heap_size = heap_size - loader_heap_size;

    heap_init(&heap, loader_heap, loader_heap_size);

    /* Load RUNTIME.D32X */
    uint32_t code_base, data_base, bss_base;
    uint32_t entry = load_d32x(&heap, file_base, &code_base, &data_base, &bss_base);

    if (entry == 0) {
        serial_puts("LOADER: Failed to load runtime\r\n");
        return 1;
    }

    serial_puts("LOADER: Calling runtime...\r\n");

    /* Call runtime's _runtime_main(heap_base, heap_size, cmdline)
     * Note: runtime gets the remaining heap after loader's allocation
     * cmdline is NULL since we don't have command line in library mode */
    typedef int (*runtime_main_fn)(uint32_t, uint32_t, const char *);
    runtime_main_fn runtime_main = (runtime_main_fn)entry;

    int result = runtime_main(runtime_heap, runtime_heap_size, (const char *)0);

    serial_puts("LOADER: Runtime returned ");
    serial_hex(result);
    serial_puts("\r\n");

    /* Return code_base on success (for dos32xlib.asm to set runtime_base)
     * Return 0 on failure */
    if (result != 0) {
        return 0;  /* Runtime init failed */
    }
    
    serial_puts("LOADER: Returning code_base ");
    serial_hex(code_base);
    serial_puts("\r\n");
    
    return code_base;
}
