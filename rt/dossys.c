/*
 * DOS Syscall Wrappers for D32 Runtime
 *
 * These functions provide C-callable interfaces to DOS services
 * via DPMI real mode interrupt simulation.
 */

#include <stdint.h>

/* Assembly helper - simulates real mode INT 21h
 * Parameters are passed in a structure on the stack */
extern int _dos_int21(uint32_t ax, uint32_t bx, uint32_t cx, uint32_t dx,
                      uint32_t ds, uint32_t es);

/* Transfer buffer management - allocated by rmstub or runtime */
static uint32_t xfer_buffer = 0;       /* Linear address */
static uint16_t xfer_segment = 0;      /* Real mode segment */

#define XFER_SIZE 4096

/* Initialize transfer buffer (called by runtime) */
void dos_init_xfer(uint32_t linear, uint16_t segment) {
    xfer_buffer = linear;
    xfer_segment = segment;
}

/* Allocate DOS memory (DPMI 0x0100) */
extern int _dos_alloc(uint32_t paragraphs);
extern void _dos_free(uint16_t selector);

/* ========================================================================== */
/* File Operations */
/* ========================================================================== */

/* Open file for reading
 * Returns: file handle or -1 on error */
int dos_open(const char *path, int mode) {
    /* Copy filename to transfer buffer */
    if (!xfer_buffer) return -1;
    
    char *dst = (char *)xfer_buffer;
    while (*path) {
        *dst++ = *path++;
    }
    *dst = 0;
    
    /* DOS INT 21h AH=3Dh: Open file */
    return _dos_int21(0x3D00 | (mode & 0xFF),  /* AX = 3Dh, AL = mode */
                      0,                        /* BX */
                      0,                        /* CX */
                      0,                        /* DX = offset (0 in xfer buf) */
                      xfer_segment,             /* DS = xfer segment */
                      0);
}

/* Read from file
 * Returns: bytes read or -1 on error */
int dos_read(int handle, void *buf, int count) {
    if (!xfer_buffer) return -1;
    
    int total = 0;
    char *dst = (char *)buf;
    
    while (count > 0) {
        int chunk = (count > XFER_SIZE) ? XFER_SIZE : count;
        
        /* DOS INT 21h AH=3Fh: Read file */
        int result = _dos_int21(0x3F00,         /* AX = 3Fh */
                                handle,          /* BX = handle */
                                chunk,           /* CX = count */
                                0,               /* DX = offset */
                                xfer_segment,    /* DS = xfer segment */
                                0);
        
        if (result < 0) {
            return (total > 0) ? total : -1;
        }
        if (result == 0) {
            break;  /* EOF */
        }
        
        /* Copy from transfer buffer to destination */
        char *src = (char *)xfer_buffer;
        for (int i = 0; i < result; i++) {
            *dst++ = *src++;
        }
        
        total += result;
        count -= result;
        
        if (result < chunk) {
            break;  /* Short read - EOF */
        }
    }
    
    return total;
}

/* Write to file (or console if handle is 1 or 2)
 * Returns: bytes written or -1 on error */
int dos_write(int handle, const void *buf, int count) {
    if (!xfer_buffer) return -1;
    
    int total = 0;
    const char *src = (const char *)buf;
    
    while (count > 0) {
        int chunk = (count > XFER_SIZE) ? XFER_SIZE : count;
        
        /* Copy to transfer buffer */
        char *dst = (char *)xfer_buffer;
        for (int i = 0; i < chunk; i++) {
            *dst++ = *src++;
        }
        
        /* DOS INT 21h AH=40h: Write file */
        int result = _dos_int21(0x4000,         /* AX = 40h */
                                handle,          /* BX = handle */
                                chunk,           /* CX = count */
                                0,               /* DX = offset */
                                xfer_segment,    /* DS = xfer segment */
                                0);
        
        if (result < 0) {
            return (total > 0) ? total : -1;
        }
        
        total += result;
        count -= result;
        
        if (result < chunk) {
            break;  /* Short write */
        }
    }
    
    return total;
}

/* Close file */
int dos_close(int handle) {
    /* DOS INT 21h AH=3Eh: Close file */
    return _dos_int21(0x3E00, handle, 0, 0, 0, 0);
}

/* Seek in file
 * whence: 0=SEEK_SET, 1=SEEK_CUR, 2=SEEK_END
 * Returns: new position or -1 on error */
int dos_seek(int handle, int offset, int whence) {
    /* DOS INT 21h AH=42h: Seek file */
    return _dos_int21(0x4200 | (whence & 0xFF),  /* AX = 42h, AL = whence */
                      handle,                     /* BX = handle */
                      (offset >> 16) & 0xFFFF,    /* CX = high word */
                      offset & 0xFFFF,            /* DX = low word */
                      0, 0);
}

/* ========================================================================== */
/* Console I/O */
/* ========================================================================== */

/* Write character to stdout */
void dos_putchar(char c) {
    /* Use direct video for now - simpler than going through DOS */
    /* This writes directly to VRAM at 0xB8000 */
    extern void _video_putchar(char c);
    _video_putchar(c);
}

/* Write string to stdout */
void dos_puts(const char *s) {
    while (*s) {
        dos_putchar(*s++);
    }
}

/* ========================================================================== */
/* Process Control */
/* ========================================================================== */

/* Exit to DOS */
void dos_exit(int code) {
    /* DOS INT 21h AH=4Ch: Terminate */
    _dos_int21(0x4C00 | (code & 0xFF), 0, 0, 0, 0, 0);
    
    /* Should not return, but just in case */
    for (;;) {
        __asm__ volatile ("cli; hlt");
    }
}

