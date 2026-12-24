/* SPDX-License-Identifier: BSD-3-Clause */
/*
 * Target 1: qubes-vmexec argument decoder fuzzer.
 *
 * Includes freebsd-src-snapshot/pkg/qubes-vm-agent/src/qubes-vmexec.c directly
 * (with main renamed, execvp intercepted, stderr silenced, and per-call heap
 * allocations tracked and freed so long libFuzzer runs never leak memory) and
 * compares its behavior against an independent grammar model.
 */
#include <assert.h>
#include <errno.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "fuzz_util.h"

/* Track allocations made by qubes-vmexec.c per iteration while keeping exact-size
 * real heap allocations so ASan detects any out-of-bounds access. */
#define MAX_TRACK 8192
static void *track_ptrs[MAX_TRACK];
static size_t track_n;

static void *vmexec_track_malloc(size_t sz)
{
	void *p = malloc(sz);

	if (p && track_n < MAX_TRACK)
		track_ptrs[track_n++] = p;
	return p;
}

static void *vmexec_track_calloc(size_t nmemb, size_t sz)
{
	void *p = calloc(nmemb, sz);

	if (p && track_n < MAX_TRACK)
		track_ptrs[track_n++] = p;
	return p;
}

static void vmexec_track_free(void *p)
{
	if (!p)
		return;
	for (size_t i = 0; i < track_n; i++) {
		if (track_ptrs[i] == p) {
			track_ptrs[i] = track_ptrs[--track_n];
			break;
		}
	}
	free(p);
}

static void vmexec_track_release_all(void)
{
	for (size_t i = 0; i < track_n; i++)
		free(track_ptrs[i]);
	track_n = 0;
}

/* Captured execvp call. */
static int mock_exec_called;
static char **mock_exec_argv;

static int vmexec_mock_execvp(const char *file, char *const argv[])
{
	(void)file;
	mock_exec_called++;
	mock_exec_argv = (char **)argv;
	errno = ENOENT;
	return -1;
}

static int vmexec_quiet_fprintf(FILE *stream, const char *fmt, ...)
{
	(void)stream;
	(void)fmt;
	return 0;
}

#define main    vmexec_real_main
#define execvp  vmexec_mock_execvp
#define fprintf vmexec_quiet_fprintf
#define malloc  vmexec_track_malloc
#define calloc  vmexec_track_calloc
#define free    vmexec_track_free

#include "qubes-vmexec.c"

#undef main
#undef execvp
#undef fprintf
#undef malloc
#undef calloc
#undef free

/* Independent reference grammar model for qubes.VMExec service arguments. */
static int ref_hex(unsigned char c)
{
	if (c >= '0' && c <= '9')
		return (int)(c - '0');
	if (c >= 'A' && c <= 'F')
		return (int)(c - 'A' + 10);
	return -1;
}

static int ref_ok_char(unsigned char c)
{
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
	    (c >= '0' && c <= '9') || c == '.' || c == '_' || c == '-';
}

struct ref_vec {
	char **items;
	size_t count;
};

static void ref_vec_free(struct ref_vec *v)
{
	for (size_t i = 0; i < v->count; i++)
		free(v->items[i]);
	free(v->items);
	v->items = NULL;
	v->count = 0;
}

static int ref_decode(const char *arg, struct ref_vec *out)
{
	size_t parts = 1;
	const char *p = arg;

	out->items = NULL;
	out->count = 0;
	for (const char *q = arg; *q; q++)
		if (*q == '+')
			parts++;
	out->items = calloc(parts + 1, sizeof(char *));
	if (!out->items)
		return -1;

	for (size_t idx = 0; idx < parts; idx++) {
		const char *end = strchr(p, '+');

		if (!end)
			end = p + strlen(p);
		size_t slen = (size_t)(end - p);
		char *buf = malloc(slen + 1);

		if (!buf) {
			ref_vec_free(out);
			return -1;
		}
		size_t o = 0;

		for (size_t i = 0; i < slen; i++) {
			unsigned char ch = (unsigned char)p[i];

			if (!ref_ok_char(ch)) {
				free(buf);
				ref_vec_free(out);
				return 0;
			}
			if (ch != '-') {
				buf[o++] = (char)ch;
				continue;
			}
			if (i + 1 < slen && p[i + 1] == '-') {
				buf[o++] = '-';
				i++;
				continue;
			}
			if (i + 2 < slen) {
				int hi = ref_hex((unsigned char)p[i + 1]);
				int lo = ref_hex((unsigned char)p[i + 2]);

				if (hi >= 0 && lo >= 0) {
					int val = (hi << 4) | lo;

					if (val == 0) {
						free(buf);
						ref_vec_free(out);
						return 0;
					}
					buf[o++] = (char)val;
					i += 2;
					continue;
				}
			}
			free(buf);
			ref_vec_free(out);
			return 0;
		}
		buf[o] = '\0';
		out->items[out->count++] = buf;
		if (*end == '\0')
			break;
		p = end + 1;
	}
	if (out->count == 0 || out->items[0][0] == '\0') {
		ref_vec_free(out);
		return 0;
	}
	return 1;
}

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	if (size > 4096)
		size = 4096;

	/* Build a NUL-free C string from input bytes (mapping NUL -> '+'). */
	char *arg = malloc(size + 1);
	if (!arg)
		return 0;
	for (size_t i = 0; i < size; i++)
		arg[i] = data[i] ? (char)data[i] : '+';
	arg[size] = '\0';

	/* Also exercise decode_part directly on the raw byte slice (may contain NULs). */
	{
		const char *err = NULL;
		char *d = decode_part((const char *)data, (const char *)data + size, &err);

		if (d != NULL) {
			/* Every input byte must have been in the allowed set. */
			for (size_t i = 0; i < size; i++) {
				if (!ref_ok_char(data[i]))
					FUZZ_BUG("vmexec_illegal_char_accepted",
					    "decode_part accepted byte 0x%02x", data[i]);
			}
			vmexec_track_free(d);
		}
	}

	struct ref_vec expected;
	int ref_ok = ref_decode(arg, &expected);

	mock_exec_called = 0;
	mock_exec_argv = NULL;
	char prog[] = "qubes-vmexec";
	char *argv[3] = { prog, arg, NULL };
	int rc = vmexec_real_main(2, argv);

	if (ref_ok == 1) {
		if (rc != 127 || mock_exec_called != 1 || mock_exec_argv == NULL)
			FUZZ_BUG("vmexec_valid_rejected",
			    "valid arg rejected: rc=%d exec_called=%d",
			    rc, mock_exec_called);
		size_t got_n = 0;
		while (mock_exec_argv[got_n] != NULL)
			got_n++;
		if (got_n != expected.count)
			FUZZ_BUG("vmexec_argc_mismatch",
			    "argc mismatch: got=%zu expected=%zu",
			    got_n, expected.count);
		for (size_t i = 0; i < expected.count; i++) {
			if (strcmp(mock_exec_argv[i], expected.items[i]) != 0)
				FUZZ_BUG("vmexec_argv_mismatch",
				    "argv[%zu] mismatch", i);
		}
	} else if (ref_ok == 0) {
		if (rc != 1 || mock_exec_called != 0)
			FUZZ_BUG("vmexec_invalid_accepted",
			    "invalid arg accepted: rc=%d exec_called=%d",
			    rc, mock_exec_called);
	}

	ref_vec_free(&expected);
	vmexec_track_release_all();
	free(arg);
	return 0;
}
