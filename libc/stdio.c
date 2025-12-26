/*
 * D32 Micro libc - Standard I/O Functions
 *
 * Minimal printf and console output for the D32 runtime.
 * Output is sent via direct VRAM writes or DOS syscalls.
 */

#include <stddef.h>
#include <stdint.h>
#include <stdarg.h>

/* External functions from dossys */
extern void _video_putchar(char c);
extern void dos_puts(const char *s);
extern void dos_putchar(char c);

/* ========================================================================== */
/* Console Output */
/* ========================================================================== */

/*
 * Output a single character.
 */
int putchar(int c) {
    _video_putchar((char)c);
    return c;
}

/*
 * Output a string followed by newline.
 */
int puts(const char *s) {
    dos_puts(s);
    dos_puts("\r\n");
    return 0;
}

/* ========================================================================== */
/* Number Formatting */
/* ========================================================================== */

/*
 * Convert unsigned integer to string.
 * Returns pointer into buf where string starts.
 */
static char *format_uint(char *buf, unsigned int value, int base, int uppercase) {
    static const char digits_lower[] = "0123456789abcdef";
    static const char digits_upper[] = "0123456789ABCDEF";
    const char *digits = uppercase ? digits_upper : digits_lower;

    char *p = buf + 32;  /* Work backwards */
    *--p = '\0';

    if (value == 0) {
        *--p = '0';
    } else {
        while (value) {
            *--p = digits[value % base];
            value /= base;
        }
    }

    return p;
}

/*
 * Convert signed integer to string.
 */
static char *format_int(char *buf, int value, int base, int uppercase) {
    if (value < 0 && base == 10) {
        char *p = format_uint(buf, (unsigned int)(-value), base, uppercase);
        *--p = '-';
        return p;
    }
    return format_uint(buf, (unsigned int)value, base, uppercase);
}

/*
 * Convert unsigned long to string.
 */
static char *format_ulong(char *buf, unsigned long value, int base, int uppercase) {
    static const char digits_lower[] = "0123456789abcdef";
    static const char digits_upper[] = "0123456789ABCDEF";
    const char *digits = uppercase ? digits_upper : digits_lower;

    char *p = buf + 32;
    *--p = '\0';

    if (value == 0) {
        *--p = '0';
    } else {
        while (value) {
            *--p = digits[value % base];
            value /= base;
        }
    }

    return p;
}

/* ========================================================================== */
/* Printf Implementation */
/* ========================================================================== */

/*
 * Minimal vprintf implementation.
 * Supports: %d, %i, %u, %x, %X, %p, %s, %c, %%
 * Also supports: %ld, %lu, %lx, %lX
 * Width and precision are NOT supported.
 */
int vprintf(const char *format, va_list ap) {
    int count = 0;
    char numbuf[34];

    while (*format) {
        if (*format != '%') {
            putchar(*format++);
            count++;
            continue;
        }

        format++;  /* Skip '%' */

        if (*format == '\0') {
            break;
        }

        /* Check for 'l' modifier */
        int is_long = 0;
        if (*format == 'l') {
            is_long = 1;
            format++;
        }

        switch (*format) {
            case '%':
                putchar('%');
                count++;
                break;

            case 'c': {
                int c = va_arg(ap, int);
                putchar(c);
                count++;
                break;
            }

            case 's': {
                const char *s = va_arg(ap, const char *);
                if (!s) s = "(null)";
                while (*s) {
                    putchar(*s++);
                    count++;
                }
                break;
            }

            case 'd':
            case 'i': {
                const char *p;
                if (is_long) {
                    long v = va_arg(ap, long);
                    if (v < 0) {
                        p = format_ulong(numbuf, (unsigned long)(-v), 10, 0);
                        putchar('-');
                        count++;
                    } else {
                        p = format_ulong(numbuf, (unsigned long)v, 10, 0);
                    }
                } else {
                    int v = va_arg(ap, int);
                    p = format_int(numbuf, v, 10, 0);
                }
                while (*p) {
                    putchar(*p++);
                    count++;
                }
                break;
            }

            case 'u': {
                const char *p;
                if (is_long) {
                    unsigned long v = va_arg(ap, unsigned long);
                    p = format_ulong(numbuf, v, 10, 0);
                } else {
                    unsigned int v = va_arg(ap, unsigned int);
                    p = format_uint(numbuf, v, 10, 0);
                }
                while (*p) {
                    putchar(*p++);
                    count++;
                }
                break;
            }

            case 'x': {
                const char *p;
                if (is_long) {
                    unsigned long v = va_arg(ap, unsigned long);
                    p = format_ulong(numbuf, v, 16, 0);
                } else {
                    unsigned int v = va_arg(ap, unsigned int);
                    p = format_uint(numbuf, v, 16, 0);
                }
                while (*p) {
                    putchar(*p++);
                    count++;
                }
                break;
            }

            case 'X': {
                const char *p;
                if (is_long) {
                    unsigned long v = va_arg(ap, unsigned long);
                    p = format_ulong(numbuf, v, 16, 1);
                } else {
                    unsigned int v = va_arg(ap, unsigned int);
                    p = format_uint(numbuf, v, 16, 1);
                }
                while (*p) {
                    putchar(*p++);
                    count++;
                }
                break;
            }

            case 'p': {
                /* Pointer: print as 0x followed by hex */
                unsigned long v = (unsigned long)(uintptr_t)va_arg(ap, void *);
                dos_puts("0x");
                count += 2;
                const char *p = format_ulong(numbuf, v, 16, 0);
                while (*p) {
                    putchar(*p++);
                    count++;
                }
                break;
            }

            default:
                /* Unknown format, print as-is */
                putchar('%');
                if (is_long) putchar('l');
                putchar(*format);
                count += 2 + is_long;
                break;
        }

        format++;
    }

    return count;
}

/*
 * printf - formatted output.
 */
int printf(const char *format, ...) {
    va_list ap;
    va_start(ap, format);
    int result = vprintf(format, ap);
    va_end(ap);
    return result;
}

/* ========================================================================== */
/* Sprintf Implementation */
/* ========================================================================== */

/* Buffer for sprintf */
static char *sprintf_buf;
static size_t sprintf_pos;
static size_t sprintf_max;

static void sprintf_putchar(int c) {
    if (sprintf_pos < sprintf_max - 1) {
        sprintf_buf[sprintf_pos++] = (char)c;
    }
}

/*
 * Minimal vsprintf implementation.
 */
int vsprintf(char *str, const char *format, va_list ap) {
    sprintf_buf = str;
    sprintf_pos = 0;
    sprintf_max = (size_t)-1;  /* No limit */

    char numbuf[34];
    const char *fmt = format;

    while (*fmt) {
        if (*fmt != '%') {
            sprintf_putchar(*fmt++);
            continue;
        }

        fmt++;
        if (*fmt == '\0') break;

        int is_long = 0;
        if (*fmt == 'l') {
            is_long = 1;
            fmt++;
        }

        switch (*fmt) {
            case '%':
                sprintf_putchar('%');
                break;

            case 'c':
                sprintf_putchar(va_arg(ap, int));
                break;

            case 's': {
                const char *s = va_arg(ap, const char *);
                if (!s) s = "(null)";
                while (*s) sprintf_putchar(*s++);
                break;
            }

            case 'd':
            case 'i': {
                const char *p;
                if (is_long) {
                    long v = va_arg(ap, long);
                    if (v < 0) {
                        sprintf_putchar('-');
                        p = format_ulong(numbuf, (unsigned long)(-v), 10, 0);
                    } else {
                        p = format_ulong(numbuf, (unsigned long)v, 10, 0);
                    }
                } else {
                    p = format_int(numbuf, va_arg(ap, int), 10, 0);
                }
                while (*p) sprintf_putchar(*p++);
                break;
            }

            case 'u': {
                const char *p;
                if (is_long) {
                    p = format_ulong(numbuf, va_arg(ap, unsigned long), 10, 0);
                } else {
                    p = format_uint(numbuf, va_arg(ap, unsigned int), 10, 0);
                }
                while (*p) sprintf_putchar(*p++);
                break;
            }

            case 'x': {
                const char *p;
                if (is_long) {
                    p = format_ulong(numbuf, va_arg(ap, unsigned long), 16, 0);
                } else {
                    p = format_uint(numbuf, va_arg(ap, unsigned int), 16, 0);
                }
                while (*p) sprintf_putchar(*p++);
                break;
            }

            case 'X': {
                const char *p;
                if (is_long) {
                    p = format_ulong(numbuf, va_arg(ap, unsigned long), 16, 1);
                } else {
                    p = format_uint(numbuf, va_arg(ap, unsigned int), 16, 1);
                }
                while (*p) sprintf_putchar(*p++);
                break;
            }

            case 'p': {
                unsigned long v = (unsigned long)(uintptr_t)va_arg(ap, void *);
                sprintf_putchar('0');
                sprintf_putchar('x');
                const char *p = format_ulong(numbuf, v, 16, 0);
                while (*p) sprintf_putchar(*p++);
                break;
            }

            default:
                sprintf_putchar('%');
                if (is_long) sprintf_putchar('l');
                sprintf_putchar(*fmt);
                break;
        }

        fmt++;
    }

    sprintf_buf[sprintf_pos] = '\0';
    return (int)sprintf_pos;
}

/*
 * sprintf - formatted output to string.
 */
int sprintf(char *str, const char *format, ...) {
    va_list ap;
    va_start(ap, format);
    int result = vsprintf(str, format, ap);
    va_end(ap);
    return result;
}

/*
 * snprintf - formatted output to string with size limit.
 */
int snprintf(char *str, size_t size, const char *format, ...) {
    if (size == 0) return 0;

    sprintf_buf = str;
    sprintf_pos = 0;
    sprintf_max = size;

    va_list ap;
    va_start(ap, format);

    /* Reuse vsprintf logic but with limit */
    char numbuf[34];
    const char *fmt = format;

    while (*fmt) {
        if (*fmt != '%') {
            sprintf_putchar(*fmt++);
            continue;
        }

        fmt++;
        if (*fmt == '\0') break;

        int is_long = 0;
        if (*fmt == 'l') {
            is_long = 1;
            fmt++;
        }

        switch (*fmt) {
            case '%':
                sprintf_putchar('%');
                break;

            case 'c':
                sprintf_putchar(va_arg(ap, int));
                break;

            case 's': {
                const char *s = va_arg(ap, const char *);
                if (!s) s = "(null)";
                while (*s) sprintf_putchar(*s++);
                break;
            }

            case 'd':
            case 'i': {
                const char *p;
                if (is_long) {
                    long v = va_arg(ap, long);
                    if (v < 0) {
                        sprintf_putchar('-');
                        p = format_ulong(numbuf, (unsigned long)(-v), 10, 0);
                    } else {
                        p = format_ulong(numbuf, (unsigned long)v, 10, 0);
                    }
                } else {
                    p = format_int(numbuf, va_arg(ap, int), 10, 0);
                }
                while (*p) sprintf_putchar(*p++);
                break;
            }

            case 'u': {
                const char *p;
                if (is_long) {
                    p = format_ulong(numbuf, va_arg(ap, unsigned long), 10, 0);
                } else {
                    p = format_uint(numbuf, va_arg(ap, unsigned int), 10, 0);
                }
                while (*p) sprintf_putchar(*p++);
                break;
            }

            case 'x':
            case 'X': {
                const char *p;
                int upper = (*fmt == 'X');
                if (is_long) {
                    p = format_ulong(numbuf, va_arg(ap, unsigned long), 16, upper);
                } else {
                    p = format_uint(numbuf, va_arg(ap, unsigned int), 16, upper);
                }
                while (*p) sprintf_putchar(*p++);
                break;
            }

            case 'p': {
                unsigned long v = (unsigned long)(uintptr_t)va_arg(ap, void *);
                sprintf_putchar('0');
                sprintf_putchar('x');
                const char *p = format_ulong(numbuf, v, 16, 0);
                while (*p) sprintf_putchar(*p++);
                break;
            }

            default:
                sprintf_putchar('%');
                if (is_long) sprintf_putchar('l');
                sprintf_putchar(*fmt);
                break;
        }

        fmt++;
    }

    va_end(ap);

    sprintf_buf[sprintf_pos] = '\0';
    return (int)sprintf_pos;
}

