/* SPDX-License-Identifier: BSD-3-Clause */
/* Minimal host Xrandr mock for qubes-set-monitor-layout fuzzing. */
#ifndef FUZZ_MOCK_XRANDR_H
#define FUZZ_MOCK_XRANDR_H

#include <X11/Xlib.h>

typedef XID RRMode;
typedef XID RROutput;
typedef XID RRCrtc;
typedef unsigned short Rotation;

#define RR_Rotate_0        1
#define RRSetConfigSuccess 0

typedef struct _XRRModeInfo {
	RRMode id;
	unsigned int width;
	unsigned int height;
	unsigned long dotClock;
	unsigned int hSyncStart;
	unsigned int hSyncEnd;
	unsigned int hTotal;
	unsigned int vSyncStart;
	unsigned int vSyncEnd;
	unsigned int vTotal;
	char *name;
	unsigned int nameLength;
} XRRModeInfo;

typedef struct _XRRScreenResources {
	int ncrtc;
	RRCrtc *crtcs;
	int noutput;
	RROutput *outputs;
	int nmode;
	XRRModeInfo *modes;
} XRRScreenResources;

typedef struct _XRROutputInfo {
	RRCrtc crtc;
	char *name;
	int ncrtc;
	RRCrtc *crtcs;
} XRROutputInfo;

typedef struct _XRRCrtcInfo {
	int x, y;
	unsigned int width, height;
	RRMode mode;
	Rotation rotation;
	RROutput *outputs;
	int noutput;
} XRRCrtcInfo;

XRRScreenResources *XRRGetScreenResources(Display *d, Window w);
void XRRFreeScreenResources(XRRScreenResources *res);
XRROutputInfo *XRRGetOutputInfo(Display *d, XRRScreenResources *res, RROutput out);
void XRRFreeOutputInfo(XRROutputInfo *oi);
XRRCrtcInfo *XRRGetCrtcInfo(Display *d, XRRScreenResources *res, RRCrtc crtc);
void XRRFreeCrtcInfo(XRRCrtcInfo *ci);
RRMode XRRCreateMode(Display *d, Window w, XRRModeInfo *mi);
void XRRAddOutputMode(Display *d, RROutput out, RRMode mode);
void XRRSetScreenSize(Display *d, Window w, int sw, int sh, int mmw, int mmh);
Status XRRSetCrtcConfig(Display *d, XRRScreenResources *res, RRCrtc crtc, Time t,
    int x, int y, RRMode mode, Rotation rot, RROutput *outs, int nouts);
void XRRChangeOutputProperty(Display *d, RROutput out, Atom prop, Atom type,
    int format, int mode, const unsigned char *data, int nelements);

#endif /* FUZZ_MOCK_XRANDR_H */
