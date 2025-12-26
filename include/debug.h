/*
 * debug.h - Serial port debug output for D32 runtime
 *
 * Provides debug logging via COM1 serial port. DOSBox-X can capture this
 * output to a file with: serial1=file:serial_debug.log
 *
 * Usage in C code:
 *   #include "debug.h"
 *   
 *   debug_puts("Hello from PM!\n");
 *   debug_hex32(some_pointer);
 *   debug_crlf();
 *
 * The output goes to COM1 regardless of DOS state, making it useful for
 * debugging crashes and hangs where screen output may not be visible.
 */

#ifndef D32_DEBUG_H
#define D32_DEBUG_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/*
 * Low-level serial output functions (implemented in debug32.asm)
 */

/* Print null-terminated string to serial */
void debug32_puts_c(const char *str);

/* Print single character to serial */
void debug32_putc_c(char c);

/* Print 32-bit value as 8-digit hex */
void debug32_hex32_c(uint32_t val);

/* Print 16-bit value as 4-digit hex */
void debug32_hex16_c(uint16_t val);

/* Print 8-bit value as 2-digit hex */
void debug32_hex8_c(uint8_t val);

/* Print CR+LF */
void debug32_crlf_c(void);

/*
 * Convenience macros with shorter names
 */

#define debug_puts(s)    debug32_puts_c(s)
#define debug_putc(c)    debug32_putc_c(c)
#define debug_hex32(v)   debug32_hex32_c(v)
#define debug_hex16(v)   debug32_hex16_c(v)
#define debug_hex8(v)    debug32_hex8_c(v)
#define debug_crlf()     debug32_crlf_c()

/* Print pointer as hex */
#define debug_ptr(p)     debug32_hex32_c((uint32_t)(p))

/* Print labeled value */
#define DEBUG_VAL(name, val) do { \
    debug_puts(name "="); \
    debug_hex32((uint32_t)(val)); \
    debug_putc(' '); \
} while(0)

/* Print labeled pointer */
#define DEBUG_PTR(name, ptr) do { \
    debug_puts(name "="); \
    debug_ptr(ptr); \
    debug_putc(' '); \
} while(0)

/* Marker with value: [X:XXXXXXXX] */
#define DEBUG_MARKER(ch, val) do { \
    debug_putc('['); \
    debug_putc(ch); \
    debug_putc(':'); \
    debug_hex32((uint32_t)(val)); \
    debug_putc(']'); \
} while(0)

/* Function entry/exit tracing */
#define DEBUG_ENTER(fn) debug_puts("[ENTER] " fn "\n")
#define DEBUG_EXIT(fn)  debug_puts("[EXIT]  " fn "\n")

/*
 * Conditional debug - compile out in release builds
 */
#ifdef DEBUG
  #define DBG_PUTS(s)      debug_puts(s)
  #define DBG_HEX32(v)     debug_hex32(v)
  #define DBG_VAL(n,v)     DEBUG_VAL(n,v)
  #define DBG_MARKER(c,v)  DEBUG_MARKER(c,v)
  #define DBG_ENTER(fn)    DEBUG_ENTER(fn)
  #define DBG_EXIT(fn)     DEBUG_EXIT(fn)
#else
  #define DBG_PUTS(s)      ((void)0)
  #define DBG_HEX32(v)     ((void)0)
  #define DBG_VAL(n,v)     ((void)0)
  #define DBG_MARKER(c,v)  ((void)0)
  #define DBG_ENTER(fn)    ((void)0)
  #define DBG_EXIT(fn)     ((void)0)
#endif

#ifdef __cplusplus
}
#endif

#endif /* D32_DEBUG_H */

