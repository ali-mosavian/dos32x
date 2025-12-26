/*
 * D32 Thunk Header
 *
 * Declarations for real mode / protected mode calling conventions.
 */

#ifndef THUNK_H
#define THUNK_H

#include <stdint.h>

/*
 * Real mode register structure.
 * Used for passing registers to/from real mode interrupts and calls.
 */
#pragma pack(push, 1)
typedef struct {
    uint32_t edi;
    uint32_t esi;
    uint32_t ebp;
    uint32_t reserved;
    uint32_t ebx;
    uint32_t edx;
    uint32_t ecx;
    uint32_t eax;
    uint16_t flags;
    uint16_t es;
    uint16_t ds;
    uint16_t fs;
    uint16_t gs;
    uint16_t ip;
    uint16_t cs;
    uint16_t sp;
    uint16_t ss;
} rm_regs_t;
#pragma pack(pop)

/* Size of the register structure */
extern uint32_t rm_regs_size;

/*
 * Call a real mode interrupt.
 *
 * @param intno  Interrupt number (0-255)
 * @param regs   Pointer to register structure (input/output)
 * @return       0 on success, -1 on error
 */
int rm_int(uint8_t intno, rm_regs_t *regs);

/*
 * Call a real mode far procedure.
 *
 * @param seg    Real mode segment
 * @param off    Real mode offset
 * @param regs   Pointer to register structure (input/output)
 * @return       0 on success, -1 on error
 */
int rm_call(uint16_t seg, uint16_t off, rm_regs_t *regs);

/*
 * Allocate a real mode callback.
 *
 * When real mode code calls the returned address, it will switch to
 * protected mode and call pm_proc.
 *
 * @param pm_proc   Protected mode procedure to call
 * @param regs      Register structure for callback
 * @param seg_out   Output: real mode segment
 * @param off_out   Output: real mode offset
 * @return          0 on success, -1 on error
 */
int rm_alloc_callback(void *pm_proc, rm_regs_t *regs,
                      uint16_t *seg_out, uint16_t *off_out);

/*
 * Free a real mode callback.
 *
 * @param seg   Real mode segment
 * @param off   Real mode offset
 * @return      0 on success, -1 on error
 */
int rm_free_callback(uint16_t seg, uint16_t off);

/*
 * PM Callback Handler
 *
 * This is called by DPMI when real mode code calls a registered callback.
 * It looks up the target function, marshals arguments, calls it, and returns.
 */
extern void pm_callback_handler(void);

/*
 * Register a PM function for RM callbacks.
 *
 * @param func       Protected mode function pointer
 * @param arg_count  Number of 16-bit arguments the function expects
 * @return           Callback index (0-63), or -1 on error
 */
int d32_register_callback(void *func, int arg_count);

/*
 * Unregister a callback.
 *
 * @param index  Callback index to unregister
 */
void d32_unregister_callback(int index);

/*
 * Get the function pointer for a callback index.
 *
 * @param index  Callback index
 * @return       Function pointer, or NULL if invalid
 */
void *d32_get_callback_func(int index);

/*
 * Common interrupt wrappers.
 * These call rm_int with the appropriate interrupt number.
 */
void int10h(rm_regs_t *regs);   /* Video BIOS */
void int13h(rm_regs_t *regs);   /* Disk BIOS */
void int16h(rm_regs_t *regs);   /* Keyboard BIOS */
void int21h(rm_regs_t *regs);   /* DOS */
void int33h(rm_regs_t *regs);   /* Mouse driver */

/*
 * Helper macros for register access.
 */
#define RM_AX(r)    ((uint16_t)(r)->eax)
#define RM_BX(r)    ((uint16_t)(r)->ebx)
#define RM_CX(r)    ((uint16_t)(r)->ecx)
#define RM_DX(r)    ((uint16_t)(r)->edx)
#define RM_SI(r)    ((uint16_t)(r)->esi)
#define RM_DI(r)    ((uint16_t)(r)->edi)

#define RM_AH(r)    ((uint8_t)((r)->eax >> 8))
#define RM_AL(r)    ((uint8_t)(r)->eax)
#define RM_BH(r)    ((uint8_t)((r)->ebx >> 8))
#define RM_BL(r)    ((uint8_t)(r)->ebx)
#define RM_CH(r)    ((uint8_t)((r)->ecx >> 8))
#define RM_CL(r)    ((uint8_t)(r)->ecx)
#define RM_DH(r)    ((uint8_t)((r)->edx >> 8))
#define RM_DL(r)    ((uint8_t)(r)->edx)

#define RM_CF(r)    ((r)->flags & 1)   /* Carry flag */

#endif /* THUNK_H */

