/*
 * dhry_port.c — Bare-metal RISC-V port for the Three-SIPP-EN SoC.
 *
 * Provides:
 *   uart_putc()   — write one byte to the UART TX register (monitored by tb_chakra)
 *   dhr_printf()  — minimal printf (int, char, string via uart_putc)
 *   read_mtime()  — synthetic timer for Three-SIPP-EN (no CSRs / no CLINT)
 *   strcpy/strcmp/memset/memcpy — minimal freestanding libc stubs
 */
#include "dhry.h"
#include <stdarg.h>
#include <stdint.h>
#include <stddef.h>

/* ---- UART ----------------------------------------------------------------- */
#define UART_BASE 0x10000000U

void uart_putc(char c)
{
    volatile uint32_t *uart = (volatile uint32_t *)UART_BASE;
    *uart = (uint32_t)(unsigned char)c;
}

static void uart_puts(const char *s)
{
    while (*s) uart_putc(*s++);
}

/* ---- Freestanding string helpers ----------------------------------------- */
char *strcpy(char *dest, const char *src)
{
    char *d = dest;
    while ((*d++ = *src++))
        ;
    return dest;
}

int strcmp(const char *s1, const char *s2)
{
    while (*s1 && (*s1 == *s2)) {
        s1++;
        s2++;
    }
    return *(const unsigned char *)s1 - *(const unsigned char *)s2;
}

__attribute__((optimize("no-tree-loop-distribute-patterns")))
void *memset(void *dst, int c, size_t n)
{
    unsigned char *d = (unsigned char *)dst;
    while (n--) *d++ = (unsigned char)c;
    return dst;
}

__attribute__((optimize("no-tree-loop-distribute-patterns")))
void *memcpy(void *dst, const void *src, size_t n)
{
    unsigned char *d = (unsigned char *)dst;
    const unsigned char *s = (const unsigned char *)src;
    while (n--) *d++ = *s++;
    return dst;
}

/* ---- Minimal printf ------------------------------------------------------- */
int dhr_printf(const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    int count = 0;
    while (*fmt) {
        if (*fmt != '%') {
            uart_putc(*fmt++);
            count++;
            continue;
        }
        fmt++;  /* skip '%' */

        char pad = ' ';
        if (*fmt == '0') { pad = '0'; fmt++; }
        int width = 0;
        while (*fmt >= '0' && *fmt <= '9')
            width = width * 10 + (*fmt++ - '0');

        switch (*fmt) {
            case 'd': {
                int v = va_arg(ap, int);
                char tmp[12]; int n = 0;
                if (v < 0) { uart_putc('-'); v = -v; count++; }
                unsigned uv = (unsigned)v;
                if (uv == 0) tmp[n++] = '0';
                while (uv) { tmp[n++] = '0' + uv % 10; uv /= 10; }
                for (int p = n; p < width; p++) { uart_putc(pad); count++; }
                for (int i = n - 1; i >= 0; i--) { uart_putc(tmp[i]); count++; }
                break;
            }
            case 'u': {
                uint32_t v = va_arg(ap, uint32_t);
                char tmp[12]; int n = 0;
                if (v == 0) tmp[n++] = '0';
                while (v) { tmp[n++] = '0' + v % 10; v /= 10; }
                for (int p = n; p < width; p++) { uart_putc(pad); count++; }
                for (int i = n - 1; i >= 0; i--) { uart_putc(tmp[i]); count++; }
                break;
            }
            case 'x': {
                uint32_t v = va_arg(ap, uint32_t);
                char tmp[9]; int n = 0;
                if (v == 0) tmp[n++] = '0';
                while (v) { tmp[n++] = "0123456789abcdef"[v % 16]; v /= 16; }
                for (int p = n; p < width; p++) { uart_putc(pad); count++; }
                for (int i = n - 1; i >= 0; i--) { uart_putc(tmp[i]); count++; }
                break;
            }
            case 'c':
                uart_putc((char)va_arg(ap, int)); count++;
                break;
            case 's': {
                const char *s = va_arg(ap, const char *);
                while (*s) { uart_putc(*s++); count++; }
                break;
            }
            case '%':
                uart_putc('%'); count++;
                break;
            default:
                uart_putc('%'); uart_putc(*fmt); count += 2;
                break;
        }
        fmt++;
    }
    va_end(ap);
    return count;
}

/* ---- Timer ---------------------------------------------------------------- */
#define CYCLE_ADDR 0x80007FFCU

uint32_t read_mtime(void)
{
    volatile uint32_t *mcycle = (volatile uint32_t *)CYCLE_ADDR;
    return *mcycle;
}
