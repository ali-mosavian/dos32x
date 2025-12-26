/*
 * Minimal ELF Header Definitions
 *
 * This provides the ELF structures needed by d32pack on systems
 * that don't have a native elf.h (like macOS).
 */

#ifndef ELF_H
#define ELF_H

#include <stdint.h>

/* ========================================================================== */
/* ELF Types */
/* ========================================================================== */

typedef uint32_t Elf32_Addr;
typedef uint16_t Elf32_Half;
typedef uint32_t Elf32_Off;
typedef int32_t  Elf32_Sword;
typedef uint32_t Elf32_Word;

/* ========================================================================== */
/* ELF Header */
/* ========================================================================== */

#define EI_NIDENT   16

typedef struct {
    unsigned char e_ident[EI_NIDENT];   /* ELF identification */
    Elf32_Half    e_type;               /* Object file type */
    Elf32_Half    e_machine;            /* Machine type */
    Elf32_Word    e_version;            /* Object file version */
    Elf32_Addr    e_entry;              /* Entry point address */
    Elf32_Off     e_phoff;              /* Program header offset */
    Elf32_Off     e_shoff;              /* Section header offset */
    Elf32_Word    e_flags;              /* Processor-specific flags */
    Elf32_Half    e_ehsize;             /* ELF header size */
    Elf32_Half    e_phentsize;          /* Size of program header entry */
    Elf32_Half    e_phnum;              /* Number of program header entries */
    Elf32_Half    e_shentsize;          /* Size of section header entry */
    Elf32_Half    e_shnum;              /* Number of section header entries */
    Elf32_Half    e_shstrndx;           /* Section name string table index */
} Elf32_Ehdr;

/* e_ident indices */
#define EI_MAG0     0       /* File identification */
#define EI_MAG1     1
#define EI_MAG2     2
#define EI_MAG3     3
#define EI_CLASS    4       /* File class */
#define EI_DATA     5       /* Data encoding */
#define EI_VERSION  6       /* File version */
#define EI_OSABI    7       /* OS/ABI identification */
#define EI_ABIVERSION 8     /* ABI version */

/* ELF magic */
#define ELFMAG0     0x7f
#define ELFMAG1     'E'
#define ELFMAG2     'L'
#define ELFMAG3     'F'
#define ELFMAG      "\177ELF"
#define SELFMAG     4

/* e_ident[EI_CLASS] */
#define ELFCLASSNONE    0   /* Invalid class */
#define ELFCLASS32      1   /* 32-bit objects */
#define ELFCLASS64      2   /* 64-bit objects */

/* e_ident[EI_DATA] */
#define ELFDATANONE     0   /* Invalid data encoding */
#define ELFDATA2LSB     1   /* Little-endian */
#define ELFDATA2MSB     2   /* Big-endian */

/* e_type */
#define ET_NONE     0       /* No file type */
#define ET_REL      1       /* Relocatable file */
#define ET_EXEC     2       /* Executable file */
#define ET_DYN      3       /* Shared object file */
#define ET_CORE     4       /* Core file */

/* e_machine */
#define EM_NONE     0       /* No machine */
#define EM_386      3       /* Intel 80386 */

/* ========================================================================== */
/* Section Header */
/* ========================================================================== */

typedef struct {
    Elf32_Word    sh_name;      /* Section name (string table index) */
    Elf32_Word    sh_type;      /* Section type */
    Elf32_Word    sh_flags;     /* Section flags */
    Elf32_Addr    sh_addr;      /* Section virtual address */
    Elf32_Off     sh_offset;    /* Section file offset */
    Elf32_Word    sh_size;      /* Section size in bytes */
    Elf32_Word    sh_link;      /* Link to another section */
    Elf32_Word    sh_info;      /* Additional section information */
    Elf32_Word    sh_addralign; /* Section alignment */
    Elf32_Word    sh_entsize;   /* Entry size if section holds table */
} Elf32_Shdr;

/* sh_type */
#define SHT_NULL        0       /* Inactive section header */
#define SHT_PROGBITS    1       /* Program-defined information */
#define SHT_SYMTAB      2       /* Symbol table */
#define SHT_STRTAB      3       /* String table */
#define SHT_RELA        4       /* Relocation entries with addends */
#define SHT_HASH        5       /* Symbol hash table */
#define SHT_DYNAMIC     6       /* Dynamic linking information */
#define SHT_NOTE        7       /* Notes */
#define SHT_NOBITS      8       /* Uninitialized space */
#define SHT_REL         9       /* Relocation entries without addends */
#define SHT_SHLIB       10      /* Reserved */
#define SHT_DYNSYM      11      /* Dynamic symbol table */

/* sh_flags */
#define SHF_WRITE       0x1     /* Writable */
#define SHF_ALLOC       0x2     /* Occupies memory during execution */
#define SHF_EXECINSTR   0x4     /* Executable */

/* Special section indices */
#define SHN_UNDEF       0       /* Undefined section reference */
#define SHN_ABS         0xFFF1  /* Absolute values */
#define SHN_COMMON      0xFFF2  /* Common symbols */

/* ========================================================================== */
/* Symbol Table Entry */
/* ========================================================================== */

typedef struct {
    Elf32_Word    st_name;      /* Symbol name (string table index) */
    Elf32_Addr    st_value;     /* Symbol value */
    Elf32_Word    st_size;      /* Symbol size */
    unsigned char st_info;      /* Symbol type and binding */
    unsigned char st_other;     /* Symbol visibility */
    Elf32_Half    st_shndx;     /* Section index */
} Elf32_Sym;

/* Symbol binding (high 4 bits of st_info) */
#define STB_LOCAL   0           /* Local symbol */
#define STB_GLOBAL  1           /* Global symbol */
#define STB_WEAK    2           /* Weak symbol */

/* Symbol type (low 4 bits of st_info) */
#define STT_NOTYPE  0           /* Unspecified type */
#define STT_OBJECT  1           /* Data object */
#define STT_FUNC    2           /* Function */
#define STT_SECTION 3           /* Section */
#define STT_FILE    4           /* File name */

/* Macros for st_info */
#define ELF32_ST_BIND(info)     ((info) >> 4)
#define ELF32_ST_TYPE(info)     ((info) & 0xf)
#define ELF32_ST_INFO(bind, type) (((bind) << 4) + ((type) & 0xf))

/* ========================================================================== */
/* Relocation Entries */
/* ========================================================================== */

typedef struct {
    Elf32_Addr    r_offset;     /* Address of reference */
    Elf32_Word    r_info;       /* Symbol index and type of relocation */
} Elf32_Rel;

typedef struct {
    Elf32_Addr    r_offset;     /* Address of reference */
    Elf32_Word    r_info;       /* Symbol index and type of relocation */
    Elf32_Sword   r_addend;     /* Constant part of expression */
} Elf32_Rela;

/* Macros for r_info */
#define ELF32_R_SYM(info)       ((info) >> 8)
#define ELF32_R_TYPE(info)      ((unsigned char)(info))
#define ELF32_R_INFO(sym, type) (((sym) << 8) + (unsigned char)(type))

/* i386 relocation types */
#define R_386_NONE      0       /* No relocation */
#define R_386_32        1       /* Direct 32 bit */
#define R_386_PC32      2       /* PC relative 32 bit */
#define R_386_GOT32     3       /* 32 bit GOT entry */
#define R_386_PLT32     4       /* 32 bit PLT address */
#define R_386_COPY      5       /* Copy symbol at runtime */
#define R_386_GLOB_DAT  6       /* Create GOT entry */
#define R_386_JMP_SLOT  7       /* Create PLT entry */
#define R_386_RELATIVE  8       /* Adjust by program base */

#endif /* ELF_H */

