/*
 * DOS32X Binary Format Header
 * 
 * A simple relocatable 32-bit binary format for DOS protected mode.
 */

#ifndef D32_H
#define D32_H

#include <stdint.h>

/* Magic number: "D32X" */
#define D32_MAGIC       0x58323344  /* "D32X" in little-endian */
#define D32_VERSION     1

/* Relocation types */
#define D32_R_ABS32     0x01    /* Absolute 32-bit: add load base */
#define D32_R_REL32     0x02    /* PC-relative 32-bit: no fixup needed */

/* Symbol flags */
#define D32_SYM_EXPORT  0x01    /* Symbol is exported */
#define D32_SYM_IMPORT  0x02    /* Symbol is imported (unresolved) */

/*
 * D32X File Header (32 bytes)
 * 
 * +--------+--------+--------+--------+  0x00
 * |         magic ("D32X")            |
 * +--------+--------+--------+--------+  0x04
 * | version|  flags |    reserved     |
 * +--------+--------+--------+--------+  0x08
 * |           code_offset             |
 * +--------+--------+--------+--------+  0x0C
 * |           code_size               |
 * +--------+--------+--------+--------+  0x10
 * |           data_offset             |
 * +--------+--------+--------+--------+  0x14
 * |           data_size               |
 * +--------+--------+--------+--------+  0x18
 * |           bss_size                |
 * +--------+--------+--------+--------+  0x1C
 * |           entry_point             |
 * +--------+--------+--------+--------+  0x20
 * |           reloc_offset            |
 * +--------+--------+--------+--------+  0x24
 * |  reloc_count    |  export_count   |
 * +--------+--------+--------+--------+  0x28
 * |           export_offset           |
 * +--------+--------+--------+--------+  0x2C
 * |           reserved2               |
 * +--------+--------+--------+--------+  0x30
 */

#pragma pack(push, 1)

typedef struct {
    uint32_t magic;             /* D32_MAGIC */
    uint16_t version;           /* D32_VERSION */
    uint16_t flags;             /* Reserved flags */
    uint32_t code_offset;       /* Offset to code section */
    uint32_t code_size;         /* Size of code section */
    uint32_t data_offset;       /* Offset to data section */
    uint32_t data_size;         /* Size of initialized data */
    uint32_t bss_size;          /* Size of uninitialized data */
    uint32_t entry_point;       /* Entry point offset (from code base) */
    uint32_t reloc_offset;      /* Offset to relocation table */
    uint16_t reloc_count;       /* Number of relocations */
    uint16_t export_count;      /* Number of exports */
    uint32_t export_offset;     /* Offset to export table */
    uint16_t import_count;      /* Number of imports (unresolved symbols) */
    uint16_t reserved;          /* Padding */
    uint32_t import_offset;     /* Offset to import table */
} d32_header_t;

/*
 * Relocation Entry (8 bytes)
 * 
 * +--------+--------+--------+--------+
 * |           offset                  |  Offset from section start
 * +--------+--------+--------+--------+
 * |  type  | section| target |reserved|  Type and sections
 * +--------+--------+--------+--------+
 * 
 * section: where to patch (0=code, 1=data)
 * target:  what the value references (0=code, 1=data, 2=bss)
 */

typedef struct {
    uint32_t offset;            /* Offset within section to patch */
    uint8_t  type;              /* Relocation type (D32_R_*) */
    uint8_t  section;           /* Patch section (0=code, 1=data) */
    uint8_t  target;            /* Target section (0=code, 1=data, 2=bss) */
    uint8_t  reserved;          /* Padding */
} d32_reloc_t;

/*
 * Export Entry (variable size)
 * 
 * +--------+--------+--------+--------+
 * |           offset                  |  Offset from code base
 * +--------+--------+--------+--------+
 * |  namelen (includes null)          |
 * +--------+--------+--------+--------+
 * |  name (null-terminated) ...       |
 * +--------+--------+...+-------------+
 */

typedef struct {
    uint32_t offset;            /* Offset from code base */
    uint32_t namelen;           /* Length of name including null */
    /* char name[] follows */
} d32_export_t;

/*
 * Import Entry (variable size)
 * 
 * For unresolved symbols that should be provided by the runtime.
 * Each import has associated relocations that need patching.
 * 
 * +--------+--------+--------+--------+
 * |  namelen (includes null)          |
 * +--------+--------+--------+--------+
 * |  name (null-terminated) ...       |
 * +--------+--------+...+-------------+
 */

typedef struct {
    uint32_t namelen;           /* Length of name including null */
    /* char name[] follows */
    /* Then: uint16_t reloc_count, followed by reloc_count uint32_t offsets */
} d32_import_t;

#pragma pack(pop)

/* Section indices */
#define D32_SECTION_CODE    0
#define D32_SECTION_DATA    1

/* Helper macro to check magic */
#define D32_CHECK_MAGIC(hdr) ((hdr)->magic == D32_MAGIC)

#endif /* D32_H */

