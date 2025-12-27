/*
 * SREL - Simple RELocation Format
 *
 * A minimal relocatable binary format for the D32 loader.
 * Much simpler than full D32 - just code with base relocations.
 *
 * Format:
 *   Header (12 bytes)
 *   Relocation table (reloc_count * 2 bytes)
 *   Code section (code_size bytes)
 *
 * Relocations are simple: for each entry, add the load base address
 * to the 32-bit value at that offset in the code section.
 */

#ifndef SREL_H
#define SREL_H

#include <stdint.h>

/* Magic number: "SR" */
#define SREL_MAGIC  0x5253  /* "SR" in little-endian */

#pragma pack(push, 1)

/*
 * SREL Header (12 bytes)
 *
 * +--------+--------+
 * |  magic ("SR")   |  0x00
 * +--------+--------+
 * |  entry_offset   |  0x02
 * +--------+--------+--------+--------+
 * |           code_size               |  0x04
 * +--------+--------+--------+--------+
 * |          reloc_count              |  0x08
 * +--------+--------+--------+--------+
 */
typedef struct {
    uint16_t magic;         /* SREL_MAGIC */
    uint16_t entry;         /* Entry point offset from code start */
    uint32_t code_size;     /* Size of code section in bytes */
    uint32_t reloc_count;   /* Number of relocation entries */
    /* Followed by: uint16_t relocs[reloc_count] */
    /* Followed by: uint8_t code[code_size] */
} srel_header_t;

#pragma pack(pop)

/* Calculate offset to relocation table */
#define SREL_RELOC_OFFSET  sizeof(srel_header_t)

/* Calculate offset to code section */
#define SREL_CODE_OFFSET(hdr) \
    (SREL_RELOC_OFFSET + (hdr)->reloc_count * sizeof(uint16_t))

#endif /* SREL_H */

