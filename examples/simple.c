/*
 * Simple D32 Test - no libc dependencies
 * Just tests that code runs and returns
 */

/* Direct video output for testing */
static void putc(char c) {
    /* Write directly to video memory */
    volatile char *vram = (volatile char *)0xB8000;
    static int pos = 0;
    
    if (c == '\n') {
        pos = ((pos / 80) + 1) * 80;
    } else {
        vram[pos * 2] = c;
        vram[pos * 2 + 1] = 0x0A;  /* Green on black */
        pos++;
    }
}

static void print(const char *s) {
    while (*s) {
        putc(*s++);
    }
}

static void print_hex(unsigned int val) {
    char buf[9];
    for (int i = 7; i >= 0; i--) {
        int d = val & 0xF;
        buf[i] = (d < 10) ? ('0' + d) : ('A' + d - 10);
        val >>= 4;
    }
    buf[8] = 0;
    print(buf);
}

int _main(void) {
    print("Simple D32 Test\n");
    print("Return address: ");
    
    /* Get return address from stack */
    unsigned int *ebp;
    __asm__ volatile ("mov %%ebp, %0" : "=r"(ebp));
    print_hex((unsigned int)ebp);
    print("\n");
    
    print("Computing 1+2+...+10 = ");
    int sum = 0;
    for (int i = 1; i <= 10; i++) {
        sum += i;
    }
    
    /* Print sum as decimal */
    char buf[12];
    char *p = buf + 11;
    *p = 0;
    int n = sum;
    do {
        *--p = '0' + (n % 10);
        n /= 10;
    } while (n > 0);
    print(p);
    print("\n");
    
    print("SUCCESS!\n");
    
    return 42;  /* Return non-zero to verify return value works */
}

