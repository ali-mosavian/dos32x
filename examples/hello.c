/*
 * D32 Hello World Example
 *
 * This is a minimal 32-bit program that demonstrates the D32 runtime.
 * It prints a message and returns.
 *
 * Build:
 *   i386-elf-gcc -m32 -ffreestanding -nostdlib -c hello.c -o hello.o
 *   ../tools/d32pack hello.o -o hello.d32 -e _main
 *
 * Run:
 *   d32load.com hello.d32
 */

/* Forward declarations of libc functions */
extern int printf(const char *format, ...);
extern int puts(const char *s);
extern void *malloc(unsigned int size);
extern void free(void *ptr);
extern void *memset(void *s, int c, unsigned int n);

/*
 * Main entry point.
 *
 * This is called by the D32 runtime after loading and relocation.
 * It runs in 32-bit protected mode with flat memory model.
 */
int _main(void) {
    /* Print banner */
    puts("================================");
    puts("  D32 Hello World");
    puts("  32-bit Protected Mode");
    puts("================================");
    puts("");

    /* Print some info */
    printf("Hello from 32-bit protected mode!\n");
    printf("This code was compiled with GCC and loaded by D32.\n");
    puts("");

    /* Test printf with numbers */
    printf("Testing printf:\n");
    printf("  Decimal: %d\n", 12345);
    printf("  Negative: %d\n", -42);
    printf("  Hex: 0x%x\n", 0xDEADBEEF);
    printf("  Pointer: %p\n", (void *)0x12345678);
    puts("");

    /* Test memory allocation */
    printf("Testing malloc:\n");
    void *ptr = malloc(1024);
    if (ptr) {
        printf("  Allocated 1024 bytes at %p\n", ptr);
        memset(ptr, 0xAA, 1024);
        printf("  Memory filled with 0xAA\n");
        free(ptr);
        printf("  Memory freed\n");
    } else {
        printf("  Allocation failed!\n");
    }
    puts("");

    /* Demonstrate a simple computation */
    printf("Computing sum 1 to 100:\n");
    int sum = 0;
    for (int i = 1; i <= 100; i++) {
        sum += i;
    }
    printf("  Sum = %d\n", sum);
    puts("");

    puts("Goodbye from D32!");
    puts("");

    return 0;
}

/*
 * Alternative entry points for testing.
 */

/* Simple function that just returns a value */
int add(int a, int b) {
    return a + b;
}

/* Function that uses printf */
void greet(const char *name) {
    printf("Hello, %s!\n", name);
}

