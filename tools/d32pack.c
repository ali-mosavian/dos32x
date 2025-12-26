/*
 * D32 Packer - Converts ELF32 object files to D32 format
 *
 * Usage: d32pack input.o [-o output.d32] [-e entry_symbol]
 *
 * This tool reads an ELF32 relocatable object file and produces
 * a D32 binary suitable for loading by the D32 runtime.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <stdbool.h>
#include "elf.h"

#include "../include/d32.h"

/* Maximum sizes */
#define MAX_SECTIONS    32
#define MAX_SYMBOLS     1024
#define MAX_RELOCS      4096
#define MAX_EXPORTS     256

/* Section types we care about */
typedef struct {
    const char *name;
    uint8_t *data;
    size_t size;
    uint32_t sh_type;
    uint32_t sh_flags;
    int elf_index;              /* Original ELF section index */
} section_t;

/* Symbol info */
typedef struct {
    const char *name;
    uint32_t value;
    uint32_t size;
    uint8_t type;
    uint8_t bind;
    int section;                /* Our internal section index (-1 = external) */
} symbol_t;

/* Relocation info */
typedef struct {
    uint32_t offset;            /* Offset in section */
    uint32_t type;              /* ELF relocation type */
    int symbol;                 /* Symbol index */
    int section;                /* Which section this reloc is in */
    int32_t addend;             /* Addend for RELA */
} reloc_t;

/* Global state */
static section_t sections[MAX_SECTIONS];
static int num_sections = 0;

static symbol_t symbols[MAX_SYMBOLS];
static int num_symbols = 0;

static reloc_t relocs[MAX_RELOCS];
static int num_relocs = 0;

static const char *entry_symbol = "_main";  /* Default entry point */

/* Output buffer */
static uint8_t *output_buffer = NULL;
static size_t output_size = 0;
static size_t output_capacity = 0;

/* Section indices in output */
static int text_section = -1;
static int data_section = -1;
static int rodata_section = -1;
static int bss_section = -1;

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

static void *xrealloc(void *ptr, size_t size) {
    void *p = realloc(ptr, size);
    if (!p) die("Out of memory");
    return p;
}

static void output_ensure(size_t need) {
    if (output_size + need > output_capacity) {
        output_capacity = (output_size + need) * 2;
        output_buffer = xrealloc(output_buffer, output_capacity);
    }
}

static void output_write(const void *data, size_t size) {
    output_ensure(size);
    memcpy(output_buffer + output_size, data, size);
    output_size += size;
}

static void output_write_u8(uint8_t v) {
    output_write(&v, 1);
}

static void output_write_u16(uint16_t v) {
    output_write(&v, 2);
}

static void output_write_u32(uint32_t v) {
    output_write(&v, 4);
}

static void output_pad(size_t alignment) {
    while (output_size % alignment) {
        output_write_u8(0);
    }
}

/* ========================================================================== */
/* ELF Parsing */
/* ========================================================================== */

static uint8_t *file_data = NULL;
static size_t file_size = 0;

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

    /* Check 32-bit */
    if (ehdr->e_ident[EI_CLASS] != ELFCLASS32) {
        fprintf(stderr, "Not a 32-bit ELF file\n");
        return false;
    }

    /* Check little-endian */
    if (ehdr->e_ident[EI_DATA] != ELFDATA2LSB) {
        fprintf(stderr, "Not a little-endian ELF file\n");
        return false;
    }

    /* Check relocatable */
    if (ehdr->e_type != ET_REL) {
        fprintf(stderr, "Not a relocatable object file\n");
        return false;
    }

    /* Check i386 */
    if (ehdr->e_machine != EM_386) {
        fprintf(stderr, "Not an i386 ELF file\n");
        return false;
    }

    /* Get section headers */
    Elf32_Shdr *shdrs = (Elf32_Shdr *)(file_data + ehdr->e_shoff);
    int shnum = ehdr->e_shnum;

    /* Get section name string table */
    Elf32_Shdr *shstrtab = &shdrs[ehdr->e_shstrndx];
    const char *shstrtab_data = (const char *)(file_data + shstrtab->sh_offset);

    /* Find symbol table and string table */
    Elf32_Shdr *symtab_shdr = NULL;
    const char *strtab_data = NULL;
    int symtab_idx = -1;

    for (int i = 0; i < shnum; i++) {
        if (shdrs[i].sh_type == SHT_SYMTAB) {
            symtab_shdr = &shdrs[i];
            symtab_idx = i;
            /* String table is linked */
            Elf32_Shdr *strtab_shdr = &shdrs[shdrs[i].sh_link];
            strtab_data = (const char *)(file_data + strtab_shdr->sh_offset);
            break;
        }
    }

    if (!symtab_shdr) {
        fprintf(stderr, "No symbol table found\n");
        return false;
    }

    /* Parse sections we care about */
    for (int i = 0; i < shnum; i++) {
        Elf32_Shdr *shdr = &shdrs[i];
        const char *name = shstrtab_data + shdr->sh_name;

        /* Skip null section */
        if (i == 0) continue;

        /* Only process PROGBITS and NOBITS */
        if (shdr->sh_type != SHT_PROGBITS && shdr->sh_type != SHT_NOBITS) {
            continue;
        }

        /* Skip debug sections */
        if (strncmp(name, ".debug", 6) == 0) continue;
        if (strncmp(name, ".note", 5) == 0) continue;
        if (strncmp(name, ".comment", 8) == 0) continue;

        /* Add section */
        if (num_sections >= MAX_SECTIONS) die("Too many sections");

        section_t *sec = &sections[num_sections];
        sec->name = name;
        sec->size = shdr->sh_size;
        sec->sh_type = shdr->sh_type;
        sec->sh_flags = shdr->sh_flags;
        sec->elf_index = i;

        if (shdr->sh_type == SHT_PROGBITS) {
            sec->data = xmalloc(shdr->sh_size);
            memcpy(sec->data, file_data + shdr->sh_offset, shdr->sh_size);
        } else {
            sec->data = NULL;  /* BSS */
        }

        /* Track important sections */
        if (strcmp(name, ".text") == 0) text_section = num_sections;
        else if (strcmp(name, ".data") == 0) data_section = num_sections;
        else if (strcmp(name, ".rodata") == 0) rodata_section = num_sections;
        else if (strcmp(name, ".bss") == 0) bss_section = num_sections;

        printf("Section [%d] %s: size=%zu flags=0x%x\n",
               num_sections, name, sec->size, shdr->sh_flags);

        num_sections++;
    }

    /* Parse symbols */
    Elf32_Sym *syms = (Elf32_Sym *)(file_data + symtab_shdr->sh_offset);
    int nsyms = symtab_shdr->sh_size / sizeof(Elf32_Sym);

    for (int i = 0; i < nsyms; i++) {
        Elf32_Sym *sym = &syms[i];
        const char *name = strtab_data + sym->st_name;

        /* Skip empty names */
        if (!name[0]) continue;

        /* Skip section symbols */
        if (ELF32_ST_TYPE(sym->st_info) == STT_SECTION) continue;
        if (ELF32_ST_TYPE(sym->st_info) == STT_FILE) continue;

        if (num_symbols >= MAX_SYMBOLS) die("Too many symbols");

        symbol_t *s = &symbols[num_symbols];
        s->name = name;
        s->value = sym->st_value;
        s->size = sym->st_size;
        s->type = ELF32_ST_TYPE(sym->st_info);
        s->bind = ELF32_ST_BIND(sym->st_info);

        /* Map ELF section index to our section index */
        if (sym->st_shndx == SHN_UNDEF) {
            s->section = -1;  /* External */
        } else if (sym->st_shndx == SHN_ABS) {
            s->section = -2;  /* Absolute */
        } else {
            s->section = find_section_by_elf_index(sym->st_shndx);
        }

        printf("Symbol [%d] %s: value=0x%x section=%d bind=%d\n",
               num_symbols, name, s->value, s->section, s->bind);

        num_symbols++;
    }

    /* Parse relocations */
    for (int i = 0; i < shnum; i++) {
        Elf32_Shdr *shdr = &shdrs[i];

        if (shdr->sh_type != SHT_REL && shdr->sh_type != SHT_RELA) {
            continue;
        }

        /* Find target section */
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
                r->addend = 0;

                /* For REL, addend is in the section data */
                if (sections[target_sec].data) {
                    memcpy(&r->addend, sections[target_sec].data + r->offset, 4);
                }

                printf("Reloc in %s: offset=0x%x type=%d sym=%d\n",
                       sections[target_sec].name, r->offset, r->type, r->symbol);

                num_relocs++;
            }
        } else {
            Elf32_Rela *relas = (Elf32_Rela *)(file_data + shdr->sh_offset);
            int nrelas = shdr->sh_size / sizeof(Elf32_Rela);

            for (int j = 0; j < nrelas; j++) {
                if (num_relocs >= MAX_RELOCS) die("Too many relocations");

                reloc_t *r = &relocs[num_relocs];
                r->offset = relas[j].r_offset;
                r->type = ELF32_R_TYPE(relas[j].r_info);
                r->symbol = ELF32_R_SYM(relas[j].r_info);
                r->section = target_sec;
                r->addend = relas[j].r_addend;

                printf("Reloc in %s: offset=0x%x type=%d sym=%d addend=%d\n",
                       sections[target_sec].name, r->offset, r->type, r->symbol, r->addend);

                num_relocs++;
            }
        }
    }

    return true;
}

/* ========================================================================== */
/* D32 Generation */
/* ========================================================================== */

/* Track layout for final output */
static uint32_t code_offset = 0;
static uint32_t code_size = 0;
static uint32_t data_offset = 0;
static uint32_t data_size = 0;
static uint32_t bss_size_total = 0;

/* Map from our section index to offset in output */
static uint32_t section_offsets[MAX_SECTIONS];

static int find_symbol_by_name(const char *name) {
    for (int i = 0; i < num_symbols; i++) {
        if (strcmp(symbols[i].name, name) == 0) {
            return i;
        }
    }
    return -1;
}

static void generate_d32(const char *output_path) {
    /* Reserve space for header */
    d32_header_t hdr;
    memset(&hdr, 0, sizeof(hdr));
    hdr.magic = D32_MAGIC;
    hdr.version = D32_VERSION;

    output_ensure(sizeof(hdr));
    output_size = sizeof(hdr);  /* Skip header for now */

    /* Layout: code (.text), then data (.data, .rodata), then bss info */

    /* Write code section */
    output_pad(16);
    code_offset = output_size;

    if (text_section >= 0 && sections[text_section].data) {
        section_offsets[text_section] = 0;  /* Code starts at 0 */
        output_write(sections[text_section].data, sections[text_section].size);
        code_size = sections[text_section].size;
    }

    /* Write data section (includes .data and .rodata) */
    output_pad(16);
    data_offset = output_size;

    uint32_t data_cursor = 0;

    if (data_section >= 0 && sections[data_section].data) {
        section_offsets[data_section] = data_cursor;
        output_write(sections[data_section].data, sections[data_section].size);
        data_cursor += sections[data_section].size;
    }

    if (rodata_section >= 0 && sections[rodata_section].data) {
        output_pad(4);
        section_offsets[rodata_section] = output_size - data_offset;
        output_write(sections[rodata_section].data, sections[rodata_section].size);
    }

    data_size = output_size - data_offset;

    /* BSS size */
    if (bss_section >= 0) {
        section_offsets[bss_section] = data_size;  /* BSS follows data */
        bss_size_total = sections[bss_section].size;
    }

    /* Find entry point */
    int entry_idx = find_symbol_by_name(entry_symbol);
    uint32_t entry_point = 0;

    if (entry_idx >= 0) {
        symbol_t *sym = &symbols[entry_idx];
        if (sym->section == text_section) {
            entry_point = sym->value;
            printf("Entry point '%s' at offset 0x%x\n", entry_symbol, entry_point);
        } else {
            fprintf(stderr, "Warning: Entry symbol '%s' not in .text\n", entry_symbol);
        }
    } else {
        fprintf(stderr, "Warning: Entry symbol '%s' not found\n", entry_symbol);
    }

    /* Generate relocations */
    output_pad(4);
    uint32_t reloc_offset = output_size;
    uint16_t reloc_count = 0;

    for (int i = 0; i < num_relocs; i++) {
        reloc_t *r = &relocs[i];

        /* Only handle R_386_32 (absolute) relocations for now */
        /* R_386_PC32 relocations don't need runtime fixup */
        if (r->type != R_386_32) {
            continue;
        }

        d32_reloc_t d32r;
        d32r.offset = r->offset;
        d32r.type = D32_R_ABS32;

        /* Determine which output section this is in */
        if (r->section == text_section) {
            d32r.section = D32_SECTION_CODE;
        } else if (r->section == data_section || r->section == rodata_section) {
            d32r.section = D32_SECTION_DATA;
            d32r.offset += section_offsets[r->section];
        } else {
            continue;  /* Skip relocations in other sections */
        }

        d32r.reserved = 0;

        output_write(&d32r, sizeof(d32r));
        reloc_count++;

        printf("D32 Reloc: offset=0x%x section=%d\n", d32r.offset, d32r.section);
    }

    /* Generate exports (global function symbols) */
    output_pad(4);
    uint32_t export_offset = output_size;
    uint16_t export_count = 0;

    for (int i = 0; i < num_symbols; i++) {
        symbol_t *sym = &symbols[i];

        /* Only export global functions in .text */
        if (sym->bind != STB_GLOBAL) continue;
        if (sym->type != STT_FUNC) continue;
        if (sym->section != text_section) continue;

        d32_export_t exp;
        exp.offset = sym->value;
        exp.namelen = strlen(sym->name) + 1;

        output_write(&exp, sizeof(exp));
        output_write(sym->name, exp.namelen);

        export_count++;

        printf("Export: %s at 0x%x\n", sym->name, exp.offset);
    }

    /* Fill in header */
    hdr.code_offset = code_offset;
    hdr.code_size = code_size;
    hdr.data_offset = data_offset;
    hdr.data_size = data_size;
    hdr.bss_size = bss_size_total;
    hdr.entry_point = entry_point;
    hdr.reloc_offset = reloc_offset;
    hdr.reloc_count = reloc_count;
    hdr.export_offset = export_offset;
    hdr.export_count = export_count;

    memcpy(output_buffer, &hdr, sizeof(hdr));

    /* Write output file */
    FILE *f = fopen(output_path, "wb");
    if (!f) {
        fprintf(stderr, "Cannot create output file: %s\n", output_path);
        exit(1);
    }

    fwrite(output_buffer, 1, output_size, f);
    fclose(f);

    printf("\nD32 file created: %s\n", output_path);
    printf("  Code:    %u bytes at offset 0x%x\n", code_size, code_offset);
    printf("  Data:    %u bytes at offset 0x%x\n", data_size, data_offset);
    printf("  BSS:     %u bytes\n", bss_size_total);
    printf("  Relocs:  %u entries\n", reloc_count);
    printf("  Exports: %u symbols\n", export_count);
    printf("  Total:   %zu bytes\n", output_size);
}

/* ========================================================================== */
/* Main */
/* ========================================================================== */

static void usage(const char *prog) {
    fprintf(stderr, "D32 Packer - Converts ELF32 object files to D32 format\n\n");
    fprintf(stderr, "Usage: %s input.o [-o output.d32] [-e entry_symbol]\n\n", prog);
    fprintf(stderr, "Options:\n");
    fprintf(stderr, "  -o FILE    Output file (default: input.d32)\n");
    fprintf(stderr, "  -e SYMBOL  Entry point symbol (default: _main)\n");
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
            strcpy(buf + len, ".d32");
        } else {
            snprintf(buf, sizeof(buf), "%s.d32", input_file);
        }
        output_file = buf;
    }

    printf("D32 Packer\n");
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

    /* Generate D32 */
    generate_d32(output_file);

    return 0;
}

