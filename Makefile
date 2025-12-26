# D32 - DOS Protected Mode 32-bit Code Loader
#
# This Makefile builds:
# 1. d32pack - Host tool to convert ELF .o files to D32 format
# 2. d32load.com - DOS executable that loads and runs D32 files
# 3. Example D32 programs
#
# Requirements:
# - NASM (for assembly)
# - GCC (host compiler for d32pack)
# - i386-elf-gcc or similar cross compiler (for D32 programs)
#   Or DJGPP for native DOS compilation

# ============================================================================
# Configuration
# ============================================================================

# Host compiler (for d32pack tool)
HOST_CC = gcc
HOST_CFLAGS = -Wall -Wextra -O2

# Cross compiler for 32-bit ELF (for D32 programs)
# On Linux: gcc -m32 works
# On macOS: need i386-elf-gcc or similar cross compiler
# Install on macOS: brew install i386-elf-gcc (or build from source)
#
# To check if you have a suitable compiler:
#   file $(CROSS_CC) -m32 -c test.c -o test.o && file test.o
# Should say "ELF 32-bit LSB relocatable, Intel 80386"
#
# If no cross compiler, you can still build the tools (d32pack) and
# test with pre-built ELF objects or on a Linux system.

# Try to find a cross compiler, fall back to native gcc
# x86_64-elf-gcc with -m32 produces 32-bit ELF
CROSS_CC := $(shell which i386-elf-gcc i686-elf-gcc x86_64-elf-gcc 2>/dev/null | head -1)
ifeq ($(CROSS_CC),)
    CROSS_CC = gcc
endif

CROSS_CFLAGS = -m32 -ffreestanding -nostdlib -fno-pic -fno-stack-protector
CROSS_CFLAGS += -Wall -Wextra -O2
CROSS_CFLAGS += -I$(CURDIR)/include

# Assembler
NASM = nasm
NASMFLAGS_BIN = -f bin
NASMFLAGS_ELF = -f elf32

# Directories
RT_DIR = rt
TOOLS_DIR = tools
LIBC_DIR = libc
EXAMPLES_DIR = examples
INCLUDE_DIR = include
BUILD_DIR = build

# ============================================================================
# Targets
# ============================================================================

.PHONY: all clean tools runtime examples

all: tools runtime examples

# Create build directory
$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

# ============================================================================
# Host Tools
# ============================================================================

tools: $(BUILD_DIR)/d32pack

$(BUILD_DIR)/d32pack: $(TOOLS_DIR)/d32pack.c $(INCLUDE_DIR)/d32.h | $(BUILD_DIR)
	$(HOST_CC) $(HOST_CFLAGS) -o $@ $<

# ============================================================================
# Runtime (DOS COM file)
# ============================================================================

# Note: Building the full runtime requires linking 16-bit and 32-bit code.
# For this POC, we build the real mode stub as a standalone COM file.
# The 32-bit parts would need to be appended or loaded separately.

runtime: $(BUILD_DIR)/d32load.com

$(BUILD_DIR)/d32load.com: $(RT_DIR)/rmstub.asm $(INCLUDE_DIR)/d32defs.inc | $(BUILD_DIR)
	$(NASM) $(NASMFLAGS_BIN) -I$(INCLUDE_DIR)/ -o $@ $<

# Build 32-bit runtime components as ELF objects (for linking)
$(BUILD_DIR)/pmrt.o: $(RT_DIR)/pmrt.asm $(INCLUDE_DIR)/d32defs.inc | $(BUILD_DIR)
	$(NASM) $(NASMFLAGS_ELF) -I$(INCLUDE_DIR)/ -o $@ $<

$(BUILD_DIR)/thunk.o: $(RT_DIR)/thunk.asm | $(BUILD_DIR)
	$(NASM) $(NASMFLAGS_ELF) -o $@ $<

$(BUILD_DIR)/loader.o: $(RT_DIR)/loader.c $(INCLUDE_DIR)/d32.h | $(BUILD_DIR)
	$(CROSS_CC) $(CROSS_CFLAGS) -c -o $@ $<

# ============================================================================
# Micro libc
# ============================================================================

$(BUILD_DIR)/string.o: $(LIBC_DIR)/string.c | $(BUILD_DIR)
	$(CROSS_CC) $(CROSS_CFLAGS) -c -o $@ $<

$(BUILD_DIR)/stdio.o: $(LIBC_DIR)/stdio.c | $(BUILD_DIR)
	$(CROSS_CC) $(CROSS_CFLAGS) -c -o $@ $<

$(BUILD_DIR)/malloc.o: $(LIBC_DIR)/malloc.c | $(BUILD_DIR)
	$(CROSS_CC) $(CROSS_CFLAGS) -c -o $@ $<

$(BUILD_DIR)/syscall.o: $(LIBC_DIR)/syscall.asm | $(BUILD_DIR)
	$(NASM) $(NASMFLAGS_ELF) -o $@ $<

LIBC_OBJS = $(BUILD_DIR)/string.o $(BUILD_DIR)/stdio.o \
            $(BUILD_DIR)/malloc.o $(BUILD_DIR)/syscall.o

# ============================================================================
# Examples
# ============================================================================

examples: $(BUILD_DIR)/hello.d32

# Compile example to object file
$(BUILD_DIR)/hello.o: $(EXAMPLES_DIR)/hello.c | $(BUILD_DIR)
	$(CROSS_CC) $(CROSS_CFLAGS) -c -o $@ $<

# Convert to D32 format
$(BUILD_DIR)/hello.d32: $(BUILD_DIR)/hello.o $(BUILD_DIR)/d32pack
	$(BUILD_DIR)/d32pack $< -o $@ -e _main

# ============================================================================
# Full runtime with libc (experimental)
# This links all 32-bit components together
# ============================================================================

RUNTIME_OBJS = $(BUILD_DIR)/pmrt.o $(BUILD_DIR)/thunk.o \
               $(BUILD_DIR)/loader.o $(LIBC_OBJS)

$(BUILD_DIR)/runtime.o: $(RUNTIME_OBJS)
	ld -m elf_i386 -r -o $@ $^

# ============================================================================
# Clean
# ============================================================================

clean:
	rm -rf $(BUILD_DIR)

# ============================================================================
# Help
# ============================================================================

.PHONY: help
help:
	@echo "D32 Build System"
	@echo ""
	@echo "Targets:"
	@echo "  all       - Build everything"
	@echo "  tools     - Build d32pack tool"
	@echo "  runtime   - Build d32load.com"
	@echo "  examples  - Build example D32 programs"
	@echo "  clean     - Remove build files"
	@echo ""
	@echo "Requirements:"
	@echo "  - NASM for assembly"
	@echo "  - GCC for host tools and cross-compilation"
	@echo "  - ld with elf_i386 support"
	@echo ""
	@echo "To test:"
	@echo "  1. Build: make"
	@echo "  2. Copy build/d32load.com and build/hello.d32 to DOSBox"
	@echo "  3. Get CWSDPMI.EXE (DPMI host)"
	@echo "  4. Run: d32load hello.d32"

# ============================================================================
# Test targets (for host development)
# ============================================================================

.PHONY: test-pack
test-pack: $(BUILD_DIR)/d32pack $(BUILD_DIR)/hello.o
	$(BUILD_DIR)/d32pack $(BUILD_DIR)/hello.o -o $(BUILD_DIR)/hello.d32 -e _main
	hexdump -C $(BUILD_DIR)/hello.d32 | head -20

# ============================================================================
# DOSBox Testing
# ============================================================================

.PHONY: test
test: all
	python3 dosbox/test.py --setup
	python3 dosbox/test.py $(BUILD_DIR)/hello.d32

.PHONY: test-setup
test-setup:
	python3 dosbox/test.py --setup

