/*
 * D32 Micro libc - String Functions
 *
 * Minimal implementations of common string and memory functions.
 * These are compiled with -ffreestanding for use in the D32 runtime.
 */

#include <stddef.h>
#include <stdint.h>

/* ========================================================================== */
/* Memory Functions */
/* ========================================================================== */

void *memcpy(void *dest, const void *src, size_t n) {
    uint8_t *d = (uint8_t *)dest;
    const uint8_t *s = (const uint8_t *)src;

    /* Simple byte copy - could be optimized with word copies */
    while (n--) {
        *d++ = *s++;
    }

    return dest;
}

void *memmove(void *dest, const void *src, size_t n) {
    uint8_t *d = (uint8_t *)dest;
    const uint8_t *s = (const uint8_t *)src;

    if (d < s) {
        /* Copy forward */
        while (n--) {
            *d++ = *s++;
        }
    } else if (d > s) {
        /* Copy backward */
        d += n;
        s += n;
        while (n--) {
            *--d = *--s;
        }
    }

    return dest;
}

void *memset(void *s, int c, size_t n) {
    uint8_t *p = (uint8_t *)s;
    uint8_t v = (uint8_t)c;

    while (n--) {
        *p++ = v;
    }

    return s;
}

int memcmp(const void *s1, const void *s2, size_t n) {
    const uint8_t *p1 = (const uint8_t *)s1;
    const uint8_t *p2 = (const uint8_t *)s2;

    while (n--) {
        if (*p1 != *p2) {
            return *p1 - *p2;
        }
        p1++;
        p2++;
    }

    return 0;
}

void *memchr(const void *s, int c, size_t n) {
    const uint8_t *p = (const uint8_t *)s;
    uint8_t v = (uint8_t)c;

    while (n--) {
        if (*p == v) {
            return (void *)p;
        }
        p++;
    }

    return NULL;
}

/* ========================================================================== */
/* String Functions */
/* ========================================================================== */

size_t strlen(const char *s) {
    const char *p = s;
    while (*p) {
        p++;
    }
    return p - s;
}

size_t strnlen(const char *s, size_t maxlen) {
    const char *p = s;
    while (maxlen-- && *p) {
        p++;
    }
    return p - s;
}

char *strcpy(char *dest, const char *src) {
    char *d = dest;
    while ((*d++ = *src++) != '\0') {
        /* empty */
    }
    return dest;
}

char *strncpy(char *dest, const char *src, size_t n) {
    char *d = dest;

    while (n && (*d++ = *src++) != '\0') {
        n--;
    }

    /* Pad with nulls */
    while (n--) {
        *d++ = '\0';
    }

    return dest;
}

char *strcat(char *dest, const char *src) {
    char *d = dest;

    /* Find end of dest */
    while (*d) {
        d++;
    }

    /* Copy src */
    while ((*d++ = *src++) != '\0') {
        /* empty */
    }

    return dest;
}

char *strncat(char *dest, const char *src, size_t n) {
    char *d = dest;

    /* Find end of dest */
    while (*d) {
        d++;
    }

    /* Copy at most n chars from src */
    while (n-- && *src) {
        *d++ = *src++;
    }

    *d = '\0';
    return dest;
}

int strcmp(const char *s1, const char *s2) {
    while (*s1 && *s1 == *s2) {
        s1++;
        s2++;
    }
    return (unsigned char)*s1 - (unsigned char)*s2;
}

int strncmp(const char *s1, const char *s2, size_t n) {
    while (n && *s1 && *s1 == *s2) {
        s1++;
        s2++;
        n--;
    }

    if (n == 0) {
        return 0;
    }

    return (unsigned char)*s1 - (unsigned char)*s2;
}

char *strchr(const char *s, int c) {
    char ch = (char)c;

    while (*s) {
        if (*s == ch) {
            return (char *)s;
        }
        s++;
    }

    /* Check for null terminator */
    if (ch == '\0') {
        return (char *)s;
    }

    return NULL;
}

char *strrchr(const char *s, int c) {
    char ch = (char)c;
    const char *last = NULL;

    while (*s) {
        if (*s == ch) {
            last = s;
        }
        s++;
    }

    /* Check for null terminator */
    if (ch == '\0') {
        return (char *)s;
    }

    return (char *)last;
}

char *strstr(const char *haystack, const char *needle) {
    if (!*needle) {
        return (char *)haystack;
    }

    while (*haystack) {
        const char *h = haystack;
        const char *n = needle;

        while (*h && *n && *h == *n) {
            h++;
            n++;
        }

        if (!*n) {
            return (char *)haystack;
        }

        haystack++;
    }

    return NULL;
}

