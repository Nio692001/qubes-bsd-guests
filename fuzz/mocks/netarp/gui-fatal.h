/* SPDX-License-Identifier: BSD-3-Clause */
/* Mock gui-fatal.h for openbsd/user-qrexec/gui-fatal-stderr.c fuzzing. */
#ifndef FUZZ_MOCK_GUI_FATAL_H
#define FUZZ_MOCK_GUI_FATAL_H

#include <stdarg.h>

void gui_fatal(const char *fmt, ...);
void qfile_gui_fatal(const char *fmt, va_list ap);
void gui_nonfatal(const char *fmt, ...);

#endif /* FUZZ_MOCK_GUI_FATAL_H */
