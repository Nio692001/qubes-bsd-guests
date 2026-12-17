/*
 * qubes-vmexec: the qubes.VMExec / qubes.VMRootExec service for BSD qubes (2026-12-11).
 * C port of upstream qubes-core-agent-linux v4.3.48 qubesagent/vmexec.py (GPL-2.0-or-later), so the BSD
 * agents need no Python for it. The service argument (one argv entry) is decoded as upstream does:
 *  - parts are split on '+'; each part becomes one argv entry of the command;
 *  - a part may hold only [A-Za-z0-9._-];
 *  - "--" is a literal '-', "-HH" (HH two hex digits, capitals only) is the byte 0xHH;
 *    any other '-' is an error;
 * then execvp(argv[0], argv). A decoded NUL byte is refused (it cannot be passed in argv; upstream
 * fails there too, in os.execvp). Exit 1 with a message on stderr on any error.
 */
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int hexval(char c)
{
	if (c >= '0' && c <= '9')
		return c - '0';
	if (c >= 'A' && c <= 'F')
		return c - 'A' + 10;
	return -1;
}

static int allowed(char c)
{
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') ||
	    c == '.' || c == '_' || c == '-';
}

/* Decode one part [s, e) into a new string. NULL and *err set on error. */
static char *decode_part(const char *s, const char *e, const char **err)
{
	char *out, *o;
	const char *p;

	out = o = malloc((size_t)(e - s) + 1);
	if (out == NULL) {
		*err = "out of memory";
		return NULL;
	}
	for (p = s; p < e; p++) {
		if (!allowed(*p)) {
			*err = "illegal characters found";
			goto fail;
		}
	}
	for (p = s; p < e; p++) {
		if (*p != '-') {
			*o++ = *p;
			continue;
		}
		if (p + 1 < e && p[1] == '-') {
			*o++ = '-';
			p++;
			continue;
		}
		if (p + 2 < e && hexval(p[1]) >= 0 && hexval(p[2]) >= 0) {
			int v = hexval(p[1]) * 16 + hexval(p[2]);
			if (v == 0) {
				*err = "NUL byte in argument";
				goto fail;
			}
			*o++ = (char)v;
			p += 2;
			continue;
		}
		*err = "'-' can be used only in '-HH' or '--'";
		goto fail;
	}
	*o = '\0';
	return out;
fail:
	free(out);
	return NULL;
}

int main(int argc, char **argv)
{
	const char *arg, *s, *e, *err = NULL;
	char **cmd;
	size_t n = 1, i = 0;

	if (argc != 2) {
		fprintf(stderr, "This service requires exactly one argument\n");
		return 1;
	}
	arg = argv[1];
	for (s = arg; *s; s++)
		if (*s == '+')
			n++;
	cmd = calloc(n + 1, sizeof(*cmd));
	if (cmd == NULL) {
		fprintf(stderr, "Decode error: out of memory\n");
		return 1;
	}
	for (s = arg;; s = e + 1) {
		e = strchr(s, '+');
		if (e == NULL)
			e = s + strlen(s);
		cmd[i] = decode_part(s, e, &err);
		if (cmd[i] == NULL) {
			fprintf(stderr, "Decode error: %s\n", err);
			return 1;
		}
		i++;
		if (*e == '\0')
			break;
	}
	cmd[i] = NULL;
	if (cmd[0][0] == '\0') {
		fprintf(stderr, "Decode error: empty command\n");
		return 1;
	}
	execvp(cmd[0], cmd);
	fprintf(stderr, "qubes-vmexec: %s: %s\n", cmd[0], strerror(errno));
	return 127;
}
