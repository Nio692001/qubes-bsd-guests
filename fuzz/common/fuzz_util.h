/* SPDX-License-Identifier: BSD-3-Clause */
/*
 * Common fuzzing utilities shared by the BSD guest fuzz drivers.
 */
#ifndef FUZZ_UTIL_H
#define FUZZ_UTIL_H

#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

/* Structured failure reporting so campaigns and check-harness.sh can classify
 * distinct invariant violations cleanly. */
#define FUZZ_BUG(tag, fmt, ...) do { \
	fprintf(stderr, "FUZZ_BUG[%s]: " fmt "\n", (tag), ##__VA_ARGS__); \
	fflush(stderr); \
	abort(); \
} while (0)

/* Seeded PRNG (xorshift64*). */
static inline uint64_t fuzz_rand(uint64_t *s)
{
	uint64_t x = *s ? *s : 0x9E3779B97F4A7C15ULL;

	x ^= x >> 12;
	x ^= x << 25;
	x ^= x >> 27;
	*s = x;
	return x * 0x2545F4914F6CDD1DULL;
}

/* Bounded little-endian cursor over fuzz input; missing bytes read as zero. */
struct fuzz_cursor {
	const uint8_t *p;
	size_t n;
};

static inline uint8_t fuzz_u8(struct fuzz_cursor *c)
{
	uint8_t v = 0;

	if (c->n > 0) {
		v = *c->p++;
		c->n--;
	}
	return v;
}

static inline uint16_t fuzz_u16(struct fuzz_cursor *c)
{
	uint16_t v = fuzz_u8(c);

	v |= (uint16_t)fuzz_u8(c) << 8;
	return v;
}

static inline uint32_t fuzz_u32(struct fuzz_cursor *c)
{
	uint32_t v = fuzz_u8(c);

	v |= (uint32_t)fuzz_u8(c) << 8;
	v |= (uint32_t)fuzz_u8(c) << 16;
	v |= (uint32_t)fuzz_u8(c) << 24;
	return v;
}

static inline size_t fuzz_bytes(struct fuzz_cursor *c, uint8_t *dst, size_t want)
{
	size_t got = want < c->n ? want : c->n;

	for (size_t i = 0; i < got; i++)
		dst[i] = c->p[i];
	c->p += got;
	c->n -= got;
	return got;
}

/* Optional weak hook used by tsan_runner.c to install initial seeds. */
void fuzz_register_seeds(void (*add)(const uint8_t *, size_t))
    __attribute__((weak));

#endif /* FUZZ_UTIL_H */
