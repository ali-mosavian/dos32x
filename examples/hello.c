/*
 * DOS32X Hello World Example
 *
 * This is a minimal 32-bit program that demonstrates the DOS32X runtime.
 * It prints a message and returns.
 *
 * Build:
 *   i386-elf-gcc -m32 -ffreestanding -nostdlib -c hello.c -o hello.o
 *   ../tools/dos32xpack hello.o -o hello.d32x -e _main
 *
 * Run:
 *   dos32x.com hello.d32x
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
 * This is called by the DOS32X runtime after loading and relocation.
 * It runs in 32-bit protected mode with flat memory model.
 */
int _main(void) {
    /* Print banner */
    puts("================================");
    puts("  DOS32X Hello World");
    puts("  32-bit Protected Mode");
    puts("================================");
    puts("");

    /* Print some info */
    puts("Hello from 32-bit protected mode!");
    puts("This code was compiled with GCC and loaded by DOS32X.");
    puts("");

    /* Test memory allocation */
    puts("Testing malloc:");
    void *ptr = malloc(1024);
    if (ptr) {
        puts("  Allocated 1024 bytes");
        memset(ptr, 0xAA, 1024);
        puts("  Memory filled with 0xAA");
        free(ptr);
        puts("  Memory freed");
    } else {
        puts("  Allocation failed!");
    }
    puts("");

    /* Demonstrate a simple computation */
    puts("Computing sum 1 to 100:");
    int sum = 0;
    for (int i = 1; i <= 100; i++) {
        sum += i;
    }
    if (sum == 5050) {
        puts("  Sum = 5050 (correct!)");
    } else {
        puts("  Sum calculation error!");
    }
    puts("");

    puts("Goodbye from DOS32X!");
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

/* Function that uses printf - NOTE: printf with format specifiers has issues */
void greet(const char *name) {
    /* TODO: Fix printf format specifier handling
     * For now, printf with %s/%d/%x causes crashes due to
     * relocation issues with static digit arrays */
    puts("Hello!");
    (void)name;  /* Unused for now */
}
