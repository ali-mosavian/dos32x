# DOS32X - 32-bit Dynamic Library Loader for DOS

**Load modern GCC-compiled 32-bit libraries from real-mode DOS programs.**

DOS32X is a DPMI-based dynamic library loader that lets 16-bit real-mode DOS programs load and call 32-bit library functions compiled with modern GCC. The bridge handles all mode switching transparently—your real-mode code calls a function, and DOS32X handles the rest.

## The Story

This project is something I wanted to build over 20 years ago when I was coding in DOS and hitting the limitations of real mode—640KB memory, 16-bit math, no modern compiler optimizations. The idea of seamlessly calling 32-bit code from real mode was appealing, but creating a custom linker, loader, and a robust mode-switching bridge seemed too daunting at the time.

Two decades later, with modern tools and accumulated knowledge, I finally built it. DOS32X lets you write 32-bit library code using **any modern GCC** (with `-m32`), cross-compile from macOS/Linux/Windows, and call those functions transparently from real-mode DOS programs.

## Features

### Primary Feature: Dynamic Library Loading

Load 32-bit `.d32x` libraries at runtime and call their exported functions from 16-bit real-mode code:

```asm
call d32_init              ; Initialize DOS32X
mov dx, lib_name
call d32_load              ; Load library → AX = handle
mov bx, ax
mov dx, func_name
call d32_get_func          ; Get callback → DX:AX = far pointer
push word 25
push word 10
call far [func_ptr]        ; Call 32-bit function transparently!
; Result in AX: 35
```

### Bonus Feature: Standalone Program Loading

As a secondary capability, DOS32X can also load and run complete 32-bit programs:

```bash
dos32x.com hello.d32x      # Run a 32-bit program directly
```

### Why DOS32X?

- **Modern GCC** - Use any GCC version with `-m32` (13.x, 14.x, etc.)
- **No DJGPP required** - Standard `x86_64-elf-gcc` cross-compiler works
- **Modern C standards** - C99, C11, C17+ features available
- **Any GCC frontend** - C++, Fortran, or other GCC frontends work too (with runtime support)
- **Cross-compilation** - Develop on macOS, Linux, or Windows; run in DOS/DOSBox
- **Minimal runtime** - Small loader (~2.5KB) + runtime (~19KB)
- **32-bit flat memory** - Access all available extended memory (4GB addressable)

## Quick Start

### Prerequisites

- **NASM** - Netwide Assembler
- **x86_64-elf-gcc** - Cross compiler (`brew install x86_64-elf-gcc` on macOS)
- **DOSBox-X** - Recommended for DPMI support
- **Python 3** + **uv** - For test framework

### Build & Test

```bash
# Build everything
make

# Run the library bridge test (primary feature)
uv run python dosbox/test.py --lib-test

# Or run with visible DOSBox window
uv run python dosbox/test.py --lib-test --visible
```

You should see the caller program load `mathlib.d32x`, call `add(10, 25)` and `multiply(7, 8)`, and get the correct results (35 and 56).

## Library Mode (Primary Feature)

Library mode is the core of DOS32X: load 32-bit libraries from 16-bit programs and call their exported functions.

### How It Works

```
    ┌─────────────────────────────────────────────────────────────────────────┐
    │                    Library Mode Sequence                                │
    ├─────────────────────────────────────────────────────────────────────────┤
    │                                                                         │
    │  caller.com     dos32xlib      LOADER.SRL    RUNTIME.D32X  mathlib.d32x │
    │      │             │             │             │             │          │
    │      │ d32_init()  │             │             │             │          │
    │      │────────────►│             │             │             │          │
    │      │             │ Load SREL   │             │             │          │
    │      │             │────────────►│             │             │          │
    │      │             │ Load D32X   │             │             │          │
    │      │             │─────────────┼────────────►│             │          │
    │      │             │ Call loader │             │             │          │
    │      │             │────────────►│  Load &     │             │          │
    │      │             │             │  Relocate   │             │          │
    │      │             │             │────────────►│             │          │
    │      │             │             │◄────────────│ Ready       │          │
    │      │             │◄────────────│ code_base   │             │          │
    │      │◄────────────│ Ready       │             │             │          │
    │      │             │             │             │             │          │
    │      │ d32_load()  │             │             │             │          │
    │      │────────────►│             │             │             │          │
    │      │             │ rt_load_library           │             │          │
    │      │             │─────────────┼────────────►│             │          │
    │      │             │             │             │ Load file   │          │
    │      │             │             │             │────────────►│          │
    │      │             │◄────────────┼─────────────│             │          │
    │      │◄────────────│ handle=1    │             │             │          │
    │      │             │             │             │             │          │
    │      │ call func() │             │             │             │          │
    │      │────────────►├─────────────┼────────────►├────────────►│          │
    │      │             │  Thunk      │   32-bit    │   add()     │          │
    │      │◄────────────┤◄────────────┼─────────────┤◄────────────│          │
    │      │ result in AX│             │             │             │          │
    │      │             │             │             │             │          │
    └─────────────────────────────────────────────────────────────────────────┘
```

### Example Caller (16-bit Assembly)

```asm
%include "dos32xlib.inc"

start:
    call d32_init           ; Initialize DOS32X (enters PM, loads runtime)
    
    mov dx, lib_name
    call d32_load           ; Load MATHLIB.D32X -> AX = handle
    mov [handle], ax
    
    mov bx, [handle]
    mov dx, func_name
    call d32_get_func       ; Get callback -> DX:AX = far pointer
    mov [func_ptr], ax
    mov [func_ptr+2], dx
    
    push word 25            ; arg2
    push word 10            ; arg1
    call far [func_ptr]     ; Returns result in AX
    add sp, 4               ; Result: 35

    call d32_exit
    mov ax, 0x4C00
    int 0x21

lib_name:  db "MATHLIB.D32X", 0
func_name: db "add", 0
```

### Library Mode API

| Function | Parameters | Returns | Description |
|----------|------------|---------|-------------|
| `d32_init` | none | AX=0 success | Initialize DOS32X, enter PM, load runtime |
| `d32_load` | DX=filename | AX=handle | Load D32X library |
| `d32_get_func` | BX=handle, DX=name | DX:AX=far ptr | Get callable address for export |
| `d32_unload` | BX=handle | AX=0 success | Unload library, free thunk memory |
| `d32_exit` | none | none | Clean up DOS32X |

## Creating 32-bit Libraries

### Example Library

```c
/* mathlib.c - Example DOS32X Library */
#include <stdint.h>

/* Export these functions (no _main needed) */
int32_t add(int32_t a, int32_t b) {
    return a + b;
}

int32_t multiply(int32_t a, int32_t b) {
    return a * b;
}

int32_t subtract(int32_t a, int32_t b) {
    return a - b;
}
```

### Build as Library

```bash
# Compile
x86_64-elf-gcc -m32 -march=i386 -ffreestanding -nostdlib \
    -fno-pic -fno-stack-protector -fno-jump-tables \
    -c mathlib.c -o mathlib.o

# Convert to D32X library format (-l flag)
./build/dos32xpack mathlib.o -o mathlib.d32x -l
```

All non-static functions are automatically exported.

## Program Mode (Bonus Feature)

As a secondary feature, DOS32X can load and run complete 32-bit programs—useful for writing full applications with modern GCC.

### How It Works

```
    ┌─────────────────────────────────────────────────────────────────────┐
    │                    Program Mode Execution Flow                      │
    ├─────────────────────────────────────────────────────────────────────┤
    │                                                                     │
    │  DOS Shell                                                          │
    │      │                                                              │
    │      │  C:\> dos32x.com hello.d32x                                  │
    │      ▼                                                              │
    │  ┌──────────────┐     ┌──────────────┐     ┌──────────────┐         │
    │  │ dos32x.com   │────►│   CWSDPMI    │────►│ RUNTIME.D32X │         │
    │  │ (Real Mode)  │     │ (DPMI Init)  │     │ (32-bit PM)  │         │
    │  └──────────────┘     └──────────────┘     └──────┬───────┘         │
    │                                                   │                 │
    │                                                   ▼                 │
    │                                            ┌──────────────┐         │
    │                                            │  hello.d32x  │         │
    │                                            │   _main()    │         │
    │                                            └──────┬───────┘         │
    │                                                   │                 │
    │                                                   ▼                 │
    │                                            Return to DOS            │
    │                                                                     │
    └─────────────────────────────────────────────────────────────────────┘
```

### Example Program

```c
/* hello.c - DOS32X Hello World */

/* Import runtime functions */
extern int puts(const char *s);
extern void *malloc(unsigned int size);
extern void free(void *ptr);

/* Entry point - called by runtime */
int _main(void) {
    puts("Hello from DOS32X!");
    
    void *ptr = malloc(1024);
    if (ptr) {
        puts("Allocated memory!");
        free(ptr);
    }
    
    return 0;  /* Exit code */
}
```

### Compiling Programs

```bash
# Compile to object file
x86_64-elf-gcc -m32 -march=i386 -ffreestanding -nostdlib \
    -fno-pic -fno-stack-protector -fno-jump-tables \
    -c hello.c -o hello.o

# Convert to D32X format with entry point
./build/dos32xpack hello.o -o hello.d32x -e _main
```

### Available Runtime Functions

| Function | Description |
|----------|-------------|
| `puts(s)` | Print string with newline |
| `malloc(size)` | Allocate memory |
| `free(ptr)` | Free allocated memory |
| `memset(p, c, n)` | Fill memory |
| `memcpy(d, s, n)` | Copy memory |
| `strlen(s)` | Get string length |
| `strcmp(a, b)` | Compare strings |

### Running Programs

```bash
# In DOS/DOSBox
dos32x.com hello.d32x
```

## Comparison with Alternatives

| Feature | Turbo C / Watcom | DJGPP | DOS32X + Modern GCC |
|---------|------------------|-------|------------------|
| C Standard | C89 (1989) | C99 (GCC 4.x era) | C17+ (2017+) |
| GCC Version | N/A | 4.x - 7.x (patched) | Any modern (13.x+) |
| Memory Model | 16-bit, 640KB | 32-bit flat | 32-bit flat (4GB addressable) |
| Runtime Size | Small | Large (~500KB+) | Minimal (~22KB) |
| Cross-compile | No | Complex setup | Simple (`brew install`) |
| Host OS | DOS only | DOS or cross | macOS/Linux/Windows |
| Maintenance | Abandoned | Minimal updates | Standard GCC |
| DPMI Host | N/A | CWSDPMI | CWSDPMI |

### Development Workflow

```
    ┌──────────────────────────────────────────────────────────────────┐
    │                    Development Workflow                          │
    ├──────────────────────────────────────────────────────────────────┤
    │                                                                  │
    │   Your Machine (macOS/Linux/Windows)         DOS / DOSBox        │
    │   ════════════════════════════════           ════════════        │
    │                                                                  │
    │   ┌─────────────┐                                                │
    │   │  mycode.c   │  Write standard C code                         │
    │   └──────┬──────┘                                                │
    │          │                                                       │
    │          ▼                                                       │
    │   ┌─────────────┐                                                │
    │   │ GCC -m32    │  Cross-compile with any modern GCC             │
    │   │ (13.x, etc) │  brew install x86_64-elf-gcc                   │
    │   └──────┬──────┘                                                │
    │          │                                                       │
    │          ▼                                                       │
    │   ┌─────────────┐                                                │
    │   │  mycode.o   │  Standard ELF32 object file                    │
    │   └──────┬──────┘                                                │
    │          │                                                       │
    │          ▼                                                       │
    │   ┌─────────────┐                                                │
    │   │ dos32xpack  │  Convert to DOS32X format                      │
    │   └──────┬──────┘                                                │
    │          │                                                       │
    │          ▼                                                       │
    │   ┌─────────────┐         ┌─────────────┐                        │
    │   │mycode.d32x  │ ──────► │   DOSBox    │  Run in DOS!           │
    │   └─────────────┘         │  dos32x.com │                        │
    │                           └─────────────┘                        │
    │                                                                  │
    └──────────────────────────────────────────────────────────────────┘
```

---

# Technical Details

The following sections describe the internal architecture for those interested in how DOS32X works under the hood.

## System Architecture

```
                            DOS32X System Architecture
    ┌─────────────────────────────────────────────────────────────────────┐
    │                                                                     │
    │   BUILD TIME                          DOS RUNTIME                   │
    │   ══════════                          ═══════════                   │
    │                                                                     │
    │   ┌──────────┐                        ┌─────────────────────────┐   │
    │   │ hello.c  │                        │      DOSBox / DOS       │   │
    │   │(C Source)│                        │                         │   │
    │   └────┬─────┘                        │  ┌───────────────────┐  │   │
    │        │                              │  │   dos32x.com      │  │   │
    │        ▼ x86_64-elf-gcc -m32          │  │  (Real Mode Stub) │  │   │
    │   ┌──────────┐                        │  └─────────┬─────────┘  │   │
    │   │ hello.o  │                        │            │            │   │
    │   │ (ELF32)  │                        │            ▼            │   │
    │   └────┬─────┘                        │  ┌───────────────────┐  │   │
    │        │                              │  │     CWSDPMI       │  │   │
    │        ▼ dos32xpack                      │     (DPMI Host)   │  │   │
    │   ┌──────────┐                        │  └─────────┬─────────┘  │   │
    │   │hello.d32x│ ─────────────────────► │            │            │   │
    │   │(D32X Bin)│                        │            ▼            │   │
    │   └──────────┘                        │  ┌───────────────────┐  │   │
    │                                       │  │  Protected Mode   │  │   │
    │                                       │  │   (32-bit flat)   │  │   │
    │                                       │  └─────────┬─────────┘  │   │
    │                                       │            │            │   │
    │                                       │            ▼            │   │
    │                                       │  ┌───────────────────┐  │   │
    │                                       │  │   RUNTIME.D32X    │  │   │
    │                                       │  │ (loads hello.d32x)│  │   │
    │                                       │  └─────────┬─────────┘  │   │
    │                                       │            │            │   │
    │                                       │            ▼            │   │
    │                                       │  ┌───────────────────┐  │   │
    │                                       │  │   User Program    │  │   │
    │                                       │  │    (_main())      │  │   │
    │                                       │  └───────────────────┘  │   │
    │                                       └─────────────────────────┘   │
    └─────────────────────────────────────────────────────────────────────┘
```

## Two-Stage Loader Architecture

The loader uses a two-stage architecture with SREL (Simple RELocation) format:

```
    ┌─────────────────────────────────────────────────────────────────────┐
    │                      Loader Architecture                            │
    ├─────────────────────────────────────────────────────────────────────┤
    │                                                                     │
    │   dos32xlib.asm        LOADER.SRL           RUNTIME.D32X            │
    │   (16-bit PM)         (SREL format)        (D32X format)            │
    │                       ~2.5KB               ~19KB                    │
    │                                                                     │
    │  ┌─────────────┐     ┌─────────────┐     ┌─────────────┐            │
    │  │ d32_init()  │     │ loader.c    │     │runtime_main │            │
    │  │             │────►│ _start()    │────►│ _runtime_   │            │
    │  │ Load SREL   │     │             │     │   main()    │            │
    │  │ Apply relocs│     │ Load D32X   │     │             │            │
    │  │ Call loader │     │ Apply relocs│     │ Init heap   │            │
    │  └─────────────┘     │ Call runtime│     │ Init DOS buf│            │
    │                      └─────────────┘     │ Ready!      │            │
    │                                          └─────────────┘            │
    │                                                                     │
    │  Benefits:                                                          │
    │  • Only ~2.5KB loader has simple relocations (16-bit offsets)       │
    │  • Full runtime (~19KB) uses D32X format with full relocations      │
    │  • Everything loads at dynamic addresses - no fixed addresses       │
    │  • Lower memory footprint for the fixed-address portion             │
    │                                                                     │
    └─────────────────────────────────────────────────────────────────────┘
```

### Detailed Execution Flow

```
    ┌─────────────────────────────────────────────────────────────────────┐
    │                      Loader Execution Flow                          │
    ├─────────────────────────────────────────────────────────────────────┤
    │                                                                     │
    │  STAGE 1: dos32xlib.asm - 16-BIT PROTECTED MODE                     │
    │  ═══════════════════════════════════════════                        │
    │                                                                     │
    │  ┌─────────────────┐     ┌─────────────────────────────────┐        │
    │  │ d32_init()      │────►│ Detect DPMI, enter PM           │        │
    │  │                 │     │ Allocate flat selectors         │        │
    │  └────────┬────────┘     │ Allocate extended memory        │        │
    │           │              └─────────────────────────────────┘        │
    │           ▼                                                         │
    │  ┌─────────────────┐     ┌─────────────────────────────────┐        │
    │  │ Load LOADER.SRL │────►│ Read file via DOS + DPMI 0x0300 │        │
    │  │                 │     │ Parse SREL header               │        │
    │  │                 │     │ Apply simple 16-bit relocations │        │
    │  └────────┬────────┘     └─────────────────────────────────┘        │
    │           │                                                         │
    │           ▼                                                         │
    │  ┌─────────────────┐     ┌─────────────────────────────────┐        │
    │  │Load RUNTIME.D32X│────►│ Read raw file into memory       │        │
    │  │ (raw file)      │     │ (Loader will parse and relocate)│        │
    │  └────────┬────────┘     └─────────────────────────────────┘        │
    │           │                                                         │
    │           ▼                                                         │
    │  ┌─────────────────┐                                                │
    │  │ Call loader     │────► _start(heap_base, heap_size,              │
    │  │ _start()        │             rt_file_base, rt_file_size)        │
    │  └────────┬────────┘                                                │
    │           │                                                         │
    │  ═════════╪═════════════════════════════════════════════════════    │
    │           │  NOW IN 32-BIT FLAT MODE                                │
    │  ═════════╪═════════════════════════════════════════════════════    │
    │                                                                     │
    │  STAGE 2: loader.c (LOADER.SRL) - 32-BIT FLAT MODE                  │
    │  ════════════════════════════════════════════════                   │
    │                                                                     │
    │  ┌─────────────────┐     ┌─────────────────────────────────┐        │
    │  │ load_d32x()     │────►│ Parse D32X header               │        │
    │  │                 │     │ Allocate code/data/bss          │        │
    │  │                 │     │ Copy sections                   │        │
    │  │                 │     │ Apply D32X relocations          │        │
    │  └────────┬────────┘     └─────────────────────────────────┘        │
    │           │                                                         │
    │           ▼                                                         │
    │  ┌─────────────────┐                                                │
    │  │ Call runtime    │────► _runtime_main(heap, size, cmdline)        │
    │  └────────┬────────┘                                                │
    │           │                                                         │
    │  ═════════╪═════════════════════════════════════════════════════    │
    │                                                                     │
    │  STAGE 3: runtime_main.c (RUNTIME.D32X) - FULL RUNTIME              │
    │  ═══════════════════════════════════════════════════                │
    │                                                                     │
    │  ┌─────────────────┐     ┌─────────────────────────────────┐        │
    │  │ _runtime_main() │────►│ Initialize malloc heap          │        │
    │  │                 │     │ Allocate DOS transfer buffer    │        │
    │  │                 │     │ Ready for library loading!      │        │
    │  └─────────────────┘     └─────────────────────────────────┘        │
    │                                                                     │
    └─────────────────────────────────────────────────────────────────────┘
```

## Memory Layout

```
    ┌────────────────────────────────────────────────────────────────┐
    │                  Protected Mode Memory Map                     │
    ├────────────────────────────────────────────────────────────────┤
    │                                                                │
    │  0x00000000 ┌──────────────────────────────────────────────┐   │
    │             │                                              │   │
    │             │        Real Mode Memory / DOS                │   │
    │             │        (First 1MB - accessible via DPMI)     │   │
    │             │                                              │   │
    │             │   ┌────────────────────────────────────┐     │   │
    │             │   │ Thunk Memory (per library)         │     │   │
    │             │   │ Allocated via DPMI 0x0100          │     │   │
    │             │   │ Contains executable thunk code     │     │   │
    │             │   └────────────────────────────────────┘     │   │
    │             │                                              │   │
    │  0x000FFFFF └──────────────────────────────────────────────┘   │
    │                                                                │
    │  Extended Memory (dynamically allocated via DPMI 0x0501)       │
    │  ════════════════════════════════════════════════════════      │
    │                                                                │
    │  ext_mem    ┌──────────────────────────────────────────────┐   │
    │  (dynamic)  │                                              │   │
    │             │        LOADER.SRL (relocated)                │   │
    │             │        • Code: ~2.5KB                        │   │
    │             │        • Minimal loader with SREL relocs     │   │
    │             │                                              │   │
    │             ├──────────────────────────────────────────────┤   │
    │             │                                              │   │
    │             │        RUNTIME.D32X file (raw)               │   │
    │             │        • Full D32X file loaded by dos32xlib  │   │
    │             │        • Parsed and relocated by loader      │   │
    │             │                                              │   │
    │             ├──────────────────────────────────────────────┤   │
    │             │                                              │   │
    │             │        Heap (for malloc + runtime)           │   │
    │             │                                              │   │
    │             │   ┌────────────────────────────────────┐     │   │
    │             │   │ RUNTIME.D32X (loaded & relocated)  │     │   │
    │             │   │ • Code section (~14KB)             │     │   │
    │             │   │ • Data section (~1.3KB)            │     │   │
    │             │   │ • BSS (zeroed, ~1.8KB)             │     │   │
    │             │   └────────────────────────────────────┘     │   │
    │             │                                              │   │
    │             │   ┌────────────────────────────────────┐     │   │
    │             │   │ Loaded Libraries                   │     │   │
    │             │   │ • mathlib.d32x code + data         │     │   │
    │             │   │ • other loaded .d32x files         │     │   │
    │             │   └────────────────────────────────────┘     │   │
    │             │                                              │   │
    │             │        Free heap space (~14MB)               │   │
    │             │                                              │   │
    │  ~0x01000000└──────────────────────────────────────────────┘   │
    │                                                                │
    │  0x000B8000 ┌──────────────────────────────────────────────┐   │
    │             │  VGA Text Mode Buffer (direct access)        │   │
    │  0x000B8FA0 └──────────────────────────────────────────────┘   │
    │                                                                │
    └────────────────────────────────────────────────────────────────┘
```

## Binary Formats

### D32X Format

The primary binary format for libraries and programs:

```
    ┌────────────────────────────────────────────────────────────────┐
    │                      D32X File Layout                          │
    ├────────────────────────────────────────────────────────────────┤
    │                                                                │
    │  ┌──────────────────────────────────────────────────────────┐  │
    │  │                    HEADER (64 bytes)                     │  │
    │  ├──────────────────────────────────────────────────────────┤  │
    │  │  0x00  Magic: "D32X" (0x58323344)              4 bytes   │  │
    │  │  0x04  Version (1)                            2 bytes    │  │
    │  │  0x06  Flags (reserved)                       2 bytes    │  │
    │  │  0x08  Code offset                            4 bytes    │  │
    │  │  0x0C  Code size                              4 bytes    │  │
    │  │  0x10  Data offset                            4 bytes    │  │
    │  │  0x14  Data size                              4 bytes    │  │
    │  │  0x18  BSS size                               4 bytes    │  │
    │  │  0x1C  Entry point offset                     4 bytes    │  │
    │  │  0x20  Relocation table offset                4 bytes    │  │
    │  │  0x24  Relocation count                       2 bytes    │  │
    │  │  0x26  Export count                           2 bytes    │  │
    │  │  0x28  Export table offset                    4 bytes    │  │
    │  │  0x2C  Import count                           2 bytes    │  │
    │  │  0x30  Import table offset                    4 bytes    │  │
    │  │  0x34  Reserved                              12 bytes    │  │
    │  └──────────────────────────────────────────────────────────┘  │
    │                                                                │
    │  ┌──────────────────────────────────────────────────────────┐  │
    │  │                    CODE SECTION                          │  │
    │  │                    (.text)                               │  │
    │  └──────────────────────────────────────────────────────────┘  │
    │                                                                │
    │  ┌──────────────────────────────────────────────────────────┐  │
    │  │                    DATA SECTION                          │  │
    │  │                    (.data + .rodata)                     │  │
    │  └──────────────────────────────────────────────────────────┘  │
    │                                                                │
    │  ┌──────────────────────────────────────────────────────────┐  │
    │  │                    RELOCATION TABLE                      │  │
    │  │  ┌────────┬──────┬─────────┬────────┬──────────┐         │  │
    │  │  │ Offset │ Type │ Section │ Target │ Reserved │         │  │
    │  │  │4 bytes │1 byte│ 1 byte  │ 1 byte │ 1 byte   │         │  │
    │  │  └────────┴──────┴─────────┴────────┴──────────┘         │  │
    │  │  Type: 1=ABS32  Section: 0=code,1=data  Target: 0/1/2    │  │
    │  └──────────────────────────────────────────────────────────┘  │
    │                                                                │
    │  ┌──────────────────────────────────────────────────────────┐  │
    │  │                    EXPORT TABLE                          │  │
    │  │  ┌────────────┬──────────────┬────────┐                  │  │
    │  │  │ Name (NUL) │ Value offset │ Flags  │                  │  │
    │  │  │ variable   │ 4 bytes      │ 2 bytes│                  │  │
    │  │  └────────────┴──────────────┴────────┘                  │  │
    │  └──────────────────────────────────────────────────────────┘  │
    │                                                                │
    │  ┌──────────────────────────────────────────────────────────┐  │
    │  │                    IMPORT TABLE                          │  │
    │  │  ┌─────────┬─────────────┬──────────┬─────────────────┐  │  │
    │  │  │ Namelen │ Reloc count │Name (NUL)│ Reloc offsets[] │  │  │
    │  │  │ 4 bytes │ 2 bytes     │ variable │ 4 bytes each    │  │  │
    │  │  └─────────┴─────────────┴──────────┴─────────────────┘  │  │
    │  └──────────────────────────────────────────────────────────┘  │
    │                                                                │
    └────────────────────────────────────────────────────────────────┘
```

### SREL Format (Simple RELocation)

A minimal format used only for the bootstrap loader:

```
    ┌─────────────────────────────────────────────────────────────────────┐
    │                      SREL File Format                               │
    ├─────────────────────────────────────────────────────────────────────┤
    │                                                                     │
    │  ┌──────────────────────────────────────────────────────────────┐   │
    │  │                    HEADER (14 bytes)                         │   │
    │  ├──────────────────────────────────────────────────────────────┤   │
    │  │  0x00  Magic: "SREL" (0x4C524553)              4 bytes       │   │
    │  │  0x04  Version (1)                            2 bytes        │   │
    │  │  0x06  Entry offset (from code start)         2 bytes        │   │
    │  │  0x08  Code size                              4 bytes        │   │
    │  │  0x0C  Relocation count                       2 bytes        │   │
    │  └──────────────────────────────────────────────────────────────┘   │
    │                                                                     │
    │  ┌──────────────────────────────────────────────────────────────┐   │
    │  │                 RELOCATION TABLE                             │   │
    │  │  Each entry: 2-byte offset (within code)                     │   │
    │  │  At runtime: add load_base to 32-bit value at offset         │   │
    │  └──────────────────────────────────────────────────────────────┘   │
    │                                                                     │
    │  ┌──────────────────────────────────────────────────────────────┐   │
    │  │                      CODE                                    │   │
    │  │  All sections merged: .text + .rodata + .data                │   │
    │  └──────────────────────────────────────────────────────────────┘   │
    │                                                                     │
    └─────────────────────────────────────────────────────────────────────┘
```

## Thunk Architecture (Library Mode)

The library mode uses a thunk system to allow 16-bit code to call 32-bit functions transparently.

### Dynamic Thunk Architecture

```
    ┌─────────────────────────────────────────────────────────────────────┐
    │                    Dynamic Thunk Architecture                       │
    ├─────────────────────────────────────────────────────────────────────┤
    │                                                                     │
    │   16-bit PM           Thunk Memory         dos32xlib        32-bit  │
    │   (Caller)            (DOS Memory)       Code Segment       Flat    │
    │                                                                     │
    │  ┌──────────┐        ┌─────────────┐    ┌─────────────┐   ┌──────┐  │
    │  │          │        │   Thunk 0   │    │             │   │      │  │
    │  │ caller   │  call  │ ┌─────────┐ │    │ stub_       │   │ math │  │
    │  │  .com    │──far──►│ │mov ax,0 │─┼───►│ dispatch    │   │ lib  │  │
    │  │          │        │ │jmp stub │ │    │      │      │   │.d32x │  │
    │  │          │        │ └─────────┘ │    │      │      │   │      │  │
    │  │          │        ├─────────────┤    │      ▼      │   │      │  │
    │  │          │        │   Thunk 1   │    │ ┌─────────┐ │   │      │  │
    │  │          │        │ ┌─────────┐ │    │ │ lookup  │ │   │      │  │
    │  │          │        │ │mov ax,1 │ │    │ │ target  │ │   │      │  │
    │  │          │        │ │jmp stub │ │    │ └────┬────┘ │   │      │  │
    │  │          │        │ └─────────┘ │    │      │      │   │      │  │
    │  │          │        ├─────────────┤    │      ▼      │   │      │  │
    │  │          │        │   Thunk 2   │    │ ┌─────────┐ │   │      │  │
    │  │          │        │     ...     │    │ │trampoline│───►│add() │  │
    │  │          │        └─────────────┘    │ │ 16→32   │ │   │      │  │
    │  │          │                           │ └────┬────┘ │   │      │  │
    │  │          │◄──────────────────────────┼──────┘      │   │      │  │
    │  │          │        result in AX       │             │   │      │  │
    │  └──────────┘                           └─────────────┘   └──────┘  │
    │                                                                     │
    └─────────────────────────────────────────────────────────────────────┘
```

### Thunk Code Structure

Each thunk is exactly 8 bytes:

```
    ┌─────────────────────────────────────────────────────────────────────┐
    │                     Thunk Code (8 bytes)                            │
    ├─────────────────────────────────────────────────────────────────────┤
    │                                                                     │
    │  Offset   Bytes            Instruction                              │
    │  ──────   ─────────────    ─────────────────────────────────────    │
    │    0      B8 XX XX         mov ax, <callback_index>                 │
    │    3      EA XX XX YY YY   jmp far pm_cs:stub_dispatch              │
    │                                                                     │
    │  Example for callback index 0:                                      │
    │                                                                     │
    │    B8 00 00              mov ax, 0                                  │
    │    EA 6A 09 87 00        jmp far 0087:096A                          │
    │                                                                     │
    │  The thunk:                                                         │
    │    1. Sets AX to the callback index                                 │
    │    2. Far jumps to stub_dispatch in our code segment                │
    │    3. stub_dispatch looks up callback_targets[AX]                   │
    │    4. Calls the 32-bit function via trampoline                      │
    │    5. Returns result to original caller                             │
    │                                                                     │
    └─────────────────────────────────────────────────────────────────────┘
```

### Per-Library Thunk Allocation

```
    ┌─────────────────────────────────────────────────────────────────────┐
    │                   Per-Library Thunk Allocation                      │
    ├─────────────────────────────────────────────────────────────────────┤
    │                                                                     │
    │  d32_load("mathlib.d32x")                                           │
    │  ════════════════════════                                           │
    │                                                                     │
    │       ┌─────────────────┐                                           │
    │       │ rt_load_library │──► Load D32X, apply relocations           │
    │       └────────┬────────┘                                           │
    │                │                                                    │
    │                ▼                                                    │
    │       ┌─────────────────┐                                           │
    │       │rt_get_export_   │──► Returns 13 (mathlib has 13 exports)    │
    │       │   count()       │                                           │
    │       └────────┬────────┘                                           │
    │                │                                                    │
    │                ▼                                                    │
    │       ┌─────────────────┐     ┌───────────────────────────────┐     │
    │       │ Allocate DOS    │────►│ DPMI 0x0100: 13 × 8 = 104 bytes│    │
    │       │ memory          │     │ Returns segment + data selector│    │
    │       └────────┬────────┘     └───────────────────────────────┘     │
    │                │                                                    │
    │                ▼                                                    │
    │       ┌─────────────────┐     ┌───────────────────────────────┐     │
    │       │ Create code     │────►│ DPMI 0x0000: Allocate LDT desc│     │
    │       │ selector        │     │ DPMI 0x0007: Set base address │     │
    │       │                 │     │ DPMI 0x0008: Set limit        │     │
    │       │                 │     │ DPMI 0x0009: Set access rights│     │
    │       │                 │     │   (executable, DPL=3)         │     │
    │       └────────┬────────┘     └───────────────────────────────┘     │
    │                │                                                    │
    │                ▼                                                    │
    │       ┌─────────────────┐                                           │
    │       │ Store in tables │                                           │
    │       │ lib_thunk_sel[] │                                           │
    │       │ lib_thunk_linear│                                           │
    │       └─────────────────┘                                           │
    │                                                                     │
    │  d32_get_func(1, "add")                                             │
    │  ══════════════════════                                             │
    │                                                                     │
    │       ┌─────────────────┐                                           │
    │       │ rt_get_export() │──► Returns addr=0x410330, index=0         │
    │       └────────┬────────┘                                           │
    │                │                                                    │
    │                ▼                                                    │
    │       ┌─────────────────┐     ┌───────────────────────────────┐     │
    │       │ Store in        │────►│ callback_targets[0] = 0x410330│     │
    │       │ callback table  │     └───────────────────────────────┘     │
    │       └────────┬────────┘                                           │
    │                │                                                    │
    │                ▼                                                    │
    │       ┌─────────────────┐     ┌───────────────────────────────┐     │
    │       │ Write thunk     │────►│ thunk_offset = index × 8 = 0  │     │
    │       │ code            │     │                               │     │
    │       │                 │     │ Write at lib_thunk_sel:0:     │     │
    │       │                 │     │   B8 00 00    mov ax, 0       │     │
    │       │                 │     │   EA XX XX    jmp far         │     │
    │       │                 │     │   YY YY       pm_cs:stub_disp │     │
    │       └────────┬────────┘     └───────────────────────────────┘     │
    │                │                                                    │
    │                ▼                                                    │
    │       ┌─────────────────┐                                           │
    │       │ Return callback │──► 00D7:0000 (code_sel:thunk_offset)      │
    │       └─────────────────┘                                           │
    │                                                                     │
    └─────────────────────────────────────────────────────────────────────┘
```

### Callback Target Table

```
    ┌─────────────────────────────────────────────────────────────────────┐
    │                   Callback Target Table                             │
    ├─────────────────────────────────────────────────────────────────────┤
    │                                                                     │
    │  callback_targets[256]           Generated Thunks (per library)     │
    │  ═════════════════════           ══════════════════════════════     │
    │                                                                     │
    │  ┌───────┬─────────────┐         Library 1 (mathlib.d32x)           │
    │  │ Index │   Address   │         ┌────────────────────────┐         │
    │  ├───────┼─────────────┤         │ Offset 0: Thunk for    │         │
    │  │   0   │  0x00410330 │◄────────│   "add" (index 0)      │         │
    │  ├───────┼─────────────┤         ├────────────────────────┤         │
    │  │   1   │  0x00410348 │◄────────│ Offset 8: Thunk for    │         │
    │  ├───────┼─────────────┤         │   "multiply" (index 1) │         │
    │  │   2   │  0x00410360 │◄────────├────────────────────────┤         │
    │  ├───────┼─────────────┤         │ Offset 16: Thunk for   │         │
    │  │  ...  │     ...     │         │   "subtract" (index 2) │         │
    │  ├───────┼─────────────┤         ├────────────────────────┤         │
    │  │  255  │  0x00000000 │         │         ...            │         │
    │  └───────┴─────────────┘         └────────────────────────┘         │
    │                                                                     │
    │  stub_dispatch reads AX (callback index) and looks up the           │
    │  32-bit function address from callback_targets[AX]                  │
    │                                                                     │
    └─────────────────────────────────────────────────────────────────────┘
```

## Mode Switching: 16-bit PM to 32-bit PM

```
    ┌─────────────────────────────────────────────────────────────────────┐
    │                16-bit PM ──► 32-bit PM Mode Switch                  │
    ├─────────────────────────────────────────────────────────────────────┤
    │                                                                     │
    │  call_runtime_func                    trampoline_32_generic         │
    │  (16-bit PM code)                     (32-bit flat code)            │
    │                                                                     │
    │  ┌─────────────────┐                                                │
    │  │ Save SP, SS     │                                                │
    │  └────────┬────────┘                                                │
    │           │                                                         │
    │           ▼                                                         │
    │  ┌─────────────────┐                                                │
    │  │ Switch to flat  │     Stack before o32 retf:                     │
    │  │ DS, ES, SS      │     ┌──────────────────────┐                   │
    │  └────────┬────────┘     │ flat_cs              │ ◄─ ESP            │
    │           │              │ trampoline_linear    │                   │
    │           ▼              │ pm_cs (return sel)   │                   │
    │  ┌─────────────────┐     │ return_linear        │                   │
    │  │ Set up 32-bit   │     │ arg0                 │                   │
    │  │ stack with args │     │ arg1                 │                   │
    │  └────────┬────────┘     │ ...                  │                   │
    │           │              └──────────────────────┘                   │
    │           ▼                                                         │
    │  ┌─────────────────┐                  ┌─────────────────┐           │
    │  │   o32 retf      │═════════════════►│ Now in 32-bit   │           │
    │  │ (pops flat_cs:  │                  │ flat mode       │           │
    │  │  trampoline)    │                  └────────┬────────┘           │
    │  └─────────────────┘                           │                    │
    │                                                ▼                    │
    │                                       ┌─────────────────┐           │
    │                                       │ Save ESI, EDI   │           │
    │                                       │ (return info)   │           │
    │                                       └────────┬────────┘           │
    │                                                │                    │
    │                                                ▼                    │
    │                                       ┌─────────────────┐           │
    │                                       │ call eax        │           │
    │                                       │ (32-bit func)   │           │
    │                                       └────────┬────────┘           │
    │                                                │                    │
    │                                                ▼                    │
    │  ┌─────────────────┐                  ┌─────────────────┐           │
    │  │ Back in 16-bit  │◄════════════════│   o32 retf      │            │
    │  │ PM code         │                  │ (return to PM)  │           │
    │  └────────┬────────┘                  └─────────────────┘           │
    │           │                                                         │
    │           ▼                                                         │
    │  ┌─────────────────┐                                                │
    │  │ Restore SP, SS  │                                                │
    │  │ Result in EAX   │                                                │
    │  └─────────────────┘                                                │
    │                                                                     │
    └─────────────────────────────────────────────────────────────────────┘
```

## Import Resolution (Program Mode)

```
    ┌─────────────────────────────────────────────────────────────────────┐
    │                        Import Resolution                            │
    ├─────────────────────────────────────────────────────────────────────┤
    │                                                                     │
    │  User Code (hello.d32x)              Runtime (RUNTIME.D32X)         │
    │  ═════════════════════              ════════════════════            │
    │                                                                     │
    │  extern int puts(const char *);     int puts(const char *s) {       │
    │                                         dos_puts(s);                │
    │  int _main() {                          return 0;                   │
    │      puts("Hello!");  ─────────────►}                               │
    │      return 0;                                                      │
    │  }                                  runtime_exports[] = {           │
    │                                         {"puts", puts},             │
    │                                         {"malloc", malloc},         │
    │  Import Table:                          ...                         │
    │  ┌────────────────────┐             };                              │
    │  │ "puts"             │                                             │
    │  │ reloc_count: 1     │                                             │
    │  │ relocs: [0x12]     │─────────┐                                   │
    │  └────────────────────┘         │   Resolution Process:             │
    │                                 │   ════════════════════            │
    │                                 │                                   │
    │  Before resolution:             │   1. For each import name         │
    │  ┌────────────────────┐         │   2. Search runtime_exports[]     │
    │  │ ...                │         │   3. Get function address         │
    │  │ 0x12: call -4      │◄────────┘   4. For each reloc offset:       │
    │  │ ...                │                 patch call instruction      │
    │  └────────────────────┘                                             │
    │                                                                     │
    │  After resolution:                                                  │
    │  ┌────────────────────┐                                             │
    │  │ ...                │                                             │
    │  │ 0x12: call 0x1A4   │─────────► puts() in runtime                 │
    │  │ ...                │          (PC-relative offset)               │
    │  └────────────────────┘                                             │
    │                                                                     │
    └─────────────────────────────────────────────────────────────────────┘
```

## Building from Source

### Prerequisites

- **NASM** - Netwide Assembler (for assembly code)
- **x86_64-elf-gcc** - Cross compiler for i386 ELF (via Homebrew: `brew install x86_64-elf-gcc`)
- **DOSBox-X** - For testing (recommended over DOSBox for DPMI support)
- **Python 3** - For test framework
- **uv** - Python package manager

### Build Commands

```bash
# Build everything
make

# Build and run tests
make test

# Run library bridge test
uv run python dosbox/test.py --lib-test

# Run specific test in visible mode
uv run python dosbox/test.py --visible hello.d32x

# Clean build
make clean
```

### Output Files

```
build/
├── dos32x.com       # Real-mode loader stub (program mode)
├── dos32xpack       # ELF to D32X converter (host tool)
├── srelpack         # ELF to SREL converter (host tool)
├── LOADER.SRL       # Minimal loader (SREL format, ~2.5KB)
├── RUNTIME.D32X     # Full runtime (D32X format, ~19KB)
├── dos32xlib.obj    # Linkable library for caller programs
├── caller.com       # Example library mode caller
├── mathlib.d32x     # Example 32-bit library
├── hello.d32x       # Example user program
└── vdump.com        # Video buffer capture utility
```

## Project Structure

```
d32/
├── README.md              # This file
├── Makefile               # Build system
├── include/
│   ├── d32.h              # D32X format structures
│   ├── srel.h             # SREL format structures
│   ├── d32defs.inc        # NASM constants
│   └── debug.h            # Debug macros for C code
├── rt/
│   ├── rmstub.asm         # Real-mode stub (program mode loader)
│   ├── dos32xlib.asm      # Library mode bridge (loads SREL + D32X)
│   ├── loader.c           # Minimal loader (compiled to SREL)
│   ├── loader.ld          # Linker script for SREL loader
│   ├── runtime_main.c     # Runtime entry point
│   ├── runtime.ld         # Linker script for DOS32X runtime
│   ├── dossys.c           # DOS syscall wrappers
│   ├── dossys_asm.asm     # Low-level DOS/video assembly
│   ├── debug16.asm        # 16-bit debug routines
│   ├── debug32.asm        # 32-bit debug routines
│   └── thunk.asm          # Callback thunk management
├── libc/
│   ├── stdio.c            # printf, puts, etc.
│   ├── string.c           # memset, memcpy, strlen, etc.
│   └── malloc.c           # Memory allocator
├── tools/
│   ├── dos32xpack.c       # ELF to D32X converter
│   └── srelpack.c         # ELF to SREL converter
├── examples/
│   ├── hello.c            # Hello world example
│   ├── simple.c           # Minimal test
│   ├── caller.asm         # Library mode example
│   └── mathlib.c          # Example DOS32X library
└── dosbox/
    ├── test.py            # Test framework
    ├── dosbox.conf        # DOSBox configuration
    ├── dosbox-x.conf      # DOSBox-X configuration
    └── vdump.asm          # Video buffer capture
```

## DPMI Services Reference

```
    ┌─────────────────────────────────────────────────────────────────────┐
    │                      DPMI Services Reference                        │
    ├─────────────────────────────────────────────────────────────────────┤
    │                                                                     │
    │  Mode Detection & Entry                                             │
    │  ──────────────────────                                             │
    │  INT 2Fh AX=1687h     Get DPMI entry point and version info         │
    │  CALL dpmi_entry      Switch from real mode to protected mode       │
    │                                                                     │
    │  Descriptor Management                                              │
    │  ─────────────────────                                              │
    │  INT 31h AX=0000h     Allocate LDT descriptor(s)                    │
    │  INT 31h AX=0001h     Free LDT descriptor                           │
    │  INT 31h AX=0007h     Set segment base address                      │
    │  INT 31h AX=0008h     Set segment limit                             │
    │  INT 31h AX=0009h     Set descriptor access rights                  │
    │  INT 31h AX=000Ah     Create alias descriptor (data→data)           │
    │                                                                     │
    │  Memory Management                                                  │
    │  ─────────────────                                                  │
    │  INT 31h AX=0100h     Allocate DOS memory block (< 1MB)             │
    │  INT 31h AX=0101h     Free DOS memory block                         │
    │  INT 31h AX=0501h     Allocate memory block (extended memory)       │
    │                                                                     │
    │  Real Mode Interface                                                │
    │  ───────────────────                                                │
    │  INT 31h AX=0300h     Simulate real mode interrupt                  │
    │                       (used for DOS file I/O from PM)               │
    │                                                                     │
    └─────────────────────────────────────────────────────────────────────┘
```

| INT | AX | Description |
|-----|------|-------------|
| 2Fh | 1687h | Get DPMI entry point |
| 31h | 0000h | Allocate LDT descriptor |
| 31h | 0001h | Free LDT descriptor |
| 31h | 0007h | Set segment base address |
| 31h | 0008h | Set segment limit |
| 31h | 0009h | Set descriptor access rights |
| 31h | 000Ah | Create alias descriptor |
| 31h | 0100h | Allocate DOS memory block |
| 31h | 0101h | Free DOS memory block |
| 31h | 0300h | Simulate real mode interrupt |
| 31h | 0501h | Allocate memory block |

## Debugging

### Serial Port Logging

DOS32X supports debugging via COM1 serial port output. In DOSBox-X:

```ini
[serial]
serial1=file:serial_debug.log
```

Debug output includes:
- DPMI initialization steps
- File loading progress  
- Mode switching events
- Thunk generation details

### Debug Macros

In 16-bit assembly (`debug16.asm`):
```asm
DEBUG_PUTS msg_hello     ; Print string to serial
DEBUG_PUTC 'X'          ; Print character
DEBUG_HEX16 ax          ; Print 16-bit hex value
DEBUG_CRLF              ; Print newline
```

In 32-bit C (`debug.h`):
```c
DEBUG_PUTS("Hello");
DEBUG_HEX32(value);
DEBUG_MARKER('X', value);
```

### Video Buffer Capture

The `vdump.com` utility captures the text-mode screen to a file:
```
VDUMP OUTPUT.TXT
```

## Known Issues & Limitations

1. **DOSBox DPMI Compatibility**
   - Use DOSBox-X for better DPMI support
   - CWSDPMI swap file warning is benign

2. **printf with format specifiers**
   - Complex printf formats may crash
   - Workaround: Use `puts()` for string output

3. **Maximum Libraries**
   - Up to 16 libraries can be loaded simultaneously
   - Up to 256 total callback slots

## License

MIT License - See LICENSE file for details.

## References

- [DPMI Specification](http://www.delorie.com/djgpp/doc/dpmi/)
- [CWSDPMI](http://sandmann.dotster.com/cwsdpmi/)
- [ELF Format](https://refspecs.linuxfoundation.org/elf/elf.pdf)
- [Intel 80386 Programmer's Reference](https://css.csail.mit.edu/6.858/2014/readings/i386.pdf)
