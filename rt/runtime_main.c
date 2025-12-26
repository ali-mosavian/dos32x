/*
 * D32 Runtime Main Entry Point
 *
 * This is the entry point for the C runtime, called by rmstub.asm after
 * loading RUNTIME.D32 into extended memory and applying relocations.
 *
 * The runtime provides:
 * - D32 loader with full relocation support
 * - malloc/free memory management
 * - printf and basic I/O
 * - DOS syscall wrappers
 */

#include <stdint.h>
#include "../include/d32.h"

/* Forward declarations - implemented in other modules */

/* DOS syscalls (rt/dossys.c) */
extern int dos_open(const char *path, int mode);
extern int dos_read(int handle, void *buf, int count);
extern int dos_write(int handle, const void *buf, int count);
extern int dos_close(int handle);
extern int dos_seek(int handle, int offset, int whence);
extern void dos_exit(int code);
extern void dos_putchar(char c);
extern void dos_puts(const char *s);
extern void dos_init_xfer(uint32_t linear, uint16_t segment);

/* Memory management (libc/malloc.c) */
extern void malloc_init(void *base, uint32_t size);
extern void *malloc(uint32_t size);
extern void free(void *ptr);

/* String functions (libc/string.c) */
extern void *memcpy(void *dest, const void *src, uint32_t n);
extern void *memset(void *s, int c, uint32_t n);
extern int strcmp(const char *s1, const char *s2);
extern int strncmp(const char *s1, const char *s2, uint32_t n);
extern char *strcpy(char *dest, const char *src);
extern uint32_t strlen(const char *s);

/* I/O functions (libc/stdio.c) */
extern int printf(const char *fmt, ...);
extern int puts(const char *s);

/* ========================================================================== */
/* D32 Loader State */
/* ========================================================================== */

static struct {
    uint32_t file_base;         /* Address of loaded D32 file */
    uint32_t code_base;         /* Runtime address of code */
    uint32_t data_base;         /* Runtime address of data */
    uint32_t bss_base;          /* Runtime address of BSS */
    uint32_t entry_point;       /* Entry point address */
    uint32_t loaded;            /* Non-zero if loaded */
} d32;

/* ========================================================================== */
/* Helper Functions */
/* ========================================================================== */

static void print_hex(uint32_t val) {
    char buf[11];
    buf[0] = '0';
    buf[1] = 'x';
    for (int i = 0; i < 8; i++) {
        int d = (val >> (28 - i * 4)) & 0xF;
        buf[2 + i] = (d < 10) ? ('0' + d) : ('A' + d - 10);
    }
    buf[10] = 0;
    dos_puts(buf);
}

static void print_dec(uint32_t val) {
    char buf[12];
    char *p = buf + 11;
    *p = 0;
    if (val == 0) {
        *--p = '0';
    } else {
        while (val) {
            *--p = '0' + (val % 10);
            val /= 10;
        }
    }
    dos_puts(p);
}

/* Parse command line to extract filename
 * The cmdline is a direct pointer to the filename (null-terminated string)
 * Returns pointer to filename or NULL if none
 */
static const char *parse_cmdline(const char *cmdline) {
    /* Skip leading spaces */
    while (*cmdline == ' ') {
        cmdline++;
    }
    
    if (*cmdline == '\r' || *cmdline == 0) {
        return (void*)0;
    }
    
    return cmdline;
}

/* ========================================================================== */
/* D32 Loading */
/* ========================================================================== */

static int d32_load_file(const char *filename, void *heap) {
    dos_puts("Loading: ");
    dos_puts(filename);
    dos_puts("\r\n");
    
    /* Open file */
    int handle = dos_open(filename, 0);
    if (handle < 0) {
        dos_puts("Error: Cannot open file\r\n");
        return -1;
    }
    
    /* Get file size by seeking to end */
    int size = dos_seek(handle, 0, 2);  /* SEEK_END */
    if (size < 0) {
        dos_close(handle);
        dos_puts("Error: Cannot get file size\r\n");
        return -1;
    }
    dos_seek(handle, 0, 0);  /* SEEK_SET - back to start */
    
    dos_puts("  Size: ");
    print_dec(size);
    dos_puts(" bytes\r\n");
    
    /* Read file into heap */
    d32.file_base = (uint32_t)heap;
    int bytes_read = dos_read(handle, heap, size);
    dos_close(handle);
    
    if (bytes_read != size) {
        dos_puts("Error: Read failed\r\n");
        return -1;
    }
    
    /* Validate header */
    d32_header_t *hdr = (d32_header_t *)d32.file_base;
    if (hdr->magic != D32_MAGIC) {
        dos_puts("Error: Invalid D32 magic\r\n");
        return -1;
    }
    
    if (hdr->version != D32_VERSION) {
        dos_puts("Error: Unsupported D32 version\r\n");
        return -1;
    }
    
    dos_puts("  Code: ");
    print_dec(hdr->code_size);
    dos_puts(" bytes\r\n  Data: ");
    print_dec(hdr->data_size);
    dos_puts(" bytes\r\n  BSS:  ");
    print_dec(hdr->bss_size);
    dos_puts(" bytes\r\n");
    
    /* Calculate total size needed and allocate */
    uint32_t code_alloc = (hdr->code_size + 15) & ~15;
    uint32_t data_alloc = (hdr->data_size + 15) & ~15;
    uint32_t bss_alloc = (hdr->bss_size + 15) & ~15;
    uint32_t total = code_alloc + data_alloc + bss_alloc;
    
    void *mem = malloc(total);
    if (!mem) {
        dos_puts("Error: Out of memory\r\n");
        return -1;
    }
    
    dos_puts("  Allocated at ");
    print_hex((uint32_t)mem);
    dos_puts("\r\n");
    
    /* Set up section addresses */
    d32.code_base = (uint32_t)mem;
    d32.data_base = d32.code_base + code_alloc;
    d32.bss_base = d32.data_base + data_alloc;
    
    /* Copy code section */
    if (hdr->code_size > 0) {
        memcpy((void *)d32.code_base,
               (void *)(d32.file_base + hdr->code_offset),
               hdr->code_size);
    }
    
    /* Copy data section */
    if (hdr->data_size > 0) {
        memcpy((void *)d32.data_base,
               (void *)(d32.file_base + hdr->data_offset),
               hdr->data_size);
    }
    
    /* Zero BSS */
    if (hdr->bss_size > 0) {
        memset((void *)d32.bss_base, 0, hdr->bss_size);
    }
    
    /* Calculate entry point */
    d32.entry_point = d32.code_base + hdr->entry_point;
    d32.loaded = 1;
    
    return 0;
}

/* Runtime code base - set during initialization */
static uint32_t runtime_code_base = 0;

/* Export table entry - name and code offset */
typedef struct {
    const char *name;
    void *func;  /* Function pointer - valid after relocation */
} runtime_export_t;

/* Export table - these function pointers become valid after the runtime's
 * own relocations are applied by rmstub.asm */
static runtime_export_t runtime_exports[] = {
    { "printf", (void *)printf },
    { "puts", (void *)puts },
    { "malloc", (void *)malloc },
    { "free", (void *)free },
    { "memset", (void *)memset },
    { "memcpy", (void *)memcpy },
    { "strlen", (void *)strlen },
    { "strcmp", (void *)strcmp },
    { "strncmp", (void *)strncmp },
    { "strcpy", (void *)strcpy },
    { 0, 0 }
};

/* Look up a runtime export by name */
static uint32_t find_runtime_export(const char *name) {
    /* The function pointers in runtime_exports have been relocated by
     * rmstub.asm when it loaded RUNTIME.D32, so they contain the correct
     * absolute addresses in memory. */
    for (int i = 0; runtime_exports[i].name != 0; i++) {
        if (strcmp(name, runtime_exports[i].name) == 0) {
            return (uint32_t)runtime_exports[i].func;
        }
    }
    return 0;
}

static int d32_relocate(void) {
    if (!d32.loaded) {
        return -1;
    }
    
    d32_header_t *hdr = (d32_header_t *)d32.file_base;
    d32_reloc_t *relocs = (d32_reloc_t *)(d32.file_base + hdr->reloc_offset);
    
    dos_puts("  Applying ");
    print_dec(hdr->reloc_count);
    dos_puts(" relocations\r\n");
    
    for (uint16_t i = 0; i < hdr->reloc_count; i++) {
        d32_reloc_t *r = &relocs[i];
        
        /* Only handle ABS32 relocations */
        if (r->type != D32_R_ABS32) {
            continue;
        }
        
        /* Calculate patch address based on section field */
        uint32_t *patch;
        if (r->section == D32_SECTION_CODE) {
            patch = (uint32_t *)(d32.code_base + r->offset);
        } else if (r->section == D32_SECTION_DATA) {
            patch = (uint32_t *)(d32.data_base + r->offset);
        } else {
            continue;
        }
        
        /* Determine base address based on target section */
        uint32_t base;
        if (r->target == D32_SECTION_CODE) {
            base = d32.code_base;
        } else if (r->target == D32_SECTION_DATA) {
            base = d32.data_base;
        } else {
            /* BSS (target == 2) */
            base = d32.bss_base;
        }
        
        /* Add base to make absolute address */
        *patch += base;
    }
    
    return 0;
}

/* Resolve imports from the runtime */
static int d32_resolve_imports(void) {
    if (!d32.loaded) {
        return -1;
    }
    
    d32_header_t *hdr = (d32_header_t *)d32.file_base;
    
    /* Check if there are imports */
    if (hdr->import_count == 0) {
        return 0;  /* No imports to resolve */
    }
    
    dos_puts("  Resolving ");
    print_dec(hdr->import_count);
    dos_puts(" imports\r\n");
    
    /* Parse import table */
    uint8_t *import_ptr = (uint8_t *)(d32.file_base + hdr->import_offset);
    
    for (uint16_t i = 0; i < hdr->import_count; i++) {
        /* Read name length and name */
        uint32_t namelen = *(uint32_t *)import_ptr;
        import_ptr += 4;
        const char *name = (const char *)import_ptr;
        import_ptr += namelen;
        
        /* Read relocation count */
        uint16_t nrelocs = *(uint16_t *)import_ptr;
        import_ptr += 2;
        
        /* Look up the symbol in runtime exports */
        uint32_t target_addr = find_runtime_export(name);
        if (target_addr == 0) {
            dos_puts("    Unresolved: ");
            dos_puts(name);
            dos_puts("\r\n");
            import_ptr += nrelocs * 4;  /* Skip reloc offsets */
            continue;
        }
        
        dos_puts("    ");
        dos_puts(name);
        dos_puts(" -> ");
        print_hex(target_addr);
        dos_puts("\r\n");
        
        /* Patch all relocation sites */
        for (uint16_t j = 0; j < nrelocs; j++) {
            uint32_t offset = *(uint32_t *)import_ptr;
            import_ptr += 4;
            
            /* This is a PC-relative relocation (E8 call instruction) */
            /* The value to store is: target - (patch_addr + 4) */
            uint32_t *patch = (uint32_t *)(d32.code_base + offset);
            uint32_t patch_addr = d32.code_base + offset;
            
            /* Calculate PC-relative offset */
            int32_t rel_offset = (int32_t)(target_addr - (patch_addr + 4));
            *patch = (uint32_t)rel_offset;
        }
    }
    
    return 0;
}

/* ========================================================================== */
/* Runtime Entry Point
 * 
 * Called by rmstub.asm after loading RUNTIME.D32:
 *   _runtime_main(heap_base, heap_size, cmdline)
 * ========================================================================== */

/* External: allocate DOS memory */
extern int _dos_alloc(uint32_t paragraphs);

void _runtime_main(uint32_t heap_base, uint32_t heap_size, const char *cmdline) {
    /* Initialize memory allocator */
    malloc_init((void *)heap_base, heap_size);
    
    /* Allocate DOS transfer buffer (4KB = 256 paragraphs) */
    int xfer_result = _dos_alloc(256);
    if (xfer_result != -1) {
        uint16_t segment = xfer_result & 0xFFFF;
        uint32_t linear = (uint32_t)segment << 4;
        dos_init_xfer(linear, segment);
    }
    
    dos_puts("D32 Runtime v1.0\r\n");
    dos_puts("Heap: ");
    print_hex(heap_base);
    dos_puts(" (");
    print_dec(heap_size / 1024);
    dos_puts(" KB)\r\n");
    
    /* Parse command line for D32 filename */
    const char *filename = parse_cmdline(cmdline);
    if (!filename) {
        dos_puts("Usage: d32load <file.d32>\r\n");
        dos_exit(1);
        return;
    }
    
    /* Allocate buffer for D32 file (use first part of heap) */
    void *file_buffer = malloc(65536);  /* 64KB for file loading */
    if (!file_buffer) {
        dos_puts("Error: Cannot allocate file buffer\r\n");
        dos_exit(1);
        return;
    }
    
    /* Load D32 file */
    if (d32_load_file(filename, file_buffer) != 0) {
        dos_exit(1);
        return;
    }
    
    /* Apply relocations */
    if (d32_relocate() != 0) {
        dos_puts("Error: Relocation failed\r\n");
        dos_exit(1);
        return;
    }
    
    /* Resolve imports from runtime */
    if (d32_resolve_imports() != 0) {
        dos_puts("Error: Import resolution failed\r\n");
        dos_exit(1);
        return;
    }
    
    dos_puts("Entry: ");
    print_hex(d32.entry_point);
    dos_puts("\r\n\r\n");
    
    /* Call user program entry point */
    typedef int (*entry_fn)(void);
    entry_fn entry = (entry_fn)d32.entry_point;
    
    int result = entry();
    
    dos_puts("\r\nProgram returned: ");
    print_dec(result);
    dos_puts("\r\n");
    
    dos_exit(result);
}

