/*
 * DOS32X Runtime - Flat Binary Version
 *
 * This is loaded at a fixed address (0x400000) by the bootstrap.
 * No relocations are needed because all addresses are absolute.
 *
 * The runtime provides:
 * - rt_init: Initialize heap and runtime state
 * - rt_load_library: Load D32X libraries (with relocation support)
 * - rt_get_export: Get address of exported function
 * - rt_alloc_callback: Allocate DPMI callback for function
 */

#include <stdint.h>
#include "../include/d32.h"

/* ========================================================================== */
/* Fixed Address Runtime Entry Point
 *
 * _start is placed at the very beginning of the binary (offset 0).
 * The bootstrap loads RUNTIME.BIN at 0x400000 and jumps here.
 *
 * Parameters (on stack, 32-bit cdecl):
 *   heap_base - Linear address of heap memory
 *   heap_size - Size of heap in bytes
 *
 * Returns:
 *   EAX = 0 on success, non-zero on error
 * ========================================================================== */

/* Forward declarations for functions used in _start */
extern void malloc_init(void *base, uint32_t size);
extern int _dos_alloc(uint32_t paragraphs);
extern void dos_init_xfer(uint32_t linear, uint16_t segment);
extern void dos_puts(const char *s);
extern void *memset(void *s, int c, uint32_t n);

/* Forward declarations for rt_* API */
uint32_t rt_load_library(const char *filename);
uint32_t rt_get_export_count(uint32_t handle);
uint64_t rt_get_export(uint32_t handle, const char *name);
uint32_t rt_alloc_callback(uint32_t func_addr, uint32_t arg_count);

/* Forward declarations for helper functions used in _start */
static void print_hex(uint32_t val);
static void print_dec(uint32_t val);

/* Library table - declared early for _start */
#define MAX_LIBRARIES 16
typedef struct {
    uint32_t loaded;
    uint32_t file_base;
    uint32_t code_base;
    uint32_t data_base;
    uint32_t bss_base;
    uint16_t export_count;
    uint32_t export_offset;
} d32_library_t;
static d32_library_t libraries[MAX_LIBRARIES];

__attribute__((section(".text._start")))
int _start(uint32_t heap_base, uint32_t heap_size) {
    /* Initialize heap */
    malloc_init((void *)heap_base, heap_size);
    
    /* Allocate DOS transfer buffer */
    int xfer_result = _dos_alloc(256);  /* 4KB */
    if (xfer_result != -1) {
        uint16_t segment = xfer_result & 0xFFFF;
        uint32_t linear = (uint32_t)segment << 4;
        dos_init_xfer(linear, segment);
    }
    
    /* Clear library table */
    memset(libraries, 0, sizeof(libraries));
    
    dos_puts("DOS32X Runtime v2.0 (Flat Binary)\r\n");
    dos_puts("Base: 0x400000\r\n");
    dos_puts("Heap: ");
    print_hex(heap_base);
    dos_puts(" (");
    print_dec(heap_size / 1024);
    dos_puts(" KB)\r\n");
    dos_puts("Runtime ready.\r\n");
    
    return 0;  /* Success */
}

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
/* DOS32X Loader State (for program mode)                                     */
/* ========================================================================== */

static struct {
    uint32_t file_base;         /* Address of loaded D32X file */
    uint32_t code_base;         /* Runtime address of code */
    uint32_t data_base;         /* Runtime address of data */
    uint32_t bss_base;          /* Runtime address of BSS */
    uint32_t entry_point;       /* Entry point address */
    uint32_t loaded;            /* Non-zero if loaded */
} d32;

/* TSR mode flag */
static int tsr_mode_active = 0;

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
/* D32X Loading */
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
        dos_puts("Error: Invalid D32X magic\r\n");
        return -1;
    }
    
    if (hdr->version != D32_VERSION) {
        dos_puts("Error: Unsupported D32X version\r\n");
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
     * rmstub.asm when it loaded RUNTIME.D32X, so they contain the correct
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
/* Library Manager Functions (for TSR/bridge mode)
 * ========================================================================== */

/*
 * d32_load_library - Load a D32X library (without calling _main)
 *
 * @param filename  Path to D32X file
 * @return          Handle (1-based) on success, 0 on error
 */
uint32_t d32_load_library(const char *filename) {
    /* Find free slot */
    int slot = -1;
    for (int i = 0; i < MAX_LIBRARIES; i++) {
        if (!libraries[i].loaded) {
            slot = i;
            break;
        }
    }
    if (slot < 0) {
        dos_puts("Error: No free library slots\r\n");
        return 0;
    }
    
    d32_library_t *lib = &libraries[slot];
    
    dos_puts("Loading library: ");
    dos_puts(filename);
    dos_puts("\r\n");
    
    /* Open file */
    int handle = dos_open(filename, 0);
    if (handle < 0) {
        dos_puts("Error: Cannot open file\r\n");
        return 0;
    }
    
    /* Get file size */
    int size = dos_seek(handle, 0, 2);
    if (size < 0) {
        dos_close(handle);
        return 0;
    }
    dos_seek(handle, 0, 0);
    
    /* Allocate memory for file */
    void *file_buf = malloc(size);
    if (!file_buf) {
        dos_close(handle);
        dos_puts("Error: Out of memory\r\n");
        return 0;
    }
    
    /* Read file */
    int bytes_read = dos_read(handle, file_buf, size);
    dos_close(handle);
    
    if (bytes_read != size) {
        free(file_buf);
        return 0;
    }
    
    lib->file_base = (uint32_t)file_buf;
    
    /* Validate header */
    d32_header_t *hdr = (d32_header_t *)lib->file_base;
    if (hdr->magic != D32_MAGIC || hdr->version != D32_VERSION) {
        free(file_buf);
        dos_puts("Error: Invalid D32X file\r\n");
        return 0;
    }
    
    /* Calculate section sizes */
    uint32_t code_alloc = (hdr->code_size + 15) & ~15;
    uint32_t data_alloc = (hdr->data_size + 15) & ~15;
    uint32_t bss_alloc = (hdr->bss_size + 15) & ~15;
    uint32_t total = code_alloc + data_alloc + bss_alloc;
    
    /* Allocate section memory */
    void *mem = malloc(total);
    if (!mem) {
        free(file_buf);
        dos_puts("Error: Out of memory\r\n");
        return 0;
    }
    
    /* Set up section addresses */
    lib->code_base = (uint32_t)mem;
    lib->data_base = lib->code_base + code_alloc;
    lib->bss_base = lib->data_base + data_alloc;
    
    /* Copy sections */
    if (hdr->code_size > 0) {
        memcpy((void *)lib->code_base,
               (void *)(lib->file_base + hdr->code_offset),
               hdr->code_size);
    }
    if (hdr->data_size > 0) {
        memcpy((void *)lib->data_base,
               (void *)(lib->file_base + hdr->data_offset),
               hdr->data_size);
    }
    if (hdr->bss_size > 0) {
        memset((void *)lib->bss_base, 0, hdr->bss_size);
    }
    
    /* Apply relocations */
    d32_reloc_t *relocs = (d32_reloc_t *)(lib->file_base + hdr->reloc_offset);
    for (uint16_t i = 0; i < hdr->reloc_count; i++) {
        d32_reloc_t *r = &relocs[i];
        if (r->type != D32_R_ABS32) continue;
        
        uint32_t *patch;
        if (r->section == D32_SECTION_CODE) {
            patch = (uint32_t *)(lib->code_base + r->offset);
        } else if (r->section == D32_SECTION_DATA) {
            patch = (uint32_t *)(lib->data_base + r->offset);
        } else {
            continue;
        }
        
        uint32_t base;
        if (r->target == D32_SECTION_CODE) {
            base = lib->code_base;
        } else if (r->target == D32_SECTION_DATA) {
            base = lib->data_base;
        } else {
            base = lib->bss_base;
        }
        
        *patch += base;
    }
    
    /* Resolve imports from runtime */
    if (hdr->import_count > 0) {
        uint8_t *import_ptr = (uint8_t *)(lib->file_base + hdr->import_offset);
        
        for (uint16_t i = 0; i < hdr->import_count; i++) {
            uint32_t namelen = *(uint32_t *)import_ptr;
            import_ptr += 4;
            const char *name = (const char *)import_ptr;
            import_ptr += namelen;
            
            uint16_t nrelocs = *(uint16_t *)import_ptr;
            import_ptr += 2;
            
            uint32_t target_addr = find_runtime_export(name);
            if (target_addr == 0) {
                import_ptr += nrelocs * 4;
                continue;
            }
            
            for (uint16_t j = 0; j < nrelocs; j++) {
                uint32_t offset = *(uint32_t *)import_ptr;
                import_ptr += 4;
                
                uint32_t *patch = (uint32_t *)(lib->code_base + offset);
                uint32_t patch_addr = lib->code_base + offset;
                int32_t rel_offset = (int32_t)(target_addr - (patch_addr + 4));
                *patch = (uint32_t)rel_offset;
            }
        }
    }
    
    /* Save export info */
    lib->export_count = hdr->export_count;
    lib->export_offset = hdr->export_offset;
    lib->loaded = 1;
    
    dos_puts("  Loaded at ");
    print_hex(lib->code_base);
    dos_puts(", ");
    print_dec(lib->export_count);
    dos_puts(" exports\r\n");
    
    return slot + 1;  /* Return 1-based handle */
}

/*
 * d32_unload_library - Unload a D32X library
 *
 * @param handle  Library handle (1-based)
 * @return        0 on success, -1 on error
 */
int d32_unload_library(uint32_t handle) {
    if (handle == 0 || handle > MAX_LIBRARIES) {
        return -1;
    }
    
    d32_library_t *lib = &libraries[handle - 1];
    if (!lib->loaded) {
        return -1;
    }
    
    /* Free allocated memory */
    if (lib->code_base) {
        free((void *)lib->code_base);
    }
    if (lib->file_base) {
        free((void *)lib->file_base);
    }
    
    /* Clear slot */
    memset(lib, 0, sizeof(*lib));
    
    dos_puts("Library unloaded\r\n");
    return 0;
}

/* d32_get_export removed - functionality merged into rt_get_export */

/* External: allocate DOS memory */
extern int _dos_alloc(uint32_t paragraphs);

/*
 * d32_init_tsr - Initialize runtime for TSR mode
 *
 * Called when entering TSR mode (no program to run).
 * Sets up heap and library table for later API calls.
 *
 * @param heap_base  Base address of heap memory
 * @param heap_size  Size of heap in bytes
 */
void d32_init_tsr(uint32_t heap_base, uint32_t heap_size) {
    dos_puts("d32_init_tsr called\r\n");
    
    /* Initialize memory allocator */
    dos_puts("  Initializing heap...\r\n");
    malloc_init((void *)heap_base, heap_size);
    
    /* Allocate DOS transfer buffer */
    dos_puts("  Allocating DOS xfer buffer...\r\n");
    int xfer_result = _dos_alloc(256);
    if (xfer_result != -1) {
        uint16_t segment = xfer_result & 0xFFFF;
        uint32_t linear = (uint32_t)segment << 4;
        dos_init_xfer(linear, segment);
        dos_puts("  Xfer buffer OK\r\n");
    } else {
        dos_puts("  Xfer buffer alloc failed\r\n");
    }
    
    /* Clear library table */
    dos_puts("  Clearing library table...\r\n");
    memset(libraries, 0, sizeof(libraries));
    
    /* Mark TSR mode active */
    tsr_mode_active = 1;
    
    dos_puts("DOS32X Runtime v1.0 (TSR mode)\r\n");
    dos_puts("Heap: ");
    print_hex(heap_base);
    dos_puts(" (");
    print_dec(heap_size / 1024);
    dos_puts(" KB)\r\n");
    dos_puts("TSR mode active.\r\n");
}

/* ========================================================================== */
/* Runtime Entry Point
 * 
 * Called by rmstub.asm after loading RUNTIME.D32X:
 *   _runtime_main(heap_base, heap_size, cmdline)
 * ========================================================================== */

/* Serial debug for early runtime debugging */
static inline uint8_t rt_inb(uint16_t port) {
    uint8_t val;
    __asm__ volatile("inb %1, %0" : "=a"(val) : "dN"(port));
    return val;
}
static inline void rt_outb(uint16_t port, uint8_t val) {
    __asm__ volatile("outb %0, %1" : : "a"(val), "dN"(port));
}
static inline void rt_serial_putc(char c) {
    while (!(rt_inb(0x3FD) & 0x20));
    rt_outb(0x3F8, c);
}
static void rt_serial_puts(const char *s) {
    while (*s) rt_serial_putc(*s++);
}

__attribute__((section(".text._runtime_main")))
int _runtime_main(uint32_t heap_base, uint32_t heap_size, const char *cmdline) {
    rt_serial_puts("\r\n*** RUNTIME ENTERED ***\r\n");
    
    /* Initialize memory allocator */
    rt_serial_puts("RT: malloc_init...\r\n");
    malloc_init((void *)heap_base, heap_size);
    rt_serial_puts("RT: malloc_init done\r\n");
    
    /* Allocate DOS transfer buffer (4KB = 256 paragraphs) */
    rt_serial_puts("RT: _dos_alloc...\r\n");
    int xfer_result = _dos_alloc(256);
    rt_serial_puts("RT: _dos_alloc done\r\n");
    if (xfer_result != -1) {
        rt_serial_puts("RT: dos_init_xfer...\r\n");
        uint16_t segment = xfer_result & 0xFFFF;
        uint32_t linear = (uint32_t)segment << 4;
        dos_init_xfer(linear, segment);
        rt_serial_puts("RT: dos_init_xfer done\r\n");
    } else {
        rt_serial_puts("RT: _dos_alloc FAILED\r\n");
    }
    
    /* In library mode (cmdline == NULL), skip console output and command parsing */
    if (cmdline == (const char *)0) {
        rt_serial_puts("RT: Library mode - ready\r\n");
        /* Return 0 to indicate success - caller.com will use d32 library API */
        return 0;
    }
    
    dos_puts("DOS32X Runtime v1.0\r\n");
    dos_puts("Heap: ");
    print_hex(heap_base);
    dos_puts(" (");
    print_dec(heap_size / 1024);
    dos_puts(" KB)\r\n");
    
    /* Parse command line for D32X filename */
    const char *filename = parse_cmdline(cmdline);
    if (!filename) {
        dos_puts("Usage: d32load <file.d32>\r\n");
        dos_exit(1);
        return 1;
    }
    
    /* Allocate buffer for D32X file (use first part of heap) */
    void *file_buffer = malloc(65536);  /* 64KB for file loading */
    if (!file_buffer) {
        dos_puts("Error: Cannot allocate file buffer\r\n");
        dos_exit(1);
        return 1;
    }
    
    /* Load D32X file */
    if (d32_load_file(filename, file_buffer) != 0) {
        dos_exit(1);
        return 1;
    }
    
    /* Apply relocations */
    if (d32_relocate() != 0) {
        dos_puts("Error: Relocation failed\r\n");
        dos_exit(1);
        return 1;
    }
    
    /* Resolve imports from runtime */
    if (d32_resolve_imports() != 0) {
        dos_puts("Error: Import resolution failed\r\n");
        dos_exit(1);
        return 1;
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

/* ========================================================================== */
/* Runtime API Functions (called by bootstrap via fixed offsets)
 * These are simple wrappers around the internal functions.
 * ========================================================================== */

/*
 * rt_load_library - Load a D32X library
 * Wrapper for d32_load_library
 */
uint32_t rt_load_library(const char *filename) {
    return d32_load_library(filename);
}

/*
 * rt_get_export_count - Get number of exports in a library
 * 
 * @param handle  Library handle (1-based)
 * @return        Export count, or 0 on error
 */
uint32_t rt_get_export_count(uint32_t handle) {
    if (handle == 0 || handle > MAX_LIBRARIES) {
        return 0;
    }
    
    d32_library_t *lib = &libraries[handle - 1];
    if (!lib->loaded) {
        return 0;
    }
    
    return lib->export_count;
}

/*
 * rt_get_export - Get address and index of exported function
 * 
 * @param handle  Library handle (1-based)
 * @param name    Export name
 * @return        64-bit value: (index << 32) | address
 *                Returns 0 if not found
 *                Caller reads EAX for address, EDX for index
 */
uint64_t rt_get_export(uint32_t handle, const char *name) {
    if (handle == 0 || handle > MAX_LIBRARIES) {
        return 0;
    }
    
    d32_library_t *lib = &libraries[handle - 1];
    if (!lib->loaded) {
        return 0;
    }
    
    if (lib->export_count == 0) {
        return 0;
    }
    
    /* Parse export table */
    uint8_t *export_ptr = (uint8_t *)(lib->file_base + lib->export_offset);
    
    for (uint16_t i = 0; i < lib->export_count; i++) {
        d32_export_t *exp = (d32_export_t *)export_ptr;
        const char *exp_name = (const char *)(export_ptr + 8);
        
        if (strcmp(name, exp_name) == 0) {
            /* Found it - return code_base + offset in low 32, index in high 32 */
            uint32_t addr = lib->code_base + exp->offset;
            return ((uint64_t)i << 32) | addr;
        }
        
        /* Move to next export */
        export_ptr += 8 + exp->namelen;
    }
    
    return 0;
}

/* External callback functions from thunk.asm (with underscore names) */
extern int _d32_register_callback(void *func, int arg_count);
extern void _d32_unregister_callback(int index);
extern int _rm_alloc_callback(void *pm_proc, void *regs, 
                               uint16_t *seg_out, uint16_t *off_out);
extern int _rm_free_callback(uint16_t seg, uint16_t off);
extern void _pm_callback_handler(void);

/* Wrapper macros for cleaner code */
#define d32_register_callback   _d32_register_callback
#define d32_unregister_callback _d32_unregister_callback
#define rm_alloc_callback       _rm_alloc_callback
#define rm_free_callback        _rm_free_callback
#define pm_callback_handler     _pm_callback_handler

/* Real mode register structure for DPMI callbacks */
typedef struct {
    uint32_t edi, esi, ebp, reserved;
    uint32_t ebx, edx, ecx, eax;
    uint16_t flags, es, ds, fs, gs;
    uint16_t ip, cs, sp, ss;
} rm_regs_t;

/* Callback tracking for rm_free_callback */
#define MAX_CALLBACKS 64
static struct {
    int registered;     /* Is this slot in use? */
    int cb_index;       /* Index in thunk.asm callback table */
    uint16_t rm_seg;    /* Real mode segment */
    uint16_t rm_off;    /* Real mode offset */
} callback_tracking[MAX_CALLBACKS];
static int tracking_count = 0;

/* Static register structure for callback allocation */
static rm_regs_t callback_regs;

/*
 * rt_alloc_callback - Allocate a DPMI callback for a function
 *
 * This registers the function and allocates a real-mode callback
 * via DPMI function 0x0303.
 *
 * @param func_addr   Linear address of 32-bit function
 * @param arg_count   Number of 16-bit arguments the function expects
 * @return            Packed SEG:OFF (seg in high 16 bits, off in low 16)
 *                    or 0 on error
 */
uint32_t rt_alloc_callback(uint32_t func_addr, uint32_t arg_count) {
    if (tracking_count >= MAX_CALLBACKS) {
        dos_puts("Error: Too many callbacks\r\n");
        return 0;
    }
    
    /* Register the function in the callback table (thunk.asm) */
    int cb_idx = d32_register_callback((void *)func_addr, (int)arg_count);
    if (cb_idx < 0) {
        dos_puts("Error: Failed to register callback\r\n");
        return 0;
    }
    
    /* Initialize register structure */
    memset(&callback_regs, 0, sizeof(callback_regs));
    
    /* Allocate DPMI real mode callback */
    uint16_t rm_seg, rm_off;
    int result = rm_alloc_callback(
        (void *)pm_callback_handler,  /* Our PM handler */
        &callback_regs,                /* Register structure */
        &rm_seg,
        &rm_off
    );
    
    if (result != 0) {
        dos_puts("Error: DPMI callback allocation failed\r\n");
        d32_unregister_callback(cb_idx);
        return 0;
    }
    
    /* Track this callback for later cleanup */
    int track_idx = tracking_count++;
    callback_tracking[track_idx].registered = 1;
    callback_tracking[track_idx].cb_index = cb_idx;
    callback_tracking[track_idx].rm_seg = rm_seg;
    callback_tracking[track_idx].rm_off = rm_off;
    
    dos_puts("Callback allocated: ");
    print_hex(func_addr);
    dos_puts(" -> ");
    print_hex(rm_seg);
    dos_puts(":");
    print_hex(rm_off);
    dos_puts(" (idx=");
    print_dec(cb_idx);
    dos_puts(")\r\n");
    
    /* Return packed SEG:OFF */
    return ((uint32_t)rm_seg << 16) | rm_off;
}

/*
 * rt_free_callback - Free a previously allocated callback
 *
 * @param packed_addr   Packed SEG:OFF returned by rt_alloc_callback
 * @return              0 on success, -1 on error
 */
int rt_free_callback(uint32_t packed_addr) {
    uint16_t rm_seg = (uint16_t)(packed_addr >> 16);
    uint16_t rm_off = (uint16_t)(packed_addr & 0xFFFF);
    
    /* Find this callback in our tracking table */
    for (int i = 0; i < tracking_count; i++) {
        if (callback_tracking[i].registered &&
            callback_tracking[i].rm_seg == rm_seg &&
            callback_tracking[i].rm_off == rm_off) {
            
            /* Free the DPMI callback */
            rm_free_callback(rm_seg, rm_off);
            
            /* Unregister from the callback table */
            d32_unregister_callback(callback_tracking[i].cb_index);
            
            /* Mark slot as free */
            callback_tracking[i].registered = 0;
            
            return 0;
        }
    }
    
    return -1;  /* Not found */
}

