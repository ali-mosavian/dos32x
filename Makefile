# D32 - DOS Protected Mode 32-bit Code Loader
#
# This Makefile builds:
# 1. d32pack - Host tool to convert ELF .o files to D32 format
# 2. srelpack - Host tool to convert ELF .o files to SREL format
# 3. d32load.com - DOS executable that loads and runs D32 files
# 4. LOADER.SRL - Minimal loader (SREL format) that loads RUNTIME.D32
# 5. RUNTIME.D32 - C runtime loaded into extended memory
# 6. Example D32 programs
#
# Requirements:
# - NASM (for assembly)
# - GCC (host compiler for d32pack)
# - i386-elf-gcc or similar cross compiler (for D32 programs)

# ============================================================================
# Configuration
# ============================================================================

# Host compiler (for d32pack tool)
HOST_CC = gcc
HOST_CFLAGS = -Wall -Wextra -O2

# Cross compiler for 32-bit ELF
CROSS_CC := $(shell which i386-elf-gcc i686-elf-gcc x86_64-elf-gcc 2>/dev/null | head -1)
ifeq ($(CROSS_CC),)
    CROSS_CC = gcc
endif

CROSS_CFLAGS = -m32 -march=i386 -ffreestanding -nostdlib -fno-pic -fno-stack-protector
CROSS_CFLAGS += -mno-sse -mno-sse2 -mno-mmx -fno-omit-frame-pointer
CROSS_CFLAGS += -fno-jump-tables  # Disable jump tables for switch statements
CROSS_CFLAGS += -Wall -Wextra -O2
CROSS_CFLAGS += -I$(CURDIR)/include

# Linker for 32-bit ELF
CROSS_LD := $(shell which i386-elf-ld i686-elf-ld x86_64-elf-ld 2>/dev/null | head -1)
ifeq ($(CROSS_LD),)
    CROSS_LD = ld
endif
# Always need elf_i386 to force 32-bit output
CROSS_LDFLAGS = -m elf_i386

# Assembler
NASM = nasm
NASMFLAGS_BIN = -f bin
NASMFLAGS_ELF = -f elf32

# Object copy (for flat binary conversion)
OBJCOPY := $(shell which x86_64-elf-objcopy i386-elf-objcopy i686-elf-objcopy gobjcopy objcopy 2>/dev/null | head -1)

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

tools: $(BUILD_DIR)/d32pack $(BUILD_DIR)/srelpack

$(BUILD_DIR)/d32pack: $(TOOLS_DIR)/d32pack.c $(INCLUDE_DIR)/d32.h | $(BUILD_DIR)
	$(HOST_CC) $(HOST_CFLAGS) -o $@ $<

$(BUILD_DIR)/srelpack: $(TOOLS_DIR)/srelpack.c $(INCLUDE_DIR)/srel.h | $(BUILD_DIR)
	$(HOST_CC) $(HOST_CFLAGS) -I$(TOOLS_DIR) -o $@ $<

# ============================================================================
# Runtime - d32load.com, LOADER.SRL, and RUNTIME.D32
# ============================================================================

runtime: $(BUILD_DIR)/d32load.com $(BUILD_DIR)/LOADER.SRL $(BUILD_DIR)/RUNTIME.D32 $(BUILD_DIR)/d32lib.obj

# Real mode stub (COM file)
$(BUILD_DIR)/d32load.com: $(RT_DIR)/rmstub.asm $(INCLUDE_DIR)/d32defs.inc | $(BUILD_DIR)
	$(NASM) $(NASMFLAGS_BIN) -I$(INCLUDE_DIR)/ -o $@ $<

# Runtime C components
$(BUILD_DIR)/runtime_main.o: $(RT_DIR)/runtime_main.c $(INCLUDE_DIR)/d32.h | $(BUILD_DIR)
	$(CROSS_CC) $(CROSS_CFLAGS) -c -o $@ $<

$(BUILD_DIR)/dossys.o: $(RT_DIR)/dossys.c | $(BUILD_DIR)
	$(CROSS_CC) $(CROSS_CFLAGS) -c -o $@ $<

$(BUILD_DIR)/dossys_asm.o: $(RT_DIR)/dossys_asm.asm | $(BUILD_DIR)
	$(NASM) $(NASMFLAGS_ELF) -o $@ $<

$(BUILD_DIR)/thunk.o: $(RT_DIR)/thunk.asm | $(BUILD_DIR)
	$(NASM) $(NASMFLAGS_ELF) -o $@ $<

$(BUILD_DIR)/debug32.o: $(RT_DIR)/debug32.asm | $(BUILD_DIR)
	$(NASM) $(NASMFLAGS_ELF) -o $@ $<

# Libc components
$(BUILD_DIR)/string.o: $(LIBC_DIR)/string.c | $(BUILD_DIR)
	$(CROSS_CC) $(CROSS_CFLAGS) -c -o $@ $<

$(BUILD_DIR)/stdio.o: $(LIBC_DIR)/stdio.c | $(BUILD_DIR)
	$(CROSS_CC) $(CROSS_CFLAGS) -c -o $@ $<

$(BUILD_DIR)/malloc.o: $(LIBC_DIR)/malloc.c | $(BUILD_DIR)
	$(CROSS_CC) $(CROSS_CFLAGS) -c -o $@ $<

# All runtime objects
RUNTIME_OBJS = $(BUILD_DIR)/runtime_main.o \
               $(BUILD_DIR)/dossys.o \
               $(BUILD_DIR)/dossys_asm.o \
               $(BUILD_DIR)/thunk.o \
               $(BUILD_DIR)/debug32.o \
               $(BUILD_DIR)/string.o \
               $(BUILD_DIR)/stdio.o \
               $(BUILD_DIR)/malloc.o

# Link all runtime objects into final executable (internal calls resolved)
# --emit-relocs keeps relocations for d32pack to process
$(BUILD_DIR)/runtime_linked.o: $(RUNTIME_OBJS) $(RT_DIR)/runtime.ld
	$(CROSS_LD) $(CROSS_LDFLAGS) -T $(RT_DIR)/runtime.ld --emit-relocs -o $@ $(RUNTIME_OBJS)

# Convert to D32 format
$(BUILD_DIR)/RUNTIME.D32: $(BUILD_DIR)/runtime_linked.o $(BUILD_DIR)/d32pack
	$(BUILD_DIR)/d32pack $< -o $@ -e _runtime_main

# ============================================================================
# LOADER.SRL - Minimal relocatable loader (SREL format)
# ============================================================================

# Compile loader C code
$(BUILD_DIR)/loader.o: $(RT_DIR)/loader.c $(INCLUDE_DIR)/d32.h | $(BUILD_DIR)
	$(CROSS_CC) $(CROSS_CFLAGS) -c -o $@ $<

# Link loader at address 0 (will be relocated by d32lib.asm)
$(BUILD_DIR)/loader.elf: $(BUILD_DIR)/loader.o $(RT_DIR)/loader.ld
	$(CROSS_LD) $(CROSS_LDFLAGS) -T $(RT_DIR)/loader.ld --emit-relocs -o $@ $<

# Convert to SREL format
$(BUILD_DIR)/LOADER.SRL: $(BUILD_DIR)/loader.elf $(BUILD_DIR)/srelpack
	$(BUILD_DIR)/srelpack $< -o $@ -e _start

# ============================================================================
# Examples
# ============================================================================

examples: $(BUILD_DIR)/simple.d32 $(BUILD_DIR)/hello.d32 $(BUILD_DIR)/mathlib.d32 $(BUILD_DIR)/caller.com $(BUILD_DIR)/testint.com $(BUILD_DIR)/loadtest.com $(BUILD_DIR)/test_init.com

# Compile simple example (no libc dependencies)
$(BUILD_DIR)/simple.o: $(EXAMPLES_DIR)/simple.c | $(BUILD_DIR)
	$(CROSS_CC) $(CROSS_CFLAGS) -c -o $@ $<

# Convert to D32 format (simple example - no linking needed)
$(BUILD_DIR)/simple.d32: $(BUILD_DIR)/simple.o $(BUILD_DIR)/d32pack
	$(BUILD_DIR)/d32pack $< -o $@ -e _main

# Compile hello example (needs runtime imports)
$(BUILD_DIR)/hello.o: $(EXAMPLES_DIR)/hello.c | $(BUILD_DIR)
	$(CROSS_CC) $(CROSS_CFLAGS) -c -o $@ $<

# Convert hello to D32 format (with imports)
$(BUILD_DIR)/hello.d32: $(BUILD_DIR)/hello.o $(BUILD_DIR)/d32pack
	$(BUILD_DIR)/d32pack $< -o $@ -e _main

# ============================================================================
# D32 Library (linkable 16-bit library for RM programs)
# ============================================================================

$(BUILD_DIR)/d32lib.obj: $(RT_DIR)/d32lib.asm $(RT_DIR)/debug16.asm $(INCLUDE_DIR)/d32lib.inc | $(BUILD_DIR)
	$(NASM) -f obj -I$(RT_DIR)/ -I$(INCLUDE_DIR)/ -o $@ $<

# ============================================================================
# Bridge Examples (library mode demonstration)
# ============================================================================

# Compile mathlib library (no _main entry point)
$(BUILD_DIR)/mathlib.o: $(EXAMPLES_DIR)/mathlib.c | $(BUILD_DIR)
	$(CROSS_CC) $(CROSS_CFLAGS) -c -o $@ $<

# Convert to D32 library format (no entry point)
$(BUILD_DIR)/mathlib.d32: $(BUILD_DIR)/mathlib.o $(BUILD_DIR)/d32pack
	$(BUILD_DIR)/d32pack $< -o $@ -l

# Real mode caller that uses the D32 library bridge
# Includes d32lib.asm directly for standalone COM file
$(BUILD_DIR)/caller.com: $(EXAMPLES_DIR)/caller.asm $(RT_DIR)/d32lib.asm | $(BUILD_DIR)
	$(NASM) -f bin -I$(RT_DIR)/ -I$(INCLUDE_DIR)/ -o $@ $<

# INT D3h ping test
$(BUILD_DIR)/testint.com: $(EXAMPLES_DIR)/testint.asm | $(BUILD_DIR)
	$(NASM) -f bin -o $@ $<

# Library load test
$(BUILD_DIR)/loadtest.com: $(EXAMPLES_DIR)/loadtest.asm | $(BUILD_DIR)
	$(NASM) -f bin -o $@ $<

# D32 library initialization test
$(BUILD_DIR)/test_init.com: $(EXAMPLES_DIR)/test_init.asm | $(BUILD_DIR)
	$(NASM) -f bin -o $@ $<

# Serial port test (simple RM program)
$(BUILD_DIR)/serial_test.com: $(EXAMPLES_DIR)/serial_test.asm | $(BUILD_DIR)
	$(NASM) -f bin -o $@ $<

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
	@echo "  all          - Build everything"
	@echo "  tools        - Build d32pack tool"
	@echo "  runtime      - Build d32load.com and RUNTIME.D32"
	@echo "  examples     - Build example D32 programs"
	@echo "  clean        - Remove build files"
	@echo ""
	@echo "Testing:"
	@echo "  test         - Run hello.d32 in DOSBox"
	@echo "  test-tsr     - Test TSR installation (d32load without args)"
	@echo "  test-bridge  - Test D32 bridge with caller.com"
	@echo "  *-visible    - Add -visible suffix to run with DOSBox window"
	@echo ""
	@echo "Files produced:"
	@echo "  build/d32load.com  - DOS loader (uses conventional memory)"
	@echo "  build/RUNTIME.D32  - C runtime (loaded into extended memory)"
	@echo "  build/hello.d32    - Example program"
	@echo "  build/mathlib.d32  - Example library (no entry point)"
	@echo "  build/caller.com   - Bridge demo (calls mathlib functions)"

# Video buffer dump tool for debugging
$(BUILD_DIR)/vdump.com: dosbox/vdump.asm | $(BUILD_DIR)
	$(NASM) -f bin -o $@ $<

# ============================================================================
# DOSBox Testing
# ============================================================================

.PHONY: test test-visible test-tsr test-tsr-visible test-bridge test-bridge-visible test-lib test-lib-visible
test: all $(BUILD_DIR)/vdump.com
	python3 dosbox/test.py hello.d32

test-visible: all $(BUILD_DIR)/vdump.com
	python3 dosbox/test.py --visible hello.d32

# TSR mode testing
test-tsr: all $(BUILD_DIR)/vdump.com
	python3 dosbox/test.py --tsr

test-tsr-visible: all $(BUILD_DIR)/vdump.com
	python3 dosbox/test.py --tsr --visible

# New architecture init test
test-init: $(BUILD_DIR)/test_init.com $(BUILD_DIR)/LOADER.SRL $(BUILD_DIR)/RUNTIME.D32 $(BUILD_DIR)/vdump.com
	python3 dosbox/test.py --init-test

test-init-visible: $(BUILD_DIR)/test_init.com $(BUILD_DIR)/LOADER.SRL $(BUILD_DIR)/RUNTIME.D32 $(BUILD_DIR)/vdump.com
	python3 dosbox/test.py --init-test --visible

# Bridge testing (TSR + caller.com + mathlib.d32)
test-bridge: all $(BUILD_DIR)/vdump.com
	python3 dosbox/test.py --bridge

test-bridge-visible: all $(BUILD_DIR)/vdump.com
	python3 dosbox/test.py --bridge --visible

# Library mode testing (caller.com + mathlib.d32)
test-lib: all $(BUILD_DIR)/vdump.com
	python3 dosbox/test.py --lib-test

test-lib-visible: all $(BUILD_DIR)/vdump.com
	python3 dosbox/test.py --lib-test --visible
