# D32 - DOS 32-bit Protected Mode Loader & Library Bridge

A DPMI-based system for loading and executing 32-bit C code in DOS protected mode.
D32 acts as a bridge allowing real-mode DOS programs to load and call 32-bit library functions.

## Overview

D32 provides a complete toolchain for running 32-bit programs in DOS:
- **d32pack**: Converts ELF object files to the D32 binary format
- **d32load.com**: Real-mode stub that initializes DPMI and loads the runtime
- **RUNTIME.D32**: Protected-mode runtime that loads user programs
- **RUNTIME.BIN**: Fixed-address flat binary runtime (new library architecture)
- **d32lib.obj**: Linkable 16-bit library for real-mode callers
- **mathlib.d32**: Example 32-bit library with exported functions

## Two Usage Modes

### 1. Program Mode (Original)
Load and run complete 32-bit programs:
```
d32load.com hello.d32
```

### 2. Library Mode (New)
Load 32-bit libraries from real-mode programs and call their exported functions:
```asm
%include "d32lib.inc"

start:
    call d32_init           ; Initialize D32 (enters PM, loads runtime)
    
    mov dx, lib_name
    call d32_load           ; Load MATHLIB.D32 -> AX = handle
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

lib_name:  db "MATHLIB.D32", 0
func_name: db "add", 0
```

```
┌─────────────────────────────────────────────────────────────────────────┐
│                         D32 System Architecture                         │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                         │
│   ┌──────────────┐      ┌──────────────┐      ┌──────────────┐         │
│   │   hello.c    │      │   hello.o    │      │  hello.d32   │         │
│   │  (C source)  │─────▶│   (ELF32)    │─────▶│  (D32 bin)   │         │
│   └──────────────┘ gcc  └──────────────┘ d32  └──────────────┘         │
│                                           pack                          │
│                                                      │                  │
│                                                      ▼                  │
│   ┌─────────────────────────────────────────────────────────────────┐  │
│   │                        DOSBox / Real DOS                         │  │
│   │  ┌─────────────────────────────────────────────────────────────┐│  │
│   │  │ d32load.com (Real Mode)                                     ││  │
│   │  │  • Initialize DPMI                                          ││  │
│   │  │  • Switch to protected mode                                 ││  │
│   │  │  • Load RUNTIME.D32                                         ││  │
│   │  │  • Apply relocations                                        ││  │
│   │  │  • Jump to runtime                                          ││  │
│   │  └──────────────────────────┬──────────────────────────────────┘│  │
│   │                             ▼                                    │  │
│   │  ┌─────────────────────────────────────────────────────────────┐│  │
│   │  │ RUNTIME.D32 (32-bit Protected Mode)                         ││  │
│   │  │  • Parse command line for user D32 file                     ││  │
│   │  │  • Load user D32 into memory                                ││  │
│   │  │  • Apply relocations                                        ││  │
│   │  │  • Resolve imports against runtime exports                  ││  │
│   │  │  • Call user's _main()                                      ││  │
│   │  │                                                             ││  │
│   │  │  Provides: printf, puts, malloc, free, memset, memcpy...    ││  │
│   │  └──────────────────────────┬──────────────────────────────────┘│  │
│   │                             ▼                                    │  │
│   │  ┌─────────────────────────────────────────────────────────────┐│  │
│   │  │ hello.d32 (User Program)                                    ││  │
│   │  │  • Runs in flat 32-bit memory model                         ││  │
│   │  │  • Imports resolved to runtime functions                    ││  │
│   │  │  • Returns exit code to runtime                             ││  │
│   │  └─────────────────────────────────────────────────────────────┘│  │
│   └─────────────────────────────────────────────────────────────────┘  │
└─────────────────────────────────────────────────────────────────────────┘
```

## D32 Binary Format

The D32 format is a simple relocatable binary format designed for 32-bit code:

```
┌────────────────────────────────────────────────────────────────┐
│                      D32 File Layout                           │
├────────────────────────────────────────────────────────────────┤
│                                                                │
│  Offset    Size    Field                                       │
│  ──────────────────────────────────────────────────────────── │
│  0x00      4       Magic: "D32!" (0x21323344)                  │
│  0x04      2       Version (1)                                 │
│  0x06      2       Flags (reserved)                            │
│  0x08      4       Code offset                                 │
│  0x0C      4       Code size                                   │
│  0x10      4       Data offset                                 │
│  0x14      4       Data size                                   │
│  0x18      4       BSS size                                    │
│  0x1C      4       Entry point offset                          │
│  0x20      4       Relocation table offset                     │
│  0x24      2       Relocation count                            │
│  0x26      2       Export count                                │
│  0x28      4       Export table offset                         │
│  0x2C      2       Import count                                │
│  0x30      4       Import table offset                         │
│  0x34      12      Reserved                                    │
│  ──────────────────────────────────────────────────────────── │
│  0x40      ...     Code section                                │
│  ...       ...     Data section (.data + .rodata)              │
│  ...       ...     Relocation table                            │
│  ...       ...     Export table                                │
│  ...       ...     Import table                                │
│                                                                │
└────────────────────────────────────────────────────────────────┘

Relocation Entry (8 bytes):
┌────────┬──────┬─────────┬────────┬──────────┐
│ Offset │ Type │ Section │ Target │ Reserved │
│ 4 bytes│1 byte│ 1 byte  │ 1 byte │ 1 byte   │
└────────┴──────┴─────────┴────────┴──────────┘

  Type:    1 = ABS32 (add base address to value)
  Section: 0 = code, 1 = data (where the patch is)
  Target:  0 = code, 1 = data, 2 = BSS (what base to add)

Export Entry (variable size):
┌────────────┬──────────────┬────────────┐
│ Name (NUL) │ Value offset │ Flags      │
│ variable   │ 4 bytes      │ 2 bytes    │
└────────────┴──────────────┴────────────┘

Import Entry (variable size):
┌─────────┬─────────────┬──────────────────┬─────────────────┐
│ Namelen │ Reloc count │ Name (NUL)       │ Reloc offsets[] │
│ 4 bytes │ 2 bytes     │ variable         │ 4 bytes each    │
└─────────┴─────────────┴──────────────────┴─────────────────┘
```

## Memory Layout

After loading, memory is organized as follows:

```
┌────────────────────────────────────────────────────────────────┐
│                  Protected Mode Memory Map                      │
├────────────────────────────────────────────────────────────────┤
│                                                                │
│  0x00000000 ┌──────────────────────────────────────────────┐   │
│             │ Real mode memory / DOS                        │   │
│             │ (First 1MB - accessible via DPMI)            │   │
│  0x000FFFFF └──────────────────────────────────────────────┘   │
│                                                                │
│  0x00100000 ┌──────────────────────────────────────────────┐   │
│             │ Extended memory (allocated via DPMI)          │   │
│             │                                               │   │
│             │  ┌────────────────────────────────────────┐   │   │
│             │  │ RUNTIME.D32                            │   │   │
│  heap_base  │  │  • Code section                        │   │   │
│             │  │  • Data section                        │   │   │
│             │  │  • BSS (zeroed)                        │   │   │
│             │  └────────────────────────────────────────┘   │   │
│             │                                               │   │
│             │  ┌────────────────────────────────────────┐   │   │
│             │  │ User D32 (hello.d32)                   │   │   │
│             │  │  • Code section                        │   │   │
│             │  │  • Data section                        │   │   │
│             │  │  • BSS (zeroed)                        │   │   │
│             │  └────────────────────────────────────────┘   │   │
│             │                                               │   │
│             │  ┌────────────────────────────────────────┐   │   │
│             │  │ Heap (for malloc)                      │   │   │
│             │  │  • Managed by dlmalloc-style allocator │   │   │
│             │  └────────────────────────────────────────┘   │   │
│             │                                               │   │
│  heap_end   └──────────────────────────────────────────────┘   │
│                                                                │
│  0xB8000    ┌──────────────────────────────────────────────┐   │
│             │ VGA text mode buffer (direct access)          │   │
│  0xB8FA0    └──────────────────────────────────────────────┘   │
│                                                                │
└────────────────────────────────────────────────────────────────┘
```

## Two-Stage Loader Architecture

```
┌─────────────────────────────────────────────────────────────────────────┐
│                      Loader Execution Flow                              │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                         │
│  STAGE 1: rmstub.asm (d32load.com)                                      │
│  ════════════════════════════════════                                   │
│                                                                         │
│  ┌─────────────┐                                                        │
│  │ Real Mode   │                                                        │
│  │ Entry (COM) │                                                        │
│  └──────┬──────┘                                                        │
│         │                                                               │
│         ▼                                                               │
│  ┌─────────────────────┐     ┌─────────────────────┐                   │
│  │ Parse command line  │────▶│ Get D32 filename    │                   │
│  └─────────────────────┘     └──────────┬──────────┘                   │
│                                         │                               │
│         ┌───────────────────────────────┘                               │
│         ▼                                                               │
│  ┌─────────────────────┐     ┌─────────────────────┐                   │
│  │ Shrink memory block │────▶│ Free conventional   │                   │
│  │ (INT 21h AH=4Ah)    │     │ memory for DPMI     │                   │
│  └─────────────────────┘     └──────────┬──────────┘                   │
│                                         │                               │
│         ┌───────────────────────────────┘                               │
│         ▼                                                               │
│  ┌─────────────────────┐     ┌─────────────────────┐                   │
│  │ Initialize DPMI     │────▶│ Get DPMI entry point│                   │
│  │ (INT 2Fh AX=1687h)  │     │ Allocate private    │                   │
│  └─────────────────────┘     │ data area           │                   │
│                              └──────────┬──────────┘                   │
│         ┌───────────────────────────────┘                               │
│         ▼                                                               │
│  ┌─────────────────────┐                                               │
│  │ Switch to Protected │  ◄── DPMI entry point called                  │
│  │ Mode (16-bit first) │                                               │
│  └──────────┬──────────┘                                               │
│             │                                                           │
│  ═══════════╪═══════════════════════════════════════════════════════   │
│             │  NOW IN PROTECTED MODE                                    │
│  ═══════════╪═══════════════════════════════════════════════════════   │
│             ▼                                                           │
│  ┌─────────────────────┐     ┌─────────────────────┐                   │
│  │ Set up 32-bit       │────▶│ Create code/data    │                   │
│  │ selectors           │     │ segments with       │                   │
│  │ (INT 31h)           │     │ base=0, limit=4GB   │                   │
│  └─────────────────────┘     └──────────┬──────────┘                   │
│                                         │                               │
│         ┌───────────────────────────────┘                               │
│         ▼                                                               │
│  ┌─────────────────────┐     ┌─────────────────────┐                   │
│  │ Allocate extended   │────▶│ Get ~14MB heap      │                   │
│  │ memory              │     │ for runtime + user  │                   │
│  │ (INT 31h AX=0501h)  │     │ code + malloc       │                   │
│  └─────────────────────┘     └──────────┬──────────┘                   │
│                                         │                               │
│         ┌───────────────────────────────┘                               │
│         ▼                                                               │
│  ┌─────────────────────┐     ┌─────────────────────┐                   │
│  │ Load RUNTIME.D32    │────▶│ Read via DOS        │                   │
│  │ from disk           │     │ (INT 21h + xfer buf)│                   │
│  └─────────────────────┘     └──────────┬──────────┘                   │
│                                         │                               │
│         ┌───────────────────────────────┘                               │
│         ▼                                                               │
│  ┌─────────────────────┐     ┌─────────────────────┐                   │
│  │ Apply relocations   │────▶│ Add code/data base  │                   │
│  │ to RUNTIME.D32      │     │ to each reloc site  │                   │
│  └─────────────────────┘     └──────────┬──────────┘                   │
│                                         │                               │
│         ┌───────────────────────────────┘                               │
│         ▼                                                               │
│  ┌─────────────────────┐                                               │
│  │ Call runtime entry  │────▶ _runtime_main(heap_base, heap_size, cmd) │
│  │ point               │                                               │
│  └─────────────────────┘                                               │
│                                                                         │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                         │
│  STAGE 2: runtime_main.c (RUNTIME.D32)                                  │
│  ══════════════════════════════════════                                 │
│                                                                         │
│  ┌─────────────────────┐                                                │
│  │ _runtime_main()     │                                                │
│  │ entry point         │                                                │
│  └──────────┬──────────┘                                                │
│             │                                                           │
│             ▼                                                           │
│  ┌─────────────────────┐     ┌─────────────────────┐                   │
│  │ Initialize heap     │────▶│ Set up malloc       │                   │
│  │ for malloc/free     │     │ free list           │                   │
│  └─────────────────────┘     └──────────┬──────────┘                   │
│                                         │                               │
│         ┌───────────────────────────────┘                               │
│         ▼                                                               │
│  ┌─────────────────────┐     ┌─────────────────────┐                   │
│  │ Parse command line  │────▶│ Extract user D32    │                   │
│  │ for filename        │     │ filename            │                   │
│  └─────────────────────┘     └──────────┬──────────┘                   │
│                                         │                               │
│         ┌───────────────────────────────┘                               │
│         ▼                                                               │
│  ┌─────────────────────┐     ┌─────────────────────┐                   │
│  │ Load user D32       │────▶│ Read header, code,  │                   │
│  │ from disk           │     │ data sections       │                   │
│  └─────────────────────┘     └──────────┬──────────┘                   │
│                                         │                               │
│         ┌───────────────────────────────┘                               │
│         ▼                                                               │
│  ┌─────────────────────┐     ┌─────────────────────┐                   │
│  │ Apply relocations   │────▶│ Patch code/data     │                   │
│  │ to user D32         │     │ with base addresses │                   │
│  └─────────────────────┘     └──────────┬──────────┘                   │
│                                         │                               │
│         ┌───────────────────────────────┘                               │
│         ▼                                                               │
│  ┌─────────────────────┐     ┌─────────────────────┐                   │
│  │ Resolve imports     │────▶│ Look up each import │                   │
│  │                     │     │ in runtime_exports  │                   │
│  │                     │     │ table, patch call   │                   │
│  │                     │     │ sites               │                   │
│  └─────────────────────┘     └──────────┬──────────┘                   │
│                                         │                               │
│         ┌───────────────────────────────┘                               │
│         ▼                                                               │
│  ┌─────────────────────┐                                               │
│  │ Call user _main()   │────▶ User program runs                        │
│  └──────────┬──────────┘                                               │
│             │                                                           │
│             ▼                                                           │
│  ┌─────────────────────┐                                                │
│  │ Return exit code    │────▶ Back to DOS                              │
│  │ to DOS              │                                                │
│  └─────────────────────┘                                                │
│                                                                         │
└─────────────────────────────────────────────────────────────────────────┘
```

## Import Resolution

User programs can import functions from the runtime:

```
┌─────────────────────────────────────────────────────────────────────────┐
│                        Import Resolution                                │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                         │
│  User Code (hello.d32)              Runtime (RUNTIME.D32)               │
│  ─────────────────────              ────────────────────                │
│                                                                         │
│  extern int puts(const char *);     int puts(const char *s) {           │
│                                         dos_puts(s);                    │
│  int _main() {                          return 0;                       │
│      puts("Hello!");  ───────────▶  }                                   │
│      return 0;                                                          │
│  }                                  runtime_exports[] = {               │
│                                         {"puts", puts},                 │
│                                         {"malloc", malloc},             │
│                                         ...                             │
│  Import Table:                      };                                  │
│  ┌────────────────────┐                                                 │
│  │ "puts"             │                                                 │
│  │ reloc_count: 1     │             Resolution Process:                 │
│  │ relocs: [0x12]     │─────────┐   ═══════════════════                 │
│  └────────────────────┘         │                                       │
│                                 │   1. For each import name             │
│  Before resolution:             │   2. Search runtime_exports[]         │
│  ┌────────────────────┐         │   3. Get function address             │
│  │ ...                │         │   4. For each reloc offset:           │
│  │ 0x12: call -4      │◄────────┘      patch call instruction           │
│  │ ...                │                                                 │
│  └────────────────────┘                                                 │
│                                                                         │
│  After resolution:                                                      │
│  ┌────────────────────┐                                                 │
│  │ ...                │                                                 │
│  │ 0x12: call 0x1A4   │─────────▶ puts() in runtime                     │
│  │ ...                │          (PC-relative offset)                   │
│  └────────────────────┘                                                 │
│                                                                         │
└─────────────────────────────────────────────────────────────────────────┘
```

## Building

### Prerequisites

- **NASM** - Netwide Assembler (for assembly code)
- **x86_64-elf-gcc** - Cross compiler for i386 ELF (via Homebrew: `brew install x86_64-elf-gcc`)
- **DOSBox** - For testing (optional)
- **Python 3** - For test framework

### Build Commands

```bash
# Build everything
make

# Build and run tests
make test

# Run specific test in visible mode
python3 dosbox/test.py --visible hello.d32

# Clean build
make clean
```

### Output Files

```
build/
├── d32load.com     # Real-mode loader stub
├── d32pack         # ELF to D32 converter (host tool)
├── RUNTIME.D32     # Protected-mode runtime
├── hello.d32       # Example user program
├── simple.d32      # Minimal test program
└── vdump.com       # Video buffer capture utility
```

## Writing D32 Programs

### Example Program

```c
/* hello.c - D32 Hello World */

/* Import runtime functions */
extern int puts(const char *s);
extern void *malloc(unsigned int size);
extern void free(void *ptr);

/* Entry point - called by runtime */
int _main(void) {
    puts("Hello from D32!");
    
    void *ptr = malloc(1024);
    if (ptr) {
        puts("Allocated memory!");
        free(ptr);
    }
    
    return 0;  /* Exit code */
}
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

### Compiling User Programs

```bash
# Compile to object file
x86_64-elf-gcc -m32 -march=i386 -ffreestanding -nostdlib \
    -fno-pic -fno-stack-protector -fno-jump-tables \
    -c hello.c -o hello.o

# Convert to D32 format
./build/d32pack hello.o -o hello.d32 -e _main
```

## Running in DOSBox

```bash
# Manual execution in DOSBox
C:\> d32load.com hello.d32

# Or use the test framework
python3 dosbox/test.py hello.d32
```

## Project Structure

```
d32/
├── README.md              # This file
├── Makefile               # Build system
├── include/
│   ├── d32.h              # D32 format structures
│   └── d32defs.inc        # NASM constants
├── rt/
│   ├── rmstub.asm         # Real-mode stub (Stage 1)
│   ├── runtime_main.c     # Runtime entry point (Stage 2)
│   ├── runtime.ld         # Linker script for runtime
│   ├── dossys.c           # DOS syscall wrappers
│   └── dossys_asm.asm     # Low-level DOS/video assembly
├── libc/
│   ├── stdio.c            # printf, puts, etc.
│   ├── string.c           # memset, memcpy, strlen, etc.
│   └── malloc.c           # Memory allocator
├── tools/
│   └── d32pack.c          # ELF to D32 converter
├── examples/
│   ├── hello.c            # Hello world example
│   └── simple.c           # Minimal test
└── dosbox/
    ├── test.py            # Test framework
    ├── dosbox.conf        # DOSBox configuration
    └── vdump.asm          # Video buffer capture
```

## Library Mode Architecture

The library mode allows real-mode programs to call 32-bit functions:

```
┌─────────────────────────────────────────────────────────────────────────┐
│                    Library Mode Architecture                            │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                         │
│  Real Mode (16-bit)                    Protected Mode (32-bit)          │
│  ─────────────────────                 ─────────────────────            │
│                                                                         │
│  ┌──────────────────┐                  ┌──────────────────────────┐    │
│  │ caller.com       │                  │ RUNTIME.BIN @ 0x400000   │    │
│  │                  │                  │                          │    │
│  │ d32_init() ──────────────────────▶ │ _start()                 │    │
│  │                  │  DPMI entry     │   - Initialize heap      │    │
│  │                  │                  │   - Setup library table  │    │
│  │ d32_load() ─────────────────────▶  │                          │    │
│  │                  │  INT D3h/API    │ rt_load_library()        │    │
│  │                  │                  │   - Load D32 file        │    │
│  │                  │                  │   - Apply relocations    │    │
│  │                  │                  │   - Resolve imports      │    │
│  │                  │                  │                          │    │
│  │ d32_get_func() ────────────────▶   │ rt_get_export()          │    │
│  │   returns ◀─────────────────────── │   - Find export          │    │
│  │   callback addr                    │                          │    │
│  │                  │                  │ rt_alloc_callback()      │    │
│  │ call far [cb] ──────────────────▶  │   - DPMI 0x0303          │    │
│  │   result ◀──────────────────────── │   - Returns RM callback  │    │
│  │                  │                  │                          │    │
│  │                  │  ┌────────────┐ │ ┌────────────────────┐   │    │
│  │                  │  │ callback   │ │ │ mathlib.d32        │   │    │
│  │                  │  │ thunk      │─┼▶│ add(a,b)           │   │    │
│  │                  │  │ marshals   │ │ │ multiply(a,b)      │   │    │
│  │                  │  │ args 16→32 │ │ │ ...                │   │    │
│  │                  │  └────────────┘ │ └────────────────────┘   │    │
│  └──────────────────┘                  └──────────────────────────┘    │
│                                                                         │
└─────────────────────────────────────────────────────────────────────────┘
```

### Creating a D32 Library

```c
/* mathlib.c - Example D32 Library */
#include <stdint.h>

/* Export these functions (no _main needed) */
int32_t add(int32_t a, int32_t b) {
    return a + b;
}

int32_t multiply(int32_t a, int32_t b) {
    return a * b;
}
```

Build as library (no entry point):
```bash
x86_64-elf-gcc -m32 -ffreestanding -nostdlib -c mathlib.c -o mathlib.o
./build/d32pack mathlib.o -o mathlib.d32 -l  # -l = library mode
```

### d32lib API Functions

| Function | Description |
|----------|-------------|
| `d32_init` | Initialize D32 runtime (enters PM) |
| `d32_load(filename)` | Load D32 library, returns handle |
| `d32_get_func(handle, name)` | Get callable address for export |
| `d32_unload(handle)` | Unload library |
| `d32_exit` | Clean up D32 |

## Known Issues

1. **DOSBox DPMI Compatibility**
   - CWSDPMI shows "Protected mode not accessible" in DOSBox/DOSBox-X
   - This is a DOSBox emulation limitation
   - For testing, use QEMU with FreeDOS or real DOS hardware

2. **printf with format specifiers crashes**
   - `printf("value=%d", x)` causes a page fault
   - Root cause: Static digit arrays have relocation issues
   - Workaround: Use `puts()` for string output

3. **Exit code detection unreliable**
   - Test framework sometimes fails to capture exit code
   - Programs run correctly but test reports failure

## Technical Details

### DPMI Services Used

| INT | AX | Description |
|-----|------|-------------|
| 2Fh | 1687h | Get DPMI entry point |
| 31h | 0000h | Allocate LDT descriptor |
| 31h | 0007h | Set segment base address |
| 31h | 0008h | Set segment limit |
| 31h | 0009h | Set descriptor access rights |
| 31h | 0100h | Allocate DOS memory block |
| 31h | 0300h | Simulate real mode interrupt |
| 31h | 0501h | Allocate memory block |

### Relocation Processing

```
For each relocation entry:
  1. Read offset, section, target from reloc table
  2. Calculate patch address:
     - If section=0 (code): patch_addr = code_base + offset
     - If section=1 (data): patch_addr = data_base + offset
  3. Read current value at patch_addr
  4. Add appropriate base:
     - If target=0 (code): new_value = old_value + code_base
     - If target=1 (data): new_value = old_value + data_base
     - If target=2 (BSS):  new_value = old_value + bss_base
  5. Write new_value to patch_addr
```

## License

MIT License - See LICENSE file for details.

## References

- [DPMI Specification](http://www.delorie.com/djgpp/doc/dpmi/)
- [CWSDPMI](http://sandmann.dotster.com/cwsdpmi/)
- [ELF Format](https://refspecs.linuxfoundation.org/elf/elf.pdf)
