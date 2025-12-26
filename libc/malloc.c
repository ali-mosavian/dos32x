/*
 * D32 Micro libc - Memory Allocator
 *
 * This is a simple memory allocator suitable for the D32 runtime.
 * Instead of integrating the full dlmalloc, we provide a simpler
 * implementation that's easier to port to a freestanding environment.
 *
 * This allocator uses a simple free-list with first-fit allocation.
 * It's not as efficient as dlmalloc but is much simpler and works
 * well for typical DOS program usage patterns.
 *
 * For production use, consider integrating dlmalloc or similar.
 */

#include <stddef.h>
#include <stdint.h>

/* External functions */
extern void *memset(void *s, int c, unsigned int n);

/* ========================================================================== */
/* Configuration */
/* ========================================================================== */

/* Minimum allocation size (including header) */
#define MIN_ALLOC_SIZE  32

/* Alignment for allocations */
#define ALIGNMENT       16

/* ========================================================================== */
/* Block Header */
/* ========================================================================== */

/*
 * Each block has a header:
 * +--------+--------+--------+--------+
 * |         size (including header)   |
 * +--------+--------+--------+--------+
 * |         prev_size                 |
 * +--------+--------+--------+--------+
 * |  flags |       next_free          |
 * +--------+--------+--------+--------+
 * |              prev_free            |
 * +--------+--------+--------+--------+
 *
 * Flags:
 *   Bit 0: 1 = in use, 0 = free
 */

typedef struct block_header {
    uint32_t size;              /* Size including header */
    uint32_t prev_size;         /* Size of previous block (for coalescing) */
    struct block_header *next_free;
    struct block_header *prev_free;
} block_header_t;

#define HEADER_SIZE     sizeof(block_header_t)
#define FLAG_INUSE      1

#define GET_SIZE(b)     ((b)->size & ~FLAG_INUSE)
#define IS_FREE(b)      (!((b)->size & FLAG_INUSE))
#define SET_FREE(b)     ((b)->size &= ~FLAG_INUSE)
#define SET_INUSE(b)    ((b)->size |= FLAG_INUSE)

/* ========================================================================== */
/* Free List */
/* ========================================================================== */

/* Head of free list (dummy node) */
static block_header_t free_list_head = {
    .size = 0,
    .prev_size = 0,
    .next_free = &free_list_head,
    .prev_free = &free_list_head
};

/* Heap state */
static uint8_t *heap_start = NULL;
static uint8_t *heap_end = NULL;
static int heap_initialized = 0;

/* ========================================================================== */
/* Heap Initialization */
/* ========================================================================== */

/*
 * Initialize the heap with a pre-allocated memory region.
 * Must be called before any malloc/free operations.
 *
 * base: Start of heap memory region
 * size: Size of heap in bytes
 */
void malloc_init(void *base, uint32_t size) {
    if (heap_initialized || !base || size < MIN_ALLOC_SIZE) {
        return;
    }

    /* Align base to 16 bytes */
    uint32_t addr = (uint32_t)base;
    uint32_t aligned = (addr + ALIGNMENT - 1) & ~(ALIGNMENT - 1);
    size -= (aligned - addr);
    size &= ~(ALIGNMENT - 1);  /* Align size down */

    heap_start = (uint8_t *)aligned;
    heap_end = heap_start + size;

    /* Create a single free block spanning the entire heap */
    block_header_t *block = (block_header_t *)heap_start;
    block->size = size;
    block->prev_size = 0;
    SET_FREE(block);

    /* Add to free list */
    block->next_free = &free_list_head;
    block->prev_free = &free_list_head;
    free_list_head.next_free = block;
    free_list_head.prev_free = block;

    heap_initialized = 1;
}

/* ========================================================================== */
/* Free List Operations */
/* ========================================================================== */

static void add_to_free_list(block_header_t *block) {
    /* Insert at head of free list */
    block->next_free = free_list_head.next_free;
    block->prev_free = &free_list_head;
    free_list_head.next_free->prev_free = block;
    free_list_head.next_free = block;
}

static void remove_from_free_list(block_header_t *block) {
    block->prev_free->next_free = block->next_free;
    block->next_free->prev_free = block->prev_free;
    block->next_free = NULL;
    block->prev_free = NULL;
}

/* ========================================================================== */
/* Block Operations */
/* ========================================================================== */

/*
 * Get pointer to next block in memory.
 */
static block_header_t *next_block(block_header_t *block) {
    uint8_t *next = (uint8_t *)block + GET_SIZE(block);
    if (next >= heap_end) {
        return NULL;
    }
    return (block_header_t *)next;
}

/*
 * Get pointer to previous block in memory.
 */
static block_header_t *prev_block(block_header_t *block) {
    if (block->prev_size == 0) {
        return NULL;
    }
    return (block_header_t *)((uint8_t *)block - block->prev_size);
}

/*
 * Split a block if it's large enough.
 * Returns the block to use (might be smaller than original).
 */
static block_header_t *split_block(block_header_t *block, uint32_t needed) {
    uint32_t total = GET_SIZE(block);
    uint32_t remaining = total - needed;

    /* Only split if remainder is large enough */
    if (remaining < MIN_ALLOC_SIZE) {
        return block;
    }

    /* Create new free block */
    block_header_t *new_block = (block_header_t *)((uint8_t *)block + needed);
    new_block->size = remaining;
    new_block->prev_size = needed;
    SET_FREE(new_block);

    /* Update next block's prev_size if it exists */
    block_header_t *next = next_block(new_block);
    if (next) {
        next->prev_size = remaining;
    }

    /* Shrink original block */
    block->size = needed | (block->size & FLAG_INUSE);

    /* Add new block to free list */
    add_to_free_list(new_block);

    return block;
}

/*
 * Try to coalesce with adjacent free blocks.
 */
static block_header_t *coalesce(block_header_t *block) {
    block_header_t *next = next_block(block);
    block_header_t *prev = prev_block(block);

    /* Coalesce with next block */
    if (next && IS_FREE(next)) {
        remove_from_free_list(next);
        block->size = GET_SIZE(block) + GET_SIZE(next);
        SET_FREE(block);

        /* Update the block after next */
        block_header_t *after_next = next_block(block);
        if (after_next) {
            after_next->prev_size = GET_SIZE(block);
        }
    }

    /* Coalesce with previous block */
    if (prev && IS_FREE(prev)) {
        remove_from_free_list(prev);
        prev->size = GET_SIZE(prev) + GET_SIZE(block);
        SET_FREE(prev);

        /* Update the block after current */
        block_header_t *after = next_block(prev);
        if (after) {
            after->prev_size = GET_SIZE(prev);
        }

        block = prev;
    }

    return block;
}

/* ========================================================================== */
/* Public API */
/* ========================================================================== */

/*
 * Allocate memory.
 */
void *malloc(size_t size) {
    if (size == 0) {
        return NULL;
    }

    /* Heap must be initialized with malloc_init() first */
    if (!heap_initialized) {
        return NULL;
    }

    /* Calculate required size with header and alignment */
    size_t needed = size + HEADER_SIZE;
    needed = (needed + ALIGNMENT - 1) & ~(ALIGNMENT - 1);
    if (needed < MIN_ALLOC_SIZE) {
        needed = MIN_ALLOC_SIZE;
    }

    /* Search free list for suitable block (first fit) */
    block_header_t *block = free_list_head.next_free;
    while (block != &free_list_head) {
        if (GET_SIZE(block) >= needed) {
            /* Found a suitable block */
            remove_from_free_list(block);

            /* Split if necessary */
            block = split_block(block, needed);

            /* Mark as in use */
            SET_INUSE(block);

            /* Return pointer after header */
            return (void *)((uint8_t *)block + HEADER_SIZE);
        }
        block = block->next_free;
    }

    /* No suitable block found */
    return NULL;
}

/*
 * Allocate and zero memory.
 */
void *calloc(size_t nmemb, size_t size) {
    size_t total = nmemb * size;

    /* Check for overflow */
    if (nmemb != 0 && total / nmemb != size) {
        return NULL;
    }

    void *ptr = malloc(total);
    if (ptr) {
        memset(ptr, 0, total);
    }
    return ptr;
}

/*
 * Free memory.
 */
void free(void *ptr) {
    if (!ptr) {
        return;
    }

    /* Get block header */
    block_header_t *block = (block_header_t *)((uint8_t *)ptr - HEADER_SIZE);

    /* Mark as free */
    SET_FREE(block);

    /* Coalesce with neighbors */
    block = coalesce(block);

    /* Add to free list */
    add_to_free_list(block);
}

/*
 * Reallocate memory.
 */
void *realloc(void *ptr, size_t size) {
    if (!ptr) {
        return malloc(size);
    }

    if (size == 0) {
        free(ptr);
        return NULL;
    }

    /* Get current block */
    block_header_t *block = (block_header_t *)((uint8_t *)ptr - HEADER_SIZE);
    size_t current_size = GET_SIZE(block) - HEADER_SIZE;

    /* If new size fits in current block, return same pointer */
    if (size <= current_size) {
        return ptr;
    }

    /* Try to expand by coalescing with next block */
    block_header_t *next = next_block(block);
    if (next && IS_FREE(next)) {
        size_t combined = GET_SIZE(block) + GET_SIZE(next);
        if (combined - HEADER_SIZE >= size) {
            /* Remove next from free list and expand */
            remove_from_free_list(next);
            block->size = combined | FLAG_INUSE;

            /* Update the block after next */
            block_header_t *after = next_block(block);
            if (after) {
                after->prev_size = combined;
            }

            return ptr;
        }
    }

    /* Need to allocate new block and copy */
    void *new_ptr = malloc(size);
    if (!new_ptr) {
        return NULL;
    }

    /* Copy old data */
    uint8_t *src = (uint8_t *)ptr;
    uint8_t *dst = (uint8_t *)new_ptr;
    for (size_t i = 0; i < current_size; i++) {
        dst[i] = src[i];
    }

    /* Free old block */
    free(ptr);

    return new_ptr;
}

