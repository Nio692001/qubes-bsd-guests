/* SPDX-License-Identifier: BSD-3-Clause */
/*
 * Minimal standalone corpus and seed replay runner for native OpenBSD
 * compilation (without libFuzzer) under MALLOC_OPTIONS=CFGUJ and
 * -fstack-protector-strong.
 */
#include <dirent.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#include "fuzz_util.h"

extern int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size);

static unsigned long replay_inputs;
static unsigned long long replay_bytes;

static void replay_one(const uint8_t *data, size_t size)
{
	/* Exact-size heap copy so OpenBSD MALLOC_OPTIONS=CFGUJ guard pages
	 * and canaries catch any 1-byte over-read or over-write. */
	uint8_t *buf = NULL;

	if (size > 0) {
		buf = malloc(size);
		if (!buf) {
			fprintf(stderr, "replay_main: malloc(%zu) failed\n", size);
			exit(2);
		}
		memcpy(buf, data, size);
	} else {
		buf = malloc(1);
		if (!buf) {
			fprintf(stderr, "replay_main: malloc(1) failed\n");
			exit(2);
		}
	}
	(void)LLVMFuzzerTestOneInput(buf, size);
	free(buf);
	replay_inputs++;
	replay_bytes += (unsigned long long)size;
}

static void replay_file(const char *path)
{
	struct stat st;
	if (stat(path, &st) != 0 || !S_ISREG(st.st_mode))
		return;
	if (st.st_size < 0 || st.st_size > (4 * 1024 * 1024))
		return;
	size_t sz = (size_t)st.st_size;
	FILE *fp = fopen(path, "rb");
	if (!fp)
		return;
	uint8_t *buf = malloc(sz ? sz : 1);
	if (!buf) {
		fclose(fp);
		fprintf(stderr, "replay_main: malloc(%zu) failed\n", sz);
		exit(2);
	}
	size_t got = sz ? fread(buf, 1, sz, fp) : 0;
	fclose(fp);
	(void)LLVMFuzzerTestOneInput(buf, got);
	free(buf);
	replay_inputs++;
	replay_bytes += (unsigned long long)got;
}

static void replay_path(const char *path)
{
	struct stat st;
	if (stat(path, &st) != 0)
		return;
	if (S_ISREG(st.st_mode)) {
		replay_file(path);
		return;
	}
	if (!S_ISDIR(st.st_mode))
		return;
	DIR *dp = opendir(path);
	if (!dp)
		return;
	struct dirent *de;
	while ((de = readdir(dp)) != NULL) {
		if (de->d_name[0] == '.')
			continue;
		char child[1024];
		int n = snprintf(child, sizeof(child), "%s/%s", path, de->d_name);
		if (n > 0 && (size_t)n < sizeof(child))
			replay_file(child);
	}
	closedir(dp);
}

static void replay_builtin_seeds(void)
{
	uint8_t empty = 0;
	replay_one(&empty, 0);

	if (fuzz_register_seeds)
		fuzz_register_seeds(replay_one);

	/* Deterministic PRNG smoke corpus exercising all modes and lengths. */
	uint64_t rng = 0x20261223ULL;
	uint8_t buf[512];
	for (unsigned i = 0; i < 256; i++) {
		size_t sz = (size_t)(fuzz_rand(&rng) % (sizeof(buf) + 1));
		for (size_t j = 0; j < sz; j++)
			buf[j] = (uint8_t)(fuzz_rand(&rng) & 0xffU);
		replay_one(buf, sz);
	}
}

int main(int argc, char **argv)
{
	replay_builtin_seeds();
	for (int i = 1; i < argc; i++)
		replay_path(argv[i]);
	printf("REPLAY-OK %s: inputs=%lu bytes=%llu\n",
	    argv[0], replay_inputs, replay_bytes);
	return 0;
}
