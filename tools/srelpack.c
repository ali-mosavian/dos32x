/*
 * SREL Packer - Converts ELF32 object files to SREL format
 *
 * Usage: srelpack input.o [-o output.srl] [-e entry_symbol]
 *
 * Produces a minimal relocatable binary with just:
 * - Code section (all PROGBITS merged)
 * - Simple base relocations (R_386_32 only)
 * - Entry point offset
 *
 * No imports, exports, or separate data/bss sections.
 * Designed for the D32 loader bootstrap.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <stdbool.h>
#include "elf.h"
#include "../include/srel.h"

/* Maximum sizes */
#define MAX_SECTIONS    32
#define MAX_RELOCS      4096

/* Section info */
typedef struct {
    const char *name;
    uint8_t *data;
    size_t size;
    uint32_t sh_type;
    uint32_t sh_flags;
    uint32_t elf_addr;       /* Original address in ELF */
    uint32_t output_offset;  /* Offset in merged output */
    int elf_index;
} section_t;

/* Relocation info */
typedef struct {
    uint32_t offset;    /* Offset in output */
    uint32_t type;      /* ELF relocation type */
    int symbol;         /* Symbol index */
    int section;        /* Source section index */
} reloc_t;

/* Global state */
static section_t sections[MAX_SECTIONS];
static int num_sections = 0;

static reloc_t relocs[MAX_RELOCS];
static int num_relocs = 0;

static uint16_t output_relocs[MAX_RELOCS];
static int num_output_relocs = 0;

static const char *entry_symbol = "_start";

/* Output buffer */
static uint8_t *output_code = NULL;
static size_t output_size = 0;

/* ELF data */
static uint8_t *file_data = NULL;
static size_t file_size = 0;
static Elf32_Sym *elf_symtab = NULL;
static int elf_symtab_count = 0;
static const char *elf_strtab = NULL;

/* ========================================================================== */
/* Utility Functions */
/* ========================================================================== */

static void die(const char *msg) {
    fprintf(stderr, "Error: %s\n", msg);
    exit(1);
}

static void *xmalloc(size_t size) {
    void *p = malloc(size);
    if (!p) die("Out of memory");
    return p;
}

static bool load_file(const char *path) {
    FILE *f = fopen(path, "rb");
    if (!f) return false;

    fseek(f, 0, SEEK_END);
    file_size = ftell(f);
    fseek(f, 0, SEEK_SET);

    file_data = xmalloc(file_size);
    if (fread(file_data, 1, file_size, f) != file_size) {
        fclose(f);
        return false;
    }

    fclose(f);
    return true;
}

static int find_section_by_elf_index(int elf_idx) {
    for (int i = 0; i < num_sections; i++) {
        if (sections[i].elf_index == elf_idx) return i;
    }
    return -1;
}

/* ========================================================================== */
/* ELF Parsing */
/* ========================================================================== */

static bool parse_elf(void) {
    if (file_size < sizeof(Elf32_Ehdr)) {
        fprintf(stderr, "File too small for ELF header\n");
        return false;
    }

    Elf32_Ehdr *ehdr = (Elf32_Ehdr *)file_data;

    /* Check ELF magic */
    if (memcmp(ehdr->e_ident, ELFMAG, SELFMAG) != 0) {
        fprintf(stderr, "Not an ELF file\n");
        return false;
    }

    /* Check 32-bit little-endian i386 */
    if (ehdr->e_ident[EI_CLASS] != ELFCLASS32 ||
        ehdr->e_ident[EI_DATA] != ELFDATA2LSB ||
        ehdr->e_machine != EM_386) {
        fprintf(stderr, "Not a 32-bit little-endian i386 ELF\n");
        return false;
    }

    /* Get section headers */
    Elf32_Shdr *shdrs = (Elf32_Shdr *)(file_data + ehdr->e_shoff);
    int shnum = ehdr->e_shnum;

    /* Get section name string table */
    Elf32_Shdr *shstrtab = &shdrs[ehdr->e_shstrndx];
    const char *shstrtab_data = (const char *)(file_data + shstrtab->sh_offset);

    /* Find symbol table */
    Elf32_Shdr *symtab_shdr = NULL;
    for (int i = 0; i < shnum; i++) {
        if (shdrs[i].sh_type == SHT_SYMTAB) {
            symtab_shdr = &shdrs[i];
            Elf32_Shdr *strtab_shdr = &shdrs[shdrs[i].sh_link];
            elf_strtab = (const char *)(file_data + strtab_shdr->sh_offset);
            break;
        }
    }

    if (!symtab_shdr) {
        fprintf(stderr, "No symbol table found\n");
        return false;
    }

    elf_symtab = (Elf32_Sym *)(file_data + symtab_shdr->sh_offset);
    elf_symtab_count = symtab_shdr->sh_size / sizeof(Elf32_Sym);

    /* Collect PROGBITS sections (.text, .rodata, .data) */
    for (int i = 0; i < shnum; i++) {
        Elf32_Shdr *shdr = &shdrs[i];
        const char *name = shstrtab_data + shdr->sh_name;

        if (i == 0) continue;  /* Skip null section */

        /* Only process PROGBITS (code/data) */
        if (shdr->sh_type != SHT_PROGBITS) continue;

        /* Skip debug and notes */
        if (strncmp(name, ".debug", 6) == 0) continue;
        if (strncmp(name, ".note", 5) == 0) continue;
        if (strncmp(name, ".comment", 8) == 0) continue;

        if (num_sections >= MAX_SECTIONS) die("Too many sections");

        section_t *sec = &sections[num_sections];
        sec->name = name;
        sec->size = shdr->sh_size;
        sec->sh_type = shdr->sh_type;
        sec->sh_flags = shdr->sh_flags;
        sec->elf_addr = shdr->sh_addr;  /* Store original ELF address */
        sec->elf_index = i;
        sec->data = xmalloc(shdr->sh_size);
        memcpy(sec->data, file_data + shdr->sh_offset, shdr->sh_size);

        printf("Section [%d] %s: size=%zu addr=0x%x\n", num_sections, name, sec->size, shdr->sh_addr);
        num_sections++;
    }

    /* Parse relocations */
    for (int i = 0; i < shnum; i++) {
        Elf32_Shdr *shdr = &shdrs[i];

        if (shdr->sh_type != SHT_REL && shdr->sh_type != SHT_RELA) continue;

        int target_sec = find_section_by_elf_index(shdr->sh_info);
        if (target_sec < 0) continue;

        if (shdr->sh_type == SHT_REL) {
            Elf32_Rel *rels = (Elf32_Rel *)(file_data + shdr->sh_offset);
            int nrels = shdr->sh_size / sizeof(Elf32_Rel);

            for (int j = 0; j < nrels; j++) {
                if (num_relocs >= MAX_RELOCS) die("Too many relocations");

                reloc_t *r = &relocs[num_relocs];
                r->offset = rels[j].r_offset;
                r->type = ELF32_R_TYPE(rels[j].r_info);
                r->symbol = ELF32_R_SYM(rels[j].r_info);
                r->section = target_sec;
                num_relocs++;
            }
        }
    }

    return true;
}

/* ========================================================================== */
/* Output Generation */
/* ========================================================================== */

static void generate_srel(const char *output_path) {
    /* Calculate output layout - merge all sections */
    uint32_t offset = 0;
    for (int i = 0; i < num_sections; i++) {
        /* Align to 16 bytes */
        offset = (offset + 15) & ~15;
        sections[i].output_offset = offset;
        offset += sections[i].size;
    }
    output_size = offset;

    /* Allocate and copy sections */
    output_code = xmalloc(output_size);
    memset(output_code, 0, output_size);

    for (int i = 0; i < num_sections; i++) {
        memcpy(output_code + sections[i].output_offset,
               sections[i].data, sections[i].size);
    }

    /* Find entry point */
    uint16_t entry_offset = 0;
    bool found_entry = false;

    for (int i = 0; i < elf_symtab_count; i++) {
        Elf32_Sym *sym = &elf_symtab[i];
        const char *name = elf_strtab + sym->st_name;

        if (strcmp(name, entry_symbol) == 0) {
            int sec_idx = find_section_by_elf_index(sym->st_shndx);
            if (sec_idx >= 0) {
                /* Convert ELF absolute address to output offset */
                uint32_t offset_in_section = sym->st_value - sections[sec_idx].elf_addr;
                entry_offset = sections[sec_idx].output_offset + offset_in_section;
                found_entry = true;
                printf("Entry '%s' at offset 0x%04x (elf: 0x%04x)\n", 
                       entry_symbol, entry_offset, sym->st_value);
            }
            break;
        }
    }

    if (!found_entry) {
        fprintf(stderr, "Warning: Entry symbol '%s' not found\n", entry_symbol);
    }

    /* Process relocations - only R_386_32 (absolute) */
    for (int i = 0; i < num_relocs; i++) {
        reloc_t *r = &relocs[i];

        /* Only handle absolute 32-bit relocations */
        if (r->type != R_386_32) continue;

        /* Get symbol */
        if (r->symbol >= elf_symtab_count) continue;
        Elf32_Sym *sym = &elf_symtab[r->symbol];

        /* Must be defined in our sections */
        int sym_sec = find_section_by_elf_index(sym->st_shndx);
        if (sym_sec < 0) {
            /* External symbol - SREL doesn't support imports */
            const char *sym_name = elf_strtab + sym->st_name;
            fprintf(stderr, "Warning: Ignoring external symbol '%s'\n", sym_name);
            continue;
        }

        /* Calculate output offset */
        uint32_t patch_offset = sections[r->section].output_offset + r->offset;

        /* Fix up the relocation value
         * 
         * In the linked ELF, the instruction already contains the ELF address.
         * For R_386_32: value = Addend + Symbol_ELF_Value
         * 
         * We need to convert to: value = Addend + Symbol_Output_Value
         * 
         * So: new_value = old_value - sym.st_value + output_address
         */
        uint32_t *patch_addr = (uint32_t *)(output_code + patch_offset);
        uint32_t offset_in_section = sym->st_value - sections[sym_sec].elf_addr;
        uint32_t sym_output_addr = sections[sym_sec].output_offset + offset_in_section;
        
        /* Subtract ELF address, add output address */
        *patch_addr = *patch_addr - sym->st_value + sym_output_addr;

        /* Record relocation for runtime fixup */
        if (num_output_relocs >= MAX_RELOCS) die("Too many output relocations");
        if (patch_offset > 0xFFFF) die("Relocation offset too large for SREL");

        output_relocs[num_output_relocs++] = (uint16_t)patch_offset;

        printf("Reloc at 0x%04x: elf 0x%04x -> output 0x%04x\n", 
               patch_offset, sym->st_value, sym_output_addr);
    }

    /* Build SREL file */
    srel_header_t hdr;
    hdr.magic = SREL_MAGIC;
    hdr.entry = entry_offset;
    hdr.code_size = output_size;
    hdr.reloc_count = num_output_relocs;

    /* Write output */
    FILE *f = fopen(output_path, "wb");
    if (!f) {
        fprintf(stderr, "Cannot create output file: %s\n", output_path);
        exit(1);
    }

    fwrite(&hdr, sizeof(hdr), 1, f);
    fwrite(output_relocs, sizeof(uint16_t), num_output_relocs, f);
    fwrite(output_code, 1, output_size, f);
    fclose(f);

    size_t total_size = sizeof(hdr) + num_output_relocs * 2 + output_size;
    printf("\nSREL file created: %s\n", output_path);
    printf("  Code:   %zu bytes\n", output_size);
    printf("  Relocs: %d entries\n", num_output_relocs);
    printf("  Entry:  0x%04x\n", entry_offset);
    printf("  Total:  %zu bytes\n", total_size);
}

/* ========================================================================== */
/* Main */
/* ========================================================================== */

static void usage(const char *prog) {
    fprintf(stderr, "SREL Packer - Converts ELF32 to Simple RELocation format\n\n");
    fprintf(stderr, "Usage: %s input.o [-o output.srl] [-e entry_symbol]\n\n", prog);
    fprintf(stderr, "Options:\n");
    fprintf(stderr, "  -o FILE    Output file (default: input.srl)\n");
    fprintf(stderr, "  -e SYMBOL  Entry point symbol (default: _start)\n");
    exit(1);
}

int main(int argc, char **argv) {
    const char *input_file = NULL;
    const char *output_file = NULL;

    /* Parse arguments */
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "-o") == 0) {
            if (++i >= argc) usage(argv[0]);
            output_file = argv[i];
        } else if (strcmp(argv[i], "-e") == 0) {
            if (++i >= argc) usage(argv[0]);
            entry_symbol = argv[i];
        } else if (argv[i][0] == '-') {
            usage(argv[0]);
        } else {
            if (input_file) usage(argv[0]);
            input_file = argv[i];
        }
    }

    if (!input_file) usage(argv[0]);

    /* Default output file */
    if (!output_file) {
        static char buf[256];
        const char *dot = strrchr(input_file, '.');
        if (dot) {
            size_t len = dot - input_file;
            if (len > sizeof(buf) - 5) len = sizeof(buf) - 5;
            memcpy(buf, input_file, len);
            strcpy(buf + len, ".srl");
        } else {
            snprintf(buf, sizeof(buf), "%s.srl", input_file);
        }
        output_file = buf;
    }

    printf("SREL Packer\n");
    printf("Input:  %s\n", input_file);
    printf("Output: %s\n", output_file);
    printf("Entry:  %s\n\n", entry_symbol);

    /* Load and parse ELF */
    if (!load_file(input_file)) {
        fprintf(stderr, "Cannot open input file: %s\n", input_file);
        return 1;
    }

    if (!parse_elf()) {
        return 1;
    }

    /* Generate SREL */
    generate_srel(output_file);

    return 0;
}

