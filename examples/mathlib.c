/*
 * D32 Example Library - Math Functions
 *
 * This is an example D32 library that exports mathematical functions
 * callable from real mode via the D32 bridge.
 *
 * Build:
 *   i686-elf-gcc -m32 -c -fno-builtin -nostdlib mathlib.c -o mathlib.o
 *   d32pack -l mathlib.o -o mathlib.d32
 *
 * Usage from real mode:
 *   mov ah, 0x00           ; d32_load
 *   mov dx, mathlib_name   ; DS:DX = "MATHLIB.D32"
 *   int 0xD3
 *   mov [lib_handle], ax
 *
 *   mov ah, 0x02           ; d32_getproc
 *   mov bx, [lib_handle]
 *   mov dx, add_name       ; DS:DX = "add"
 *   int 0xD3
 *   ; DX:AX = callback address
 *
 *   push 5                 ; arg2
 *   push 3                 ; arg1
 *   call far [callback]
 *   add sp, 4
 *   ; AX = 8 (3 + 5)
 */

#include <stdint.h>

/*
 * Add two 32-bit integers.
 *
 * @param a  First operand
 * @param b  Second operand
 * @return   Sum of a and b
 */
int32_t add(int32_t a, int32_t b) {
    return a + b;
}

/*
 * Subtract two 32-bit integers.
 *
 * @param a  First operand
 * @param b  Second operand
 * @return   Difference (a - b)
 */
int32_t subtract(int32_t a, int32_t b) {
    return a - b;
}

/*
 * Multiply two 32-bit integers.
 *
 * @param a  First operand
 * @param b  Second operand
 * @return   Product of a and b
 */
int32_t multiply(int32_t a, int32_t b) {
    return a * b;
}

/*
 * Divide two 32-bit integers.
 *
 * @param a  Dividend
 * @param b  Divisor
 * @return   Quotient (a / b), or 0 if b is 0
 */
int32_t divide(int32_t a, int32_t b) {
    if (b == 0) return 0;
    return a / b;
}

/*
 * Compute remainder of division.
 *
 * @param a  Dividend
 * @param b  Divisor
 * @return   Remainder (a % b), or 0 if b is 0
 */
int32_t modulo(int32_t a, int32_t b) {
    if (b == 0) return 0;
    return a % b;
}

/*
 * Compute absolute value.
 *
 * @param x  Input value
 * @return   |x|
 */
int32_t abs_val(int32_t x) {
    return (x < 0) ? -x : x;
}

/*
 * Find minimum of two values.
 *
 * @param a  First value
 * @param b  Second value
 * @return   Minimum of a and b
 */
int32_t min_val(int32_t a, int32_t b) {
    return (a < b) ? a : b;
}

/*
 * Find maximum of two values.
 *
 * @param a  First value
 * @param b  Second value
 * @return   Maximum of a and b
 */
int32_t max_val(int32_t a, int32_t b) {
    return (a > b) ? a : b;
}

/*
 * Compute factorial (for small values).
 *
 * @param n  Input (0-12 for valid results)
 * @return   n! (factorial of n)
 */
int32_t factorial(int32_t n) {
    if (n <= 1) return 1;
    int32_t result = 1;
    for (int32_t i = 2; i <= n; i++) {
        result *= i;
    }
    return result;
}

/*
 * Compute n-th Fibonacci number.
 *
 * @param n  Which Fibonacci number (0-indexed)
 * @return   fib(n)
 */
int32_t fibonacci(int32_t n) {
    if (n <= 0) return 0;
    if (n == 1) return 1;
    
    int32_t a = 0;
    int32_t b = 1;
    for (int32_t i = 2; i <= n; i++) {
        int32_t temp = a + b;
        a = b;
        b = temp;
    }
    return b;
}

/*
 * Compute greatest common divisor (GCD) using Euclidean algorithm.
 *
 * @param a  First value
 * @param b  Second value
 * @return   GCD of a and b
 */
int32_t gcd(int32_t a, int32_t b) {
    a = abs_val(a);
    b = abs_val(b);
    while (b != 0) {
        int32_t temp = b;
        b = a % b;
        a = temp;
    }
    return a;
}

/*
 * Compute integer square root (floor).
 *
 * @param x  Input value (should be non-negative)
 * @return   floor(sqrt(x))
 */
int32_t isqrt(int32_t x) {
    if (x <= 0) return 0;
    if (x == 1) return 1;
    
    int32_t lo = 1;
    int32_t hi = x;
    
    while (lo <= hi) {
        int32_t mid = lo + (hi - lo) / 2;
        int32_t sq = mid * mid;
        
        if (sq == x) return mid;
        if (sq < x) lo = mid + 1;
        else hi = mid - 1;
    }
    
    return hi;
}

/*
 * Compute x raised to the power of n.
 *
 * @param x  Base
 * @param n  Exponent (should be non-negative)
 * @return   x^n
 */
int32_t power(int32_t x, int32_t n) {
    if (n < 0) return 0;
    if (n == 0) return 1;
    
    int32_t result = 1;
    while (n > 0) {
        if (n & 1) result *= x;
        x *= x;
        n >>= 1;
    }
    return result;
}

