/* SPDX-License-Identifier: BSD-3-Clause */
/* Mock OpenBSD util.h for portable qubes-wifi-key.c fuzzing. */
#ifndef FUZZ_MOCK_UTIL_H
#define FUZZ_MOCK_UTIL_H

#include <stddef.h>
#include <stdint.h>

int fuzz_pkcs5_pbkdf2(const char *pass, size_t pass_len, const uint8_t *salt,
    size_t salt_len, uint8_t *key, size_t key_len, unsigned int rounds);

#define pkcs5_pbkdf2 fuzz_pkcs5_pbkdf2

#endif /* FUZZ_MOCK_UTIL_H */
