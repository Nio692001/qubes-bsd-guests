/*
 * gui-fatal-stderr.c v2: gui_fatal(), gui_nonfatal() and qfile_gui_fatal()
 * for a Qubes guest with no GUI agent (project 19, the BSD guests).
 * Same interface as qubes-rpc/gui-fatal.h.  The message goes to stderr
 * (back to the caller, or through qrexec) and to syslog.
 * v2 (r06, design F3): adds qfile_gui_fatal() for qfile-agent, and the
 * errno text upstream's gui-fatal.c appends ("(error type: ...)").
 */
#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <syslog.h>

#include "gui-fatal.h"

static void say(int prio, const char *type, const char *fmt, va_list ap)
{
    char buf[1024];
    int saved_errno = errno;
    int n;
    size_t i;

    buf[0] = '\0';
    n = vsnprintf(buf, sizeof(buf), fmt, ap);
    if (n < 0)
        buf[0] = '\0';
    for (i = 0; buf[i] != '\0'; i++) {
        unsigned char c = (unsigned char)buf[i];
        if (c < 0x20 || c >= 0x7f)
            buf[i] = '?';
    }
    if (saved_errno != 0) {
        const char *errstr = strerror(saved_errno);
        fprintf(stderr, "%s: %s (error type: %s)\n", type, buf, errstr);
        syslog(LOG_DAEMON | prio, "qubes: %s: %s (error type: %s)", type, buf,
               errstr);
    } else {
        fprintf(stderr, "%s: %s\n", type, buf);
        syslog(LOG_DAEMON | prio, "qubes: %s: %s", type, buf);
    }
    errno = saved_errno;
}

void gui_fatal(const char *fmt, ...)
{
    va_list ap;

    va_start(ap, fmt);
    say(LOG_ERR, "Fatal error", fmt, ap);
    va_end(ap);
    exit(1);
}

void qfile_gui_fatal(const char *fmt, va_list ap)
{
    say(LOG_ERR, "Fatal error", fmt, ap);
    exit(1);
}

void gui_nonfatal(const char *fmt, ...)
{
    va_list ap;

    va_start(ap, fmt);
    say(LOG_WARNING, "Information", fmt, ap);
    va_end(ap);
}
