# D32 - DOS Protected Mode 32-bit Code Loader
#
# This Makefile builds:
# 1. d32pack - Host tool to convert ELF .o files to D32 format
# 2. d32load.com - DOS executable that loads and runs D32 files
# 3. RUNTIME.D32 - C runtime loaded into extended memory
# 4. Example D32 programs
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
# Runtime - d32load.com and RUNTIME.D32
# ============================================================================

runtime: $(BUILD_DIR)/d32load.com $(BUILD_DIR)/RUNTIME.D32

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
# Examples
# ============================================================================

examples: $(BUILD_DIR)/simple.d32 $(BUILD_DIR)/hello.d32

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
	@echo "  runtime   - Build d32load.com and RUNTIME.D32"
	@echo "  examples  - Build example D32 programs"
	@echo "  clean     - Remove build files"
	@echo ""
	@echo "Files produced:"
	@echo "  build/d32load.com  - DOS loader (uses conventional memory)"
	@echo "  build/RUNTIME.D32  - C runtime (loaded into extended memory)"
	@echo "  build/hello.d32    - Example program"

# Video buffer dump tool for debugging
$(BUILD_DIR)/vdump.com: dosbox/vdump.asm | $(BUILD_DIR)
	$(NASM) -f bin -o $@ $<

# ============================================================================
# DOSBox Testing
# ============================================================================

.PHONY: test test-visible
test: all $(BUILD_DIR)/vdump.com
	python3 dosbox/test.py hello.d32

test-visible: all $(BUILD_DIR)/vdump.com
	python3 dosbox/test.py --visible hello.d32
