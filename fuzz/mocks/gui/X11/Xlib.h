/* SPDX-License-Identifier: BSD-3-Clause */
/* Minimal host Xlib mock for GUI helper and tray fuzz drivers. */
#ifndef FUZZ_MOCK_X11_XLIB_H
#define FUZZ_MOCK_X11_XLIB_H

#include <stddef.h>
#include <stdint.h>

typedef unsigned long XID;
typedef XID Window;
typedef XID Drawable;
typedef XID Pixmap;
typedef XID Colormap;
typedef unsigned long Atom;
typedef unsigned long Time;
typedef unsigned long KeySym;
typedef unsigned int KeyCode;
typedef int Bool;
typedef int Status;

#define False 0
#define True  1
#define None  0UL
#define Success 0
#define CurrentTime 0UL
#define AllPlanes (~0UL)
#define ZPixmap 2
#define PropModeReplace 0
#define PropModeAppend  2
#define AnyPropertyType 0UL
#define PropertyNewValue 0
#define RevertToParent 2

#define NoEventMask          0L
#define KeyPressMask         (1L << 0)
#define ButtonPressMask      (1L << 2)
#define ExposureMask         (1L << 15)
#define StructureNotifyMask  (1L << 17)
#define SubstructureNotifyMask (1L << 19)
#define PropertyChangeMask   (1L << 22)

#define KeyPress        2
#define ButtonPress     4
#define Expose          12
#define CreateNotify    16
#define DestroyNotify   17
#define MapNotify       19
#define ConfigureNotify 22
#define PropertyNotify  28
#define SelectionClear  29
#define SelectionNotify 31
#define ClientMessage   33

#define Button1 1
#define Button3 3

#define LineSolid 0
#define CapRound  2
#define JoinRound 1

#define BadWindow   3
#define BadDrawable 9

#define IsViewable 2

typedef struct _XDisplay Display;
typedef struct _XGC *GC;

typedef struct {
	Window root;
	int width;
	int height;
	int x;
	int y;
	int map_state;
} XWindowAttributes;

typedef struct {
	unsigned long pixel;
	unsigned short red, green, blue;
	char flags;
} XColor;

typedef struct {
	int width;
	int height;
	unsigned long *pixels;
} XImage;

typedef struct {
	unsigned char error_code;
	unsigned char request_code;
} XErrorEvent;

typedef struct { int type; Window window; } XAnyEvent;
typedef struct { int type; Window window; int x, y; unsigned int button; Time time; } XButtonEvent;
typedef struct { int type; Window window; unsigned int state; KeyCode keycode; KeySym mock_sym; char mock_ch; int mock_len; } XKeyEvent;
typedef struct { int type; Window parent; Window window; } XCreateWindowEvent;
typedef struct { int type; Window event; Window window; } XDestroyWindowEvent;
typedef struct { int type; Window event; Window window; } XMapEvent;
typedef struct { int type; Window window; Atom atom; Time time; int state; Bool send_event; unsigned long serial; } XPropertyEvent;
typedef struct { int type; Window window; Atom selection; } XSelectionClearEvent;
typedef struct { int type; Window requestor; Atom selection; Atom target; Atom property; Time time; } XSelectionEvent;
typedef struct {
	int type;
	Window window;
	Atom message_type;
	int format;
	union { long l[5]; } data;
} XClientMessageEvent;

typedef union _XEvent {
	int type;
	XAnyEvent xany;
	XButtonEvent xbutton;
	XKeyEvent xkey;
	XCreateWindowEvent xcreatewindow;
	XDestroyWindowEvent xdestroywindow;
	XMapEvent xmap;
	XPropertyEvent xproperty;
	XSelectionClearEvent xselectionclear;
	XSelectionEvent xselection;
	XClientMessageEvent xclient;
} XEvent;

typedef int (*XErrorHandler)(Display *, XErrorEvent *);

Display *XOpenDisplay(const char *display_name);
int XCloseDisplay(Display *d);
int DefaultScreen(Display *d);
Window DefaultRootWindow(Display *d);
GC DefaultGC(Display *d, int s);
unsigned long BlackPixel(Display *d, int s);
unsigned long WhitePixel(Display *d, int s);
Colormap DefaultColormap(Display *d, int s);
int DisplayWidth(Display *d, int s);
int DisplayHeight(Display *d, int s);
int DisplayWidthMM(Display *d, int s);
int DisplayHeightMM(Display *d, int s);
int ConnectionNumber(Display *d);
unsigned long NextRequest(Display *d);

XErrorHandler XSetErrorHandler(XErrorHandler h);
Atom XInternAtom(Display *d, const char *name, Bool only_if_exists);
char *XGetAtomName(Display *d, Atom a);
Window XCreateSimpleWindow(Display *d, Window parent, int x, int y,
    unsigned int w, unsigned int h, unsigned int bw,
    unsigned long border, unsigned long bg);
int XDestroyWindow(Display *d, Window w);
int XMapWindow(Display *d, Window w);
int XMapRaised(Display *d, Window w);
int XMoveWindow(Display *d, Window w, int x, int y);
int XRaiseWindow(Display *d, Window w);
int XClearWindow(Display *d, Window w);
int XSelectInput(Display *d, Window w, long mask);
int XStoreName(Display *d, Window w, const char *name);
Status XSetWMProtocols(Display *d, Window w, Atom *protocols, int count);
int XSetInputFocus(Display *d, Window focus, int revert_to, Time time);
int XSetTransientForHint(Display *d, Window w, Window prop_window);
Status XGetWindowAttributes(Display *d, Window w, XWindowAttributes *attr);
Bool XTranslateCoordinates(Display *d, Window src, Window dst, int sx, int sy,
    int *dx, int *dy, Window *child);
int XChangeProperty(Display *d, Window w, Atom prop, Atom type, int format,
    int mode, const unsigned char *data, int nelements);
int XGetWindowProperty(Display *d, Window w, Atom prop, long off, long len,
    Bool del, Atom req_type, Atom *actual_type, int *actual_fmt,
    unsigned long *nitems, unsigned long *bytes_after, unsigned char **data);
Status XGetGeometry(Display *d, Drawable dr, Window *root, int *x, int *y,
    unsigned int *w, unsigned int *h, unsigned int *bw, unsigned int *depth);
XImage *XGetImage(Display *d, Drawable dr, int x, int y, unsigned int w,
    unsigned int h, unsigned long plane_mask, int format);
unsigned long XGetPixel(XImage *img, int x, int y);
int XDestroyImage(XImage *img);
Status XQueryTree(Display *d, Window w, Window *root, Window *parent,
    Window **children, unsigned int *nchildren);
int XFree(void *data);
int XFlush(Display *d);
int XSync(Display *d, Bool discard);
int XGrabServer(Display *d);
int XUngrabServer(Display *d);
int XPending(Display *d);
int XNextEvent(Display *d, XEvent *e);
int XWindowEvent(Display *d, Window w, long mask, XEvent *e);
Bool XCheckWindowEvent(Display *d, Window w, long mask, XEvent *e);
Status XSendEvent(Display *d, Window w, Bool propagate, long mask, XEvent *e);
Window XGetSelectionOwner(Display *d, Atom sel);
int XSetSelectionOwner(Display *d, Atom sel, Window owner, Time t);
int XConvertSelection(Display *d, Atom sel, Atom target, Atom prop, Window req, Time t);
GC XCreateGC(Display *d, Drawable dr, unsigned long mask, void *vals);
int XSetForeground(Display *d, GC gc, unsigned long fg);
int XSetLineAttributes(Display *d, GC gc, unsigned int lw, int ls, int cs, int js);
int XDrawString(Display *d, Drawable dr, GC gc, int x, int y, const char *s, int len);
int XDrawRectangle(Display *d, Drawable dr, GC gc, int x, int y, unsigned int w, unsigned int h);
int XFillRectangle(Display *d, Drawable dr, GC gc, int x, int y, unsigned int w, unsigned int h);
int XDrawLine(Display *d, Drawable dr, GC gc, int x1, int y1, int x2, int y2);
int XDrawArc(Display *d, Drawable dr, GC gc, int x, int y, unsigned int w, unsigned int h, int a1, int a2);
int XFillArc(Display *d, Drawable dr, GC gc, int x, int y, unsigned int w, unsigned int h, int a1, int a2);
Status XParseColor(Display *d, Colormap cmap, const char *spec, XColor *def);
Status XAllocNamedColor(Display *d, Colormap cmap, const char *name, XColor *scr, XColor *exact);
KeySym XLookupKeysym(XKeyEvent *ev, int idx);

#endif /* FUZZ_MOCK_X11_XLIB_H */
