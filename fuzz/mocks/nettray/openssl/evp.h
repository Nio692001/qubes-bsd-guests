/* SPDX-License-Identifier: BSD-3-Clause */
/* Minimal host OpenSSL EVP mock for network-freebsd.h fuzzing. */
#ifndef FUZZ_MOCK_OPENSSL_EVP_H
#define FUZZ_MOCK_OPENSSL_EVP_H

#include <stddef.h>

int PKCS5_PBKDF2_HMAC_SHA1(const char *pass, int passlen,
    const unsigned char *salt, int saltlen, int iter, int keylen,
    unsigned char *out);

#endif /* FUZZ_MOCK_OPENSSL_EVP_H */
