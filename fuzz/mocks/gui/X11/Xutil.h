/* SPDX-License-Identifier: BSD-3-Clause */
/* Minimal host Xutil mock for GUI helper and tray fuzz drivers. */
#ifndef FUZZ_MOCK_X11_XUTIL_H
#define FUZZ_MOCK_X11_XUTIL_H

#include <X11/Xlib.h>

#define InputHint      (1L << 0)
#define IconPixmapHint (1L << 2)
#define IconMaskHint   (1L << 5)

typedef struct {
	long flags;
	Bool input;
	Pixmap icon_pixmap;
	Pixmap icon_mask;
} XWMHints;

typedef struct {
	char *res_name;
	char *res_class;
} XClassHint;

XWMHints *XGetWMHints(Display *d, Window w);
int XSetWMHints(Display *d, Window w, XWMHints *hints);
int XSetClassHint(Display *d, Window w, XClassHint *hint);
Status XGetClassHint(Display *d, Window w, XClassHint *hint);
int XLookupString(XKeyEvent *ev, char *buf, int bytes, KeySym *sym, void *status);

#endif /* FUZZ_MOCK_X11_XUTIL_H */
