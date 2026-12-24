/* SPDX-License-Identifier: BSD-3-Clause */
/*
 * Standalone deterministic corpus and coverage-guided mutation runner for
 * ThreadSanitizer builds, avoiding libFuzzer / TSan runtime conflicts.
 *
 * Accepts libFuzzer-compatible options:
 *   -max_total_time=N       stop after N seconds (default 60)
 *   -seed=N                 PRNG seed (default 1)
 *   -runs=N                 maximum iterations (default unlimited)
 *   -timeout=S              per-input alarm timeout in seconds (default 10)
 *   -max_len=N              maximum input size in bytes (default 4096)
 *   -artifact_prefix=PFX    prefix for saved crash/timeout files (default "./")
 *   FILE...                 replay one or more saved input files
 */
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include "fuzz_util.h"

extern int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size);
extern int LLVMFuzzerInitialize(int *argc, char ***argv) __attribute__((weak));
extern void __sanitizer_set_death_callback(void (*cb)(void))
    __attribute__((weak));

#define COV_SLOTS   65536U
#define CORPUS_MAX  1024U
#define CORPUS_MEM  (32U << 20)

/*
 * Race-free coverage bitmap for trace-pc-guard: instrumented target code may
 * execute on worker threads, so updates use relaxed atomics to avoid false
 * ThreadSanitizer reports on the coverage array itself.
 */
static uint8_t cov_cur[COV_SLOTS];
static uint8_t cov_seen[COV_SLOTS];
static uint32_t cov_guards;
static int cov_active;

void __sanitizer_cov_trace_pc_guard_init(uint32_t *start, uint32_t *stop);
void __sanitizer_cov_trace_pc_guard_init(uint32_t *start, uint32_t *stop)
{
	if (start == stop || *start)
		return;
	for (uint32_t *x = start; x < stop; x++) {
		uint32_t id = __atomic_add_fetch(&cov_guards, 1, __ATOMIC_RELAXED);

		*x = id;
	}
}

void __sanitizer_cov_trace_pc_guard(uint32_t *guard);
void __sanitizer_cov_trace_pc_guard(uint32_t *guard)
{
	uint32_t g;
	uint32_t slot;

	if (!__atomic_load_n(&cov_active, __ATOMIC_RELAXED))
		return;
	g = *guard;
	if (!g)
		return;
	slot = g & (COV_SLOTS - 1U);
	__atomic_store_n(&cov_cur[slot], 1, __ATOMIC_RELAXED);
}

static size_t cov_merge(void)
{
	size_t fresh = 0;

	for (size_t i = 0; i < COV_SLOTS; i++) {
		uint8_t hit = __atomic_exchange_n(&cov_cur[i], 0, __ATOMIC_RELAXED);

		if (hit && !cov_seen[i]) {
			cov_seen[i] = 1;
			fresh++;
		}
	}
	return fresh;
}

static size_t cov_total(void)
{
	size_t n = 0;

	for (size_t i = 0; i < COV_SLOTS; i++)
		n += cov_seen[i] != 0;
	return n;
}

/* Current input tracking for async-signal-safe / death-callback artifact saving. */
static const uint8_t *cur_data;
static size_t cur_len;
static char art_prefix[512] = "./";
static size_t art_prefix_len = 2;
static int saved_once;

static void write_artifact(const char *kind)
{
	char path[640];
	uint64_t h = 1469598103934665603ULL;
	size_t n = 0;
	int fd;

	if (!cur_data || __atomic_exchange_n(&saved_once, 1, __ATOMIC_SEQ_CST))
		return;
	for (size_t i = 0; i < cur_len; i++)
		h = (h ^ cur_data[i]) * 1099511628211ULL;
	if (art_prefix_len >= sizeof(path) - 40)
		return;
	memcpy(path, art_prefix, art_prefix_len);
	n = art_prefix_len;
	for (const char *k = kind; *k; k++)
		path[n++] = *k;
	path[n++] = '-';
	for (int i = 60; i >= 0; i -= 4)
		path[n++] = "0123456789abcdef"[(h >> i) & 15U];
	path[n] = '\0';

	fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
	if (fd >= 0) {
		const uint8_t *p = cur_data;
		size_t left = cur_len;

		while (left > 0) {
			ssize_t w = write(fd, p, left);

			if (w <= 0)
				break;
			p += w;
			left -= (size_t)w;
		}
		close(fd);
		(void)!write(2, "Test unit written to ", 21);
		(void)!write(2, path, n);
		(void)!write(2, "\n", 1);
	}
}

static void on_death(void)
{
	write_artifact("crash");
}

static void on_signal(int sig)
{
	write_artifact(sig == SIGALRM ? "timeout" : "crash");
	signal(sig, SIG_DFL);
	if (sig == SIGALRM)
		_exit(70);
	raise(sig);
}

struct item {
	uint8_t *data;
	size_t len;
};

static struct item corpus[CORPUS_MAX];
static size_t ncorpus;
static size_t corpus_mem;
static uint64_t rng = 1;
static size_t max_len = 4096;
static unsigned int timeout_s = 10;

static void corpus_add(const uint8_t *d, size_t len)
{
	struct item *it;

	if (len > max_len)
		len = max_len;
	if (ncorpus >= CORPUS_MAX || corpus_mem + len > CORPUS_MEM) {
		if (ncorpus < 8)
			return;
		size_t idx = 8 + (size_t)(fuzz_rand(&rng) % (ncorpus - 8));

		corpus_mem -= corpus[idx].len;
		free(corpus[idx].data);
		it = &corpus[idx];
	} else {
		it = &corpus[ncorpus++];
	}
	it->data = malloc(len ? len : 1);
	if (!it->data)
		exit(2);
	if (len)
		memcpy(it->data, d, len);
	it->len = len;
	corpus_mem += len;
}

static size_t mutate(uint8_t *buf, size_t len)
{
	static const uint32_t interesting[] = {
		0, 1, 2, 4, 8, 16, 32, 64, 128, 255, 256, 257, 512, 1024,
		1500, 1514, 4096, 65535, 65536, 0x7fffffffU, 0x80000000U,
		0xfffffffeU, 0xffffffffU,
	};
	uint64_t r = fuzz_rand(&rng);
	size_t pos = len ? (size_t)(fuzz_rand(&rng) % len) : 0;

	switch (r % 9) {
	case 0: /* bit flip */
		if (len)
			buf[pos] ^= (uint8_t)(1U << (fuzz_rand(&rng) & 7));
		break;
	case 1: /* byte overwrite */
		if (len)
			buf[pos] = (uint8_t)fuzz_rand(&rng);
		break;
	case 2: /* interesting 32-bit value */
		if (pos + 4 <= len) {
			uint32_t v = interesting[fuzz_rand(&rng) %
			    (sizeof(interesting) / sizeof(interesting[0]))];

			memcpy(buf + pos, &v, 4);
		}
		break;
	case 3: /* interesting 16-bit value */
		if (pos + 2 <= len) {
			uint16_t v = (uint16_t)interesting[fuzz_rand(&rng) %
			    (sizeof(interesting) / sizeof(interesting[0]))];

			memcpy(buf + pos, &v, 2);
		}
		break;
	case 4: /* insert bytes */ {
		size_t n = 1 + (size_t)(fuzz_rand(&rng) % 16);

		if (len + n <= max_len) {
			memmove(buf + pos + n, buf + pos, len - pos);
			for (size_t i = 0; i < n; i++)
				buf[pos + i] = (uint8_t)fuzz_rand(&rng);
			len += n;
		}
		break;
	}
	case 5: /* erase range */ {
		if (len > 0) {
			size_t n = 1 + (size_t)(fuzz_rand(&rng) % (len - pos));

			if (n > 32)
				n = 1 + n % 32;
			memmove(buf + pos, buf + pos + n, len - pos - n);
			len -= n;
		}
		break;
	}
	case 6: /* splice with another corpus entry */ {
		const struct item *o = &corpus[fuzz_rand(&rng) % ncorpus];
		size_t at = o->len ? (size_t)(fuzz_rand(&rng) % o->len) : 0;
		size_t n = o->len - at;

		if (pos + n > max_len)
			n = max_len - pos;
		if (n)
			memcpy(buf + pos, o->data + at, n);
		len = pos + n;
		break;
	}
	case 7: /* truncate */
		len = pos;
		break;
	default: /* duplicate slice */ {
		if (len > 0) {
			size_t n = 1 + (size_t)(fuzz_rand(&rng) % (len - pos));

			if (n > 64)
				n = 1 + n % 64;
			if (len + n <= max_len) {
				uint8_t tmp[64];
				size_t to = (size_t)(fuzz_rand(&rng) % (len + 1));

				memcpy(tmp, buf + pos, n);
				memmove(buf + to + n, buf + to, len - to);
				memcpy(buf + to, tmp, n);
				len += n;
			}
		}
		break;
	}
	}
	return len;
}

static void run_one(const uint8_t *d, size_t len)
{
	uint8_t *copy = malloc(len ? len : 1);

	if (!copy)
		exit(2);
	if (len)
		memcpy(copy, d, len);
	cur_data = copy;
	cur_len = len;
	__atomic_store_n(&saved_once, 0, __ATOMIC_SEQ_CST);
	alarm(timeout_s);
	__atomic_store_n(&cov_active, 1, __ATOMIC_RELAXED);
	(void)LLVMFuzzerTestOneInput(copy, len);
	__atomic_store_n(&cov_active, 0, __ATOMIC_RELAXED);
	alarm(0);
	cur_data = NULL;
	cur_len = 0;
	free(copy);
}

int main(int argc, char **argv)
{
	unsigned long max_secs = 60;
	unsigned long long max_runs = ~0ULL;
	unsigned long long done = 0;
	int nfiles = 0;
	struct timespec t0, now;
	uint8_t *scratch;

	if (LLVMFuzzerInitialize)
		LLVMFuzzerInitialize(&argc, &argv);

	for (int i = 1; i < argc; i++) {
		if (strncmp(argv[i], "-max_total_time=", 16) == 0)
			max_secs = strtoul(argv[i] + 16, NULL, 10);
		else if (strncmp(argv[i], "-seed=", 6) == 0)
			rng = strtoull(argv[i] + 6, NULL, 0);
		else if (strncmp(argv[i], "-runs=", 6) == 0)
			max_runs = strtoull(argv[i] + 6, NULL, 10);
		else if (strncmp(argv[i], "-timeout=", 9) == 0)
			timeout_s = (unsigned int)strtoul(argv[i] + 9, NULL, 10);
		else if (strncmp(argv[i], "-max_len=", 9) == 0)
			max_len = (size_t)strtoull(argv[i] + 9, NULL, 10);
		else if (strncmp(argv[i], "-artifact_prefix=", 17) == 0) {
			const char *p = argv[i] + 17;

			if (strlen(p) < sizeof(art_prefix) - 40) {
				strcpy(art_prefix, p);
				art_prefix_len = strlen(art_prefix);
			}
		} else if (argv[i][0] == '-') {
			/* Ignore unfamiliar libFuzzer flags cleanly. */
			continue;
		} else {
			nfiles++;
		}
	}

	if (__sanitizer_set_death_callback)
		__sanitizer_set_death_callback(on_death);
	signal(SIGABRT, on_signal);
	signal(SIGSEGV, on_signal);
	signal(SIGBUS, on_signal);
	signal(SIGFPE, on_signal);
	signal(SIGALRM, on_signal);

	if (nfiles > 0) {
		for (int i = 1; i < argc; i++) {
			FILE *f;
			uint8_t *buf;
			size_t n;

			if (argv[i][0] == '-')
				continue;
			f = fopen(argv[i], "rb");
			if (!f) {
				fprintf(stderr, "tsan_runner: cannot open %s: %s\n",
				    argv[i], strerror(errno));
				return 2;
			}
			buf = malloc(max_len + 1);
			if (!buf)
				return 2;
			n = fread(buf, 1, max_len, f);
			fclose(f);
			run_one(buf, n);
			free(buf);
			fprintf(stderr, "tsan_runner: replayed %s (%zu bytes) ok\n",
			    argv[i], n);
		}
		return 0;
	}

	if (fuzz_register_seeds)
		fuzz_register_seeds(corpus_add);
	if (ncorpus == 0) {
		uint8_t z[32] = {0};

		corpus_add(z, sizeof(z));
	}
	for (size_t i = 0; i < ncorpus; i++) {
		run_one(corpus[i].data, corpus[i].len);
		cov_merge();
	}
	fprintf(stderr, "tsan_runner: seed=%llu seeds=%zu cov=%zu\n",
	    (unsigned long long)rng, ncorpus, cov_total());

	scratch = malloc(max_len + 1);
	if (!scratch)
		return 2;
	clock_gettime(CLOCK_MONOTONIC, &t0);

	while (done < max_runs) {
		const struct item *parent;
		size_t len, rounds;

		if ((done & 31) == 0) {
			double dt;

			clock_gettime(CLOCK_MONOTONIC, &now);
			dt = (double)(now.tv_sec - t0.tv_sec) +
			    (double)(now.tv_nsec - t0.tv_nsec) / 1e9;
			if (max_secs > 0 && dt >= (double)max_secs)
				break;
		}
		parent = &corpus[fuzz_rand(&rng) % ncorpus];
		len = parent->len;
		if (len)
			memcpy(scratch, parent->data, len);
		rounds = 1 + (size_t)(fuzz_rand(&rng) % 6);
		for (size_t r = 0; r < rounds; r++)
			len = mutate(scratch, len);
		run_one(scratch, len);
		if (cov_merge() > 0)
			corpus_add(scratch, len);
		done++;
	}

	clock_gettime(CLOCK_MONOTONIC, &now);
	fprintf(stderr, "DONE: runs=%llu secs=%.1f corpus=%zu cov=%zu\n",
	    done,
	    (double)(now.tv_sec - t0.tv_sec) +
	    (double)(now.tv_nsec - t0.tv_nsec) / 1e9,
	    ncorpus, cov_total());
	free(scratch);
	return 0;
}
