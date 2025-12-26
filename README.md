# D32 - DOS Protected Mode 32-bit Code Loader

A proof-of-concept DOS extender that uses DPMI (DOS Protected Mode Interface) to load and execute 32-bit code from real mode DOS.

## Overview

D32 allows you to:
- Write 32-bit C code using GCC
- Compile to a custom `.d32` binary format
- Load and run the code from DOS using DPMI

## Components

```
d32/
├── rt/                    # Runtime (NASM + C)
│   ├── rmstub.asm         # Real mode entry, DPMI init
│   ├── pmrt.asm           # Protected mode setup
│   ├── loader.c           # D32 loader (32-bit C)
│   └── thunk.asm          # RM<->PM call thunks
├── tools/
│   └── d32pack.c          # ELF to D32 packer
├── libc/
│   ├── string.c           # memcpy, strlen, etc.
│   ├── stdio.c            # Minimal printf
│   ├── malloc.c           # Memory allocator
│   └── syscall.asm        # DPMI syscall wrappers
├── include/
│   ├── d32.h              # D32 format header
│   ├── d32defs.inc        # NASM definitions
│   └── thunk.h            # Thunk declarations
├── examples/
│   └── hello.c            # Hello world example
└── Makefile
```

## Building

### Requirements

- NASM (Netwide Assembler)
- GCC (with 32-bit support, `-m32`)
- GNU Make

### Build Steps

```bash
# Build everything
make

# Build just the packer tool
make tools

# Build just the runtime
make runtime

# Build examples
make examples
```

## D32 Binary Format

The `.d32` format is a simple relocatable binary:

```
+------------------+  offset 0
|     Header       |  48 bytes
+------------------+
|   Code Section   |  executable code
+------------------+
|   Data Section   |  initialized data
+------------------+
| Relocation Table |  fixup entries
+------------------+
|   Export Table   |  symbol -> offset
+------------------+
```

### Header Structure

| Offset | Size | Field         | Description                    |
|--------|------|---------------|--------------------------------|
| 0x00   | 4    | magic         | "D32!" (0x21323344)           |
| 0x04   | 2    | version       | Format version (1)            |
| 0x06   | 2    | flags         | Reserved                       |
| 0x08   | 4    | code_offset   | Offset to code section        |
| 0x0C   | 4    | code_size     | Size of code section          |
| 0x10   | 4    | data_offset   | Offset to data section        |
| 0x14   | 4    | data_size     | Size of data section          |
| 0x18   | 4    | bss_size      | Size of BSS (uninitialized)   |
| 0x1C   | 4    | entry_point   | Entry point offset            |
| 0x20   | 4    | reloc_offset  | Offset to relocation table    |
| 0x24   | 2    | reloc_count   | Number of relocations         |
| 0x26   | 2    | export_count  | Number of exports             |
| 0x28   | 4    | export_offset | Offset to export table        |
| 0x2C   | 4    | reserved      | Reserved for future use       |

## Usage

### Writing D32 Programs

```c
// hello.c
extern int printf(const char *format, ...);

int _main(void) {
    printf("Hello from 32-bit mode!\n");
    return 0;
}
```

### Building

```bash
# Compile to ELF object
gcc -m32 -ffreestanding -nostdlib -c hello.c -o hello.o

# Pack to D32 format
./d32pack hello.o -o hello.d32 -e _main
```

### Running (DOS/DOSBox)

```
C:\> CWSDPMI.EXE
C:\> D32LOAD.COM HELLO.D32
```

## DPMI Operation

### Mode Switch Sequence

1. **Real Mode Entry**: `d32load.com` starts in real mode
2. **DPMI Detection**: INT 2Fh AX=1687h checks for DPMI host
3. **Mode Switch**: Call DPMI entry point to enter protected mode
4. **Descriptor Setup**: Allocate and configure 32-bit code/data segments
5. **D32 Loading**: Load .d32 file, apply relocations
6. **Execution**: Call user's entry point
7. **Return**: Exit via DOS INT 21h AH=4Ch

### Memory Layout

```
0x00000000 - 0x000FFFFF : DOS memory (first 1MB)
0x00100000 - onwards    : Extended memory (D32 code/data)
```

## Micro libc

The runtime includes a minimal C library:

| Category | Functions |
|----------|-----------|
| String   | memcpy, memset, memmove, memcmp, strlen, strcpy, strcmp, ... |
| I/O      | printf, sprintf, puts, putchar |
| Memory   | malloc, calloc, realloc, free |

## Testing

### DOSBox

1. Copy `build/d32load.com` and `build/hello.d32` to a DOSBox directory
2. Download CWSDPMI.EXE (free DPMI host)
3. Run DOSBox and mount the directory
4. Execute: `d32load hello.d32`

### FreeDOS

D32 should work with FreeDOS and its built-in DPMI support.

## Limitations

This is a proof-of-concept with some limitations:

- No dynamic linking between D32 modules
- Simplified relocation handling
- Basic memory allocator (not dlmalloc)
- Limited file I/O support
- No exception handling

## License

Public domain / MIT - use as you wish.

## References

- [DPMI Specification](http://www.delorie.com/djgpp/doc/dpmi/)
- [CWSDPMI](http://www.delorie.com/djgpp/dl/ofc/simtel/v2misc/csdpmi7b.zip)
- [ELF Format](https://refspecs.linuxfoundation.org/elf/elf.pdf)

