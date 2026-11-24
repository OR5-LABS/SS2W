#include "coremark.h"
#include "core_portme.h"

#if VALIDATION_RUN
volatile ee_s32 seed1_volatile = 0x3415;
volatile ee_s32 seed2_volatile = 0x3415;
volatile ee_s32 seed3_volatile = 0x66;
#endif
#if PERFORMANCE_RUN
volatile ee_s32 seed1_volatile = 0x0;
volatile ee_s32 seed2_volatile = 0x0;
volatile ee_s32 seed3_volatile = 0x66;
#endif
#if PROFILE_RUN
volatile ee_s32 seed1_volatile = 0x8;
volatile ee_s32 seed2_volatile = 0x8;
volatile ee_s32 seed3_volatile = 0x8;
#endif
volatile ee_s32 seed4_volatile = ITERATIONS;
volatile ee_s32 seed5_volatile = 0;

static CORE_TICKS start_time_val, stop_time_val;

/*
 * Three-SIPP-EN microarchitecture note:
 * Three-SIPP-EN has no CSR file (no mcycle/minstret CSRs) and no CLINT / mtime timer peripheral.
 * barebones_clock() provides a synthetic timer based on call progression so that
 * elapsed time (stop_time_val - start_time_val) is strictly non-zero, avoiding
 * division by zero in CoreMark reporting.
 */
#define CYCLE_ADDR 0x80007FFC

CORE_TICKS barebones_clock(void) {
    volatile uint32_t *mcycle = (volatile uint32_t *)CYCLE_ADDR;
    return *mcycle;
}

void start_time(void) {
    start_time_val = barebones_clock();
}
void stop_time(void) {
    stop_time_val = barebones_clock();
}
CORE_TICKS get_time(void) {
    return stop_time_val - start_time_val;
}
secs_ret time_in_secs(CORE_TICKS ticks) {
    secs_ret retval = ((secs_ret)ticks) / (secs_ret)EE_TICKS_PER_SEC;
    return retval;
}

ee_u32 default_num_contexts = 1;

void portable_init(core_portable *p, int *argc, char *argv[]) {
    (void)argc;
    (void)argv;
    if (sizeof(ee_ptr_int) != sizeof(ee_u8 *)) {
        ee_printf("ERROR! Please define ee_ptr_int to a type that holds a pointer!\n");
    }
    if (sizeof(ee_u32) != 4) {
        ee_printf("ERROR! Please define ee_u32 to a 32b unsigned type!\n");
    }
    p->portable_id = 1;
}

void portable_fini(core_portable *p) {
    p->portable_id = 0;
}

/* Minimal libc stubs (needed with -nostdlib) */
__attribute__((optimize("no-tree-loop-distribute-patterns")))
void *memset(void *dst, int c, size_t n) {
    unsigned char *d = (unsigned char *)dst;
    while (n--) *d++ = (unsigned char)c;
    return dst;
}

__attribute__((optimize("no-tree-loop-distribute-patterns")))
void *memcpy(void *dst, const void *src, size_t n) {
    unsigned char *d = (unsigned char *)dst;
    const unsigned char *s = (const unsigned char *)src;
    while (n--) *d++ = *s++;
    return dst;
}

/* Console output via UART register at 0x10000000 (monitored by tb_chakra) */
void uart_send_char(char c) {
    volatile uint32_t *uart = (volatile uint32_t *)0x10000000;
    *uart = (uint32_t)(unsigned char)c;
}
