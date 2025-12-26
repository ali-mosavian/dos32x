# D32 - DOS 32-bit Protected Mode Loader & Library Bridge

A DPMI-based system for loading and executing 32-bit C code in DOS protected mode.
D32 acts as a bridge allowing real-mode DOS programs to load and call 32-bit library functions.

## Architecture Overview

```mermaid
flowchart TB
    subgraph "Build Time"
        C[("hello.c\n(C Source)")] --> GCC["x86_64-elf-gcc\n-m32"]
        GCC --> ELF[("hello.o\n(ELF32)")]
        ELF --> D32PACK["d32pack"]
        D32PACK --> D32[("hello.d32\n(D32 Binary)")]
    end

    subgraph "DOS Runtime"
        D32 --> LOADER["d32load.com\n(Real Mode Stub)"]
        LOADER --> DPMI["DPMI Host\n(CWSDPMI)"]
        DPMI --> PM["Protected Mode"]
        PM --> RUNTIME["RUNTIME.D32"]
        RUNTIME --> USER["User Program"]
    end

    style C fill:#e1f5fe
    style D32 fill:#c8e6c9
    style PM fill:#fff3e0
    style USER fill:#f3e5f5
```

## Two Usage Modes

### Mode 1: Program Mode (Original)

Load and run complete 32-bit programs directly:

```mermaid
sequenceDiagram
    participant DOS as DOS Shell
    participant Loader as d32load.com
    participant DPMI as CWSDPMI
    participant Runtime as RUNTIME.D32
    participant User as hello.d32

    DOS->>Loader: d32load.com hello.d32
    Loader->>DPMI: Initialize DPMI
    DPMI-->>Loader: PM Entry Point
    Loader->>Loader: Switch to Protected Mode
    Loader->>Runtime: Load & Execute
    Runtime->>User: Load, Relocate, Call _main()
    User-->>Runtime: Return exit code
    Runtime-->>DOS: Exit to DOS
```

```bash
d32load.com hello.d32
```

### Mode 2: Library Mode (New)

Load 32-bit libraries from real-mode programs and call their exported functions:

```mermaid
sequenceDiagram
    participant App as caller.com
    participant D32Lib as d32lib
    participant Runtime as RUNTIME.BIN
    participant MathLib as mathlib.d32

    App->>D32Lib: d32_init()
    D32Lib->>Runtime: Load & Initialize
    Runtime-->>D32Lib: Ready

    App->>D32Lib: d32_load("MATHLIB.D32")
    D32Lib->>Runtime: rt_load_library()
    Runtime->>MathLib: Load, Relocate
    Runtime-->>D32Lib: handle=1

    App->>D32Lib: d32_get_func(1, "add")
    D32Lib->>Runtime: rt_get_export()
    D32Lib->>D32Lib: Generate Thunk
    D32Lib-->>App: callback 00D7:0000

    App->>App: call far [callback]
    Note over App,MathLib: Thunk dispatches to 32-bit function
    MathLib-->>App: result in AX
```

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

## Memory Layout

```mermaid
block-beta
    columns 1
    
    block:realmode["Real Mode Memory (< 1MB)"]
        columns 3
        dos["DOS & TSRs\n0x00000-0x9FFFF"]
        video["Video Memory\n0xA0000-0xBFFFF"]
        bios["BIOS\n0xC0000-0xFFFFF"]
    end

    space
    
    block:extended["Extended Memory (> 1MB)"]
        columns 1
        runtime["RUNTIME.BIN @ 0x400000\n(~15KB)"]
        libraries["Loaded Libraries\n(mathlib.d32, etc.)"]
        heap["Heap Memory\n(malloc/free)\n~11MB"]
        stack["Stack\n(grows down)"]
    end

    style realmode fill:#ffecb3
    style extended fill:#c8e6c9
    style runtime fill:#bbdefb
    style libraries fill:#e1bee7
    style heap fill:#c5cae9
```

### Detailed Memory Map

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
│  0x00400000 ┌──────────────────────────────────────────────┐   │
│             │ RUNTIME.BIN (flat binary)                     │   │
│             │  • Code section (~14KB)                       │   │
│             │  • Data section (~1.3KB)                      │   │
│             │  • BSS (zeroed, ~1.8KB)                       │   │
│  0x00404000 └──────────────────────────────────────────────┘   │
│                                                                │
│  0x00500000 ┌──────────────────────────────────────────────┐   │
│             │ Loaded Libraries                              │   │
│             │  • mathlib.d32 code + data                   │   │
│             │  • other loaded .d32 files                   │   │
│             └──────────────────────────────────────────────┘   │
│                                                                │
│             ┌──────────────────────────────────────────────┐   │
│             │ Heap (for malloc)                             │   │
│             │  • Managed by dlmalloc-style allocator       │   │
│             │  • ~11MB available                           │   │
│  ~0x01000000└──────────────────────────────────────────────┘   │
│                                                                │
└────────────────────────────────────────────────────────────────┘
```

## D32 Binary Format

```mermaid
block-beta
    columns 1
    
    block:header["D32 Header (64 bytes)"]
        columns 4
        magic["Magic\n'D32!'\n4 bytes"]
        version["Version\n2 bytes"]
        flags["Flags\n2 bytes"]
        sizes["Code/Data\nSizes\n16 bytes"]
        offsets["Section\nOffsets\n16 bytes"]
        counts["Export/Import\nCounts\n8 bytes"]
        reserved["Reserved\n12 bytes"]
        space1[" "]
    end
    
    code["Code Section\n(.text)"]
    data["Data Section\n(.data + .rodata)"]
    relocs["Relocation Table"]
    exports["Export Table"]
    imports["Import Table"]

    style header fill:#e3f2fd
    style code fill:#c8e6c9
    style data fill:#fff9c4
    style relocs fill:#ffccbc
    style exports fill:#d1c4e9
    style imports fill:#f8bbd9
```

### Header Structure

| Offset | Size | Field | Description |
|--------|------|-------|-------------|
| 0x00 | 4 | Magic | "D32!" (0x21323344) |
| 0x04 | 2 | Version | Format version (1) |
| 0x06 | 2 | Flags | Reserved |
| 0x08 | 4 | Code offset | Offset to code section |
| 0x0C | 4 | Code size | Size of code section |
| 0x10 | 4 | Data offset | Offset to data section |
| 0x14 | 4 | Data size | Size of data section |
| 0x18 | 4 | BSS size | Size of BSS (uninitialized) |
| 0x1C | 4 | Entry point | Offset of _main function |
| 0x20 | 4 | Reloc offset | Offset to relocation table |
| 0x24 | 2 | Reloc count | Number of relocations |
| 0x26 | 2 | Export count | Number of exports |
| 0x28 | 4 | Export offset | Offset to export table |
| 0x2C | 2 | Import count | Number of imports |
| 0x30 | 4 | Import offset | Offset to import table |

## Two-Stage Loader Architecture

```mermaid
flowchart TB
    subgraph Stage1["Stage 1: rmstub.asm (Real Mode)"]
        RM_START[/"COM Entry Point"/]
        PARSE["Parse Command Line"]
        SHRINK["Shrink Memory Block\nINT 21h AH=4Ah"]
        DPMI_INIT["Initialize DPMI\nINT 2Fh AX=1687h"]
        DPMI_ENTER["Enter Protected Mode\nCall DPMI Entry"]
        
        RM_START --> PARSE --> SHRINK --> DPMI_INIT --> DPMI_ENTER
    end
    
    subgraph Transition["Mode Switch"]
        DPMI_ENTER --> PM_16["16-bit Protected Mode"]
        PM_16 --> SELECTORS["Create Flat Selectors\nBase=0, Limit=4GB"]
        SELECTORS --> ALLOC["Allocate Extended Memory\nDPMI 0x0501"]
        ALLOC --> LOAD_RT["Load RUNTIME.BIN\nvia DOS + Transfer Buffer"]
    end
    
    subgraph Stage2["Stage 2: runtime_main.c (32-bit PM)"]
        LOAD_RT --> PM_32["32-bit Protected Mode"]
        PM_32 --> HEAP["Initialize Heap"]
        HEAP --> PARSE_CMD["Parse Command Line"]
        PARSE_CMD --> LOAD_USER["Load User D32"]
        LOAD_USER --> RELOC["Apply Relocations"]
        RELOC --> IMPORTS["Resolve Imports"]
        IMPORTS --> CALL_MAIN["Call _main()"]
        CALL_MAIN --> EXIT["Return to DOS"]
    end

    style Stage1 fill:#ffecb3
    style Transition fill:#fff3e0
    style Stage2 fill:#c8e6c9
```

## Library Mode: Dynamic Thunk Architecture

The library mode uses a sophisticated thunk system to allow 16-bit code to call 32-bit functions.

```mermaid
flowchart LR
    subgraph "16-bit PM (Caller)"
        CALLER["caller.com"]
        CALL["call far [callback]"]
    end
    
    subgraph "Thunk Memory"
        THUNK["Thunk Code\nmov ax, index\njmp stub_dispatch"]
    end
    
    subgraph "d32lib Code Segment"
        DISPATCH["stub_dispatch\n• Lookup target\n• Setup args\n• Mode switch"]
        TRAMPOLINE["trampoline_32_generic\n• Switch to flat CS\n• Call function\n• Return to 16-bit"]
    end
    
    subgraph "32-bit Flat Memory"
        RUNTIME["RUNTIME.BIN"]
        MATHLIB["mathlib.d32\nadd(), multiply()"]
    end

    CALLER --> CALL
    CALL --> THUNK
    THUNK --> DISPATCH
    DISPATCH --> TRAMPOLINE
    TRAMPOLINE --> MATHLIB
    MATHLIB --> TRAMPOLINE
    TRAMPOLINE --> DISPATCH
    DISPATCH --> CALLER

    style CALLER fill:#bbdefb
    style THUNK fill:#fff9c4
    style DISPATCH fill:#c8e6c9
    style MATHLIB fill:#e1bee7
```

### Per-Library Thunk Allocation

Each loaded library gets its own thunk memory region:

```mermaid
flowchart TB
    subgraph "d32_load('mathlib.d32')"
        LOAD["rt_load_library()"]
        COUNT["rt_get_export_count()\n→ 13 exports"]
        ALLOC["Allocate DOS Memory\n13 × 8 = 104 bytes"]
        CODE_SEL["Create Code Selector\nDPMI 0x0000/0x0007/0x0008/0x0009"]
        STORE["Store in lib_thunk_* tables"]
        
        LOAD --> COUNT --> ALLOC --> CODE_SEL --> STORE
    end
    
    subgraph "d32_get_func(1, 'add')"
        GET_EXP["rt_get_export()\n→ addr=0x410330, index=0"]
        CALC["thunk_offset = index × 8"]
        WRITE["Write thunk code:\nB8 00 00 (mov ax, 0)\nEA XX XX YY YY (jmp far)"]
        RETURN["Return code_sel:offset"]
        
        GET_EXP --> CALC --> WRITE --> RETURN
    end

    style ALLOC fill:#ffccbc
    style CODE_SEL fill:#c8e6c9
    style WRITE fill:#fff9c4
```

### Thunk Code Structure

Each thunk is exactly 8 bytes:

```
Offset  Bytes           Instruction
──────  ──────────────  ─────────────────────────────────
0       B8 XX XX        mov ax, <callback_index>
3       EA XX XX YY YY  jmp far pm_cs:stub_dispatch
```

### Callback Target Table

```mermaid
block-beta
    columns 4
    
    block:header["callback_targets Array (256 entries)"]
        columns 4
        idx0["[0]\n0x410330\n(add)"]
        idx1["[1]\n0x410348\n(multiply)"]
        idx2["[2]\n0x410360\n(subtract)"]
        more["...\n...\n..."]
    end
    
    block:thunks["Generated Thunks (per-library)"]
        columns 4
        t0["Thunk 0\nmov ax,0\njmp dispatch"]
        t1["Thunk 1\nmov ax,1\njmp dispatch"]
        t2["Thunk 2\nmov ax,2\njmp dispatch"]
        tmore["..."]
    end
    
    t0 --> idx0
    t1 --> idx1
    t2 --> idx2

    style header fill:#e1bee7
    style thunks fill:#fff9c4
```

## Mode Switching: 16-bit PM to 32-bit PM

```mermaid
sequenceDiagram
    participant C16 as 16-bit Code<br/>(pm_cs)
    participant SETUP as call_runtime_func
    participant T32 as trampoline_32_generic<br/>(flat_cs)
    participant FUNC as 32-bit Function

    C16->>SETUP: call_runtime_func()
    Note over SETUP: Save SP, SS
    Note over SETUP: Setup 32-bit stack
    Note over SETUP: Push args, return addr

    SETUP->>T32: o32 retf
    Note over T32: Now in flat 32-bit mode

    T32->>FUNC: call eax
    FUNC-->>T32: return in EAX

    T32->>C16: o32 retf
    Note over C16: Back to 16-bit mode
    Note over SETUP: Restore SP, SS
    SETUP-->>C16: result in call_desc.result
```

### Stack Layout During Mode Switch

```
Before o32 retf to 32-bit:
┌──────────────────────────────────────┐
│ flat_cs          (32-bit selector)   │ ← ESP
│ trampoline_linear (32-bit offset)    │
│ pm_cs            (return selector)   │
│ return_linear    (return offset)     │
│ arg0                                 │
│ arg1                                 │
│ ...                                  │
└──────────────────────────────────────┘

After arriving in trampoline_32_generic:
┌──────────────────────────────────────┐
│ pm_cs            (return selector)   │ ← ESP (after retf popped cs:eip)
│ return_linear    (return offset)     │
│ arg0                                 │
│ arg1                                 │
│ ...                                  │
└──────────────────────────────────────┘
```

## Import Resolution

```mermaid
flowchart LR
    subgraph "User Code (hello.d32)"
        IMPORT["Import Table:\n'puts' → [0x12]"]
        CALL_SITE["0x12: call ???"]
    end
    
    subgraph "Runtime (RUNTIME.D32)"
        EXPORTS["runtime_exports[]:\n'puts' → 0x1A4\n'malloc' → 0x2B8\n..."]
        PUTS_IMPL["puts() implementation"]
    end
    
    subgraph "Resolution Process"
        FIND["1. Find import name"]
        LOOKUP["2. Lookup in exports"]
        PATCH["3. Patch call site"]
    end
    
    IMPORT --> FIND
    FIND --> LOOKUP
    LOOKUP --> EXPORTS
    EXPORTS --> PATCH
    PATCH --> CALL_SITE
    CALL_SITE --> PUTS_IMPL

    style IMPORT fill:#ffccbc
    style EXPORTS fill:#c8e6c9
    style CALL_SITE fill:#fff9c4
```

Before resolution:
```
0x12: call -4    (placeholder)
```

After resolution:
```
0x12: call 0x1A4 (PC-relative to puts)
```

## Building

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
uv run python dosbox/test.py --visible hello.d32

# Clean build
make clean
```

### Output Files

```
build/
├── d32load.com       # Real-mode loader stub
├── d32pack           # ELF to D32 converter (host tool)
├── RUNTIME.D32       # Protected-mode runtime (relocatable)
├── RUNTIME.BIN       # Flat binary runtime (fixed at 0x400000)
├── d32lib.obj        # Linkable library for caller programs
├── caller.com        # Example library mode caller
├── mathlib.d32       # Example 32-bit library
├── hello.d32         # Example user program
└── vdump.com         # Video buffer capture utility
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

## Creating D32 Libraries

### Example Library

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

int32_t subtract(int32_t a, int32_t b) {
    return a - b;
}
```

### Build as Library

```bash
x86_64-elf-gcc -m32 -ffreestanding -nostdlib -c mathlib.c -o mathlib.o
./build/d32pack mathlib.o -o mathlib.d32 -l  # -l = library mode
```

### d32lib API Functions

| Function | Parameters | Returns | Description |
|----------|------------|---------|-------------|
| `d32_init` | none | AX=0 success | Initialize D32, enter PM, load runtime |
| `d32_load` | DX=filename | AX=handle | Load D32 library |
| `d32_get_func` | BX=handle, DX=name | DX:AX=far ptr | Get callable address for export |
| `d32_unload` | BX=handle | AX=0 success | Unload library, free thunk memory |
| `d32_exit` | none | none | Clean up D32 |

## Project Structure

```
d32/
├── README.md              # This file
├── Makefile               # Build system
├── include/
│   ├── d32.h              # D32 format structures
│   ├── d32defs.inc        # NASM constants
│   └── debug.h            # Debug macros for C code
├── rt/
│   ├── rmstub.asm         # Real-mode stub (Stage 1 loader)
│   ├── d32lib.asm         # Library mode bridge
│   ├── runtime_main.c     # Runtime entry point (Stage 2)
│   ├── runtime.ld         # Linker script for runtime
│   ├── runtime_flat.ld    # Linker script for flat binary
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
│   └── d32pack.c          # ELF to D32 converter
├── examples/
│   ├── hello.c            # Hello world example
│   ├── simple.c           # Minimal test
│   ├── caller.asm         # Library mode example
│   └── mathlib.c          # Example D32 library
└── dosbox/
    ├── test.py            # Test framework
    ├── dosbox.conf        # DOSBox configuration
    ├── dosbox-x.conf      # DOSBox-X configuration
    └── vdump.asm          # Video buffer capture
```

## DPMI Services Used

```mermaid
flowchart TB
    subgraph "Mode Detection & Entry"
        INT2F["INT 2Fh AX=1687h\nGet DPMI Entry Point"]
        ENTRY["Call DPMI Entry\nSwitch to PM"]
    end
    
    subgraph "Descriptor Management"
        ALLOC_DESC["INT 31h AX=0000h\nAllocate LDT Descriptor"]
        SET_BASE["INT 31h AX=0007h\nSet Segment Base"]
        SET_LIMIT["INT 31h AX=0008h\nSet Segment Limit"]
        SET_ACCESS["INT 31h AX=0009h\nSet Access Rights"]
    end
    
    subgraph "Memory Management"
        DOS_ALLOC["INT 31h AX=0100h\nAllocate DOS Memory"]
        DOS_FREE["INT 31h AX=0101h\nFree DOS Memory"]
        EXT_ALLOC["INT 31h AX=0501h\nAllocate Extended Memory"]
    end
    
    subgraph "Real Mode Interface"
        RM_INT["INT 31h AX=0300h\nSimulate RM Interrupt"]
    end

    INT2F --> ENTRY
    ENTRY --> ALLOC_DESC
    ALLOC_DESC --> SET_BASE
    SET_BASE --> SET_LIMIT
    SET_LIMIT --> SET_ACCESS
    
    style "Mode Detection & Entry" fill:#e3f2fd
    style "Descriptor Management" fill:#c8e6c9
    style "Memory Management" fill:#fff9c4
    style "Real Mode Interface" fill:#ffccbc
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

D32 supports debugging via COM1 serial port output. In DOSBox-X:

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

## Known Issues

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
