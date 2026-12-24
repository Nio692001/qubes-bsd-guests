/* SPDX-License-Identifier: BSD-3-Clause */
/*
 * Target 8: GUI helper and vmside patch fuzzer.
 *
 * Exercises faithfully extracted code from common/gui-agent-bsd/0001..0006:
 *  - Part A: qubes-img-rgba.c (parse_color, read_xpm, read_png, scaling)
 *  - Part B: qubes-set-monitor-layout.c (stdin parsing, bounding box, RandR)
 *  - Part C: qubes-icon-sender.c (_NET_WM_ICON wrap/truncation, WM_HINTS mask)
 *  - Part D: vmside.c BSD patches (bsd-input-compat.h, 0005 tray click,
 *            0001/0006 fresh_server_time + clipboard refusal handling)
 */
#include <errno.h>
#include <limits.h>
#include <setjmp.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/time.h>

#include <png.h>
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/Xatom.h>
#include <X11/xpm.h>
#include <X11/extensions/Xrandr.h>

#include "fuzz_util.h"

/* =========================================================================
 * Host X11 / Xpm / Xrandr / libpng mocks
 * ========================================================================= */
struct _XDisplay {
	int dummy;
};
static struct _XDisplay mock_dpy;

/* Mock state for Xlib / icon-sender / vmside */
static int mock_xopen_ok = 1;
static int mock_grab_depth;
static int mock_xgetprop_ok;
static Atom mock_prop_type;
static int mock_prop_fmt;
static unsigned long mock_prop_nitems;
static long *mock_prop_data;

static int mock_wmhints_ok;
static XWMHints mock_wmhints;
static unsigned mock_pix_w, mock_pix_h, mock_pix_depth;
static unsigned mock_mask_w, mock_mask_h, mock_mask_depth;
static int mock_xgetimage_bad_dims;

static XWindowAttributes mock_win_attr;
static int mock_xgetwinattr_ok = 1;

static int mock_prop_events_left;
static Atom mock_prop_event_atom;
static Time mock_prop_event_time;
static unsigned long mock_next_req = 1;
static int mock_xwinevent_calls;

/* Mock state for Xrandr */
static int mock_rr_nouts;
static int mock_rr_res_null_after_create;
static int mock_rr_create_count;
static int mock_rr_setscreen_calls;
static int mock_rr_last_sw, mock_rr_last_sh;
static RROutput mock_rr_outs[16];
static RRCrtc mock_rr_crtcs[16];
static XRRModeInfo mock_rr_modes[1];
static char mock_rr_out_names[16][16];

/* Mock state for Xpm & libpng */
static int mock_xpm_ok;
static unsigned mock_xpm_w, mock_xpm_h, mock_xpm_ncolors;
static XpmColor mock_xpm_colors[16];
static unsigned mock_xpm_pixels[256];
static int mock_xpm_huge_ncolors;

struct fuzz_png_struct {
	jmp_buf jb;
	unsigned w, h;
	size_t rowbytes;
	int fail_read;
};
struct fuzz_png_info {
	int dummy;
};
static unsigned mock_png_w, mock_png_h;
static size_t mock_png_rowbytes;
static int mock_png_fail_read;

Display *XOpenDisplay(const char *display_name)
{
	(void)display_name;
	return mock_xopen_ok ? &mock_dpy : NULL;
}

int XCloseDisplay(Display *d) { (void)d; return 0; }
int DefaultScreen(Display *d) { (void)d; return 0; }
Window DefaultRootWindow(Display *d) { (void)d; return 1UL; }
Colormap DefaultColormap(Display *d, int s) { (void)d; (void)s; return 1UL; }
int DisplayWidth(Display *d, int s) { (void)d; (void)s; return 1920; }
int DisplayHeight(Display *d, int s) { (void)d; (void)s; return 1080; }
int DisplayWidthMM(Display *d, int s) { (void)d; (void)s; return 508; }
int DisplayHeightMM(Display *d, int s) { (void)d; (void)s; return 286; }
int ConnectionNumber(Display *d) { (void)d; return -1; }
unsigned long NextRequest(Display *d) { (void)d; return mock_next_req; }
XErrorHandler XSetErrorHandler(XErrorHandler h) { return h; }
int XFlush(Display *d) { (void)d; return 0; }
int XSync(Display *d, Bool discard) { (void)d; (void)discard; return 0; }
int XGrabServer(Display *d) { (void)d; mock_grab_depth++; return 0; }
int XUngrabServer(Display *d) { (void)d; mock_grab_depth--; return 0; }
int XRaiseWindow(Display *d, Window w) { (void)d; (void)w; return 0; }
int XFree(void *data) { free(data); return 0; }

Atom XInternAtom(Display *d, const char *name, Bool only_if_exists)
{
	(void)d;
	(void)only_if_exists;
	if (!name) return None;
	if (strcmp(name, "_NET_WM_ICON") == 0) return 101UL;
	if (strcmp(name, "_QUBES_TIMESTAMP") == 0) return 102UL;
	if (strcmp(name, "WIDTH_MM") == 0) return 103UL;
	if (strcmp(name, "HEIGHT_MM") == 0) return 104UL;
	return 105UL;
}

char *XGetAtomName(Display *d, Atom a)
{
	(void)d;
	(void)a;
	char *s = malloc(8);
	if (s) memcpy(s, "ATOM", 5);
	return s;
}

Status XParseColor(Display *d, Colormap cmap, const char *spec, XColor *def)
{
	(void)d;
	(void)cmap;
	if (!spec || !*spec) return 0;
	def->red = 0x1200;
	def->green = 0x3400;
	def->blue = 0x5600;
	return 1;
}

Status XGetWindowAttributes(Display *d, Window w, XWindowAttributes *attr)
{
	(void)d;
	(void)w;
	if (!mock_xgetwinattr_ok)
		return 0;
	*attr = mock_win_attr;
	return 1;
}

Bool XTranslateCoordinates(Display *d, Window src, Window dst, int sx, int sy,
    int *dx, int *dy, Window *child)
{
	(void)d; (void)src; (void)dst;
	int64_t rx = (int64_t)mock_win_attr.x + (int64_t)sx;
	int64_t ry = (int64_t)mock_win_attr.y + (int64_t)sy;
	if (rx < INT_MIN || rx > INT_MAX || ry < INT_MIN || ry > INT_MAX)
		return False;
	*dx = (int)rx;
	*dy = (int)ry;
	if (child) *child = None;
	return True;
}

int XChangeProperty(Display *d, Window w, Atom prop, Atom type, int format,
    int mode, const unsigned char *data, int nelements)
{
	(void)d; (void)w; (void)prop; (void)type; (void)format;
	(void)mode; (void)data; (void)nelements;
	return 1;
}

int XGetWindowProperty(Display *d, Window w, Atom prop, long off, long len,
    Bool del, Atom req_type, Atom *actual_type, int *actual_fmt,
    unsigned long *nitems, unsigned long *bytes_after, unsigned char **data)
{
	(void)d; (void)w; (void)prop; (void)off; (void)len; (void)del; (void)req_type;
	if (!mock_xgetprop_ok || !mock_prop_data) {
		*data = NULL;
		return 1;
	}
	size_t bytes = mock_prop_nitems * sizeof(long);
	unsigned char *copy = malloc(bytes ? bytes : 1);
	if (!copy)
		return 1;
	if (bytes)
		memcpy(copy, mock_prop_data, bytes);
	*actual_type = mock_prop_type;
	*actual_fmt = mock_prop_fmt;
	*nitems = mock_prop_nitems;
	*bytes_after = 0;
	*data = copy;
	return Success;
}

XWMHints *XGetWMHints(Display *d, Window w)
{
	(void)d;
	(void)w;
	if (!mock_wmhints_ok)
		return NULL;
	XWMHints *h = malloc(sizeof(*h));
	if (h)
		*h = mock_wmhints;
	return h;
}

Status XGetGeometry(Display *d, Drawable dr, Window *root, int *x, int *y,
    unsigned int *w, unsigned int *h, unsigned int *bw, unsigned int *depth)
{
	(void)d;
	*root = 1UL;
	*x = 0;
	*y = 0;
	*bw = 0;
	if (dr == 10UL) {
		*w = mock_pix_w;
		*h = mock_pix_h;
		*depth = mock_pix_depth;
		return 1;
	}
	if (dr == 20UL) {
		*w = mock_mask_w;
		*h = mock_mask_h;
		*depth = mock_mask_depth;
		return 1;
	}
	return 0;
}

XImage *XGetImage(Display *d, Drawable dr, int x, int y, unsigned int w,
    unsigned int h, unsigned long plane_mask, int format)
{
	(void)d; (void)x; (void)y; (void)plane_mask; (void)format;
	if (dr == 20UL && (w == 0 || h == 0 || w > 1024U || h > 1024U)) {
		mock_xgetimage_bad_dims = 1;
		return NULL;
	}
	if (w == 0 || h == 0 || w > 64U || h > 64U)
		return NULL;
	XImage *img = calloc(1, sizeof(*img));
	if (!img)
		return NULL;
	img->width = (int)w;
	img->height = (int)h;
	img->pixels = calloc((size_t)w * h, sizeof(unsigned long));
	if (!img->pixels) {
		free(img);
		return NULL;
	}
	for (size_t i = 0; i < (size_t)w * h; i++)
		img->pixels[i] = (dr == 20UL) ? (i & 1UL) : 0x00112233UL;
	return img;
}

unsigned long XGetPixel(XImage *img, int x, int y)
{
	if (!img || !img->pixels || x < 0 || y < 0 ||
	    x >= img->width || y >= img->height)
		FUZZ_BUG("gui_xgetpixel_oob", "XGetPixel(%d,%d) OOB for %dx%d",
		    x, y, img ? img->width : -1, img ? img->height : -1);
	return img->pixels[(size_t)y * (size_t)img->width + (size_t)x];
}

int XDestroyImage(XImage *img)
{
	if (img) {
		free(img->pixels);
		free(img);
	}
	return 1;
}

int XWindowEvent(Display *d, Window w, long mask, XEvent *e)
{
	(void)d; (void)w; (void)mask;
	mock_xwinevent_calls++;
	memset(e, 0, sizeof(*e));
	e->type = PropertyNotify;
	e->xproperty.window = w;
	if (mock_prop_events_left > 0) {
		mock_prop_events_left--;
		e->xproperty.atom = mock_prop_event_atom;
		e->xproperty.time = mock_prop_event_time;
		e->xproperty.state = PropertyNewValue;
		e->xproperty.send_event = False;
		e->xproperty.serial = mock_next_req;
	} else {
		e->xproperty.atom = 999UL; /* non-matching noise */
		e->xproperty.time = 1;
		e->xproperty.state = PropertyNewValue;
		e->xproperty.send_event = False;
		e->xproperty.serial = mock_next_req;
	}
	return 0;
}

Bool XCheckWindowEvent(Display *d, Window w, long mask, XEvent *e)
{
	(void)XWindowEvent(d, w, mask, e);
	return True;
}

int XSetSelectionOwner(Display *d, Atom sel, Window owner, Time t)
{
	(void)d; (void)sel; (void)owner; (void)t;
	return 1;
}

int XConvertSelection(Display *d, Atom sel, Atom target, Atom prop, Window req, Time t)
{
	(void)d; (void)sel; (void)target; (void)prop; (void)req; (void)t;
	return 1;
}

/* Xrandr mocks */
XRRScreenResources *XRRGetScreenResources(Display *d, Window w)
{
	(void)d; (void)w;
	if (mock_rr_res_null_after_create && mock_rr_create_count > 0)
		return NULL;
	XRRScreenResources *res = calloc(1, sizeof(*res));
	if (!res)
		return NULL;
	res->noutput = mock_rr_nouts;
	res->outputs = mock_rr_outs;
	res->ncrtc = mock_rr_nouts;
	res->crtcs = mock_rr_crtcs;
	res->nmode = 1;
	res->modes = mock_rr_modes;
	return res;
}

void XRRFreeScreenResources(XRRScreenResources *res) { free(res); }

XRROutputInfo *XRRGetOutputInfo(Display *d, XRRScreenResources *res, RROutput out)
{
	(void)d; (void)res;
	if (out == 0 || out > (RROutput)mock_rr_nouts)
		return NULL;
	XRROutputInfo *oi = calloc(1, sizeof(*oi));
	if (!oi)
		return NULL;
	oi->name = mock_rr_out_names[out - 1];
	oi->ncrtc = mock_rr_nouts;
	oi->crtcs = mock_rr_crtcs;
	oi->crtc = mock_rr_crtcs[out - 1];
	return oi;
}

void XRRFreeOutputInfo(XRROutputInfo *oi) { free(oi); }

XRRCrtcInfo *XRRGetCrtcInfo(Display *d, XRRScreenResources *res, RRCrtc crtc)
{
	(void)d; (void)res; (void)crtc;
	return calloc(1, sizeof(XRRCrtcInfo));
}

void XRRFreeCrtcInfo(XRRCrtcInfo *ci) { free(ci); }

RRMode XRRCreateMode(Display *d, Window w, XRRModeInfo *mi)
{
	(void)d; (void)w; (void)mi;
	mock_rr_create_count++;
	return (RRMode)(100 + mock_rr_create_count);
}

void XRRAddOutputMode(Display *d, RROutput out, RRMode mode)
{
	(void)d; (void)out; (void)mode;
}

void XRRSetScreenSize(Display *d, Window w, int sw, int sh, int mmw, int mmh)
{
	(void)d; (void)w; (void)mmw; (void)mmh;
	mock_rr_setscreen_calls++;
	mock_rr_last_sw = sw;
	mock_rr_last_sh = sh;
}

Status XRRSetCrtcConfig(Display *d, XRRScreenResources *res, RRCrtc crtc, Time t,
    int x, int y, RRMode mode, Rotation rot, RROutput *outs, int nouts)
{
	(void)d; (void)res; (void)crtc; (void)t; (void)x; (void)y;
	(void)mode; (void)rot; (void)outs; (void)nouts;
	return RRSetConfigSuccess;
}

void XRRChangeOutputProperty(Display *d, RROutput out, Atom prop, Atom type,
    int format, int mode, const unsigned char *data, int nelements)
{
	(void)d; (void)out; (void)prop; (void)type; (void)format;
	(void)mode; (void)data; (void)nelements;
}

/* Xpm mocks */
int XpmReadFileToXpmImage(char *filename, XpmImage *image, void *info)
{
	(void)filename; (void)info;
	if (!mock_xpm_ok)
		return -1;
	image->width = mock_xpm_w;
	image->height = mock_xpm_h;
	image->ncolors = mock_xpm_ncolors;
	image->colorTable = mock_xpm_colors;
	image->data = mock_xpm_pixels;
	return XpmSuccess;
}

void XpmFreeXpmImage(XpmImage *image) { (void)image; }

/* libpng mocks */
int png_sig_cmp(const uint8_t *sig, size_t start, size_t num_to_check)
{
	static const uint8_t png_sig[8] = { 0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n' };
	if (start + num_to_check > 8)
		return -1;
	return memcmp(sig + start, png_sig + start, num_to_check);
}

png_structp png_create_read_struct(const char *ver, void *ep, void *efn, void *wfn)
{
	(void)ver; (void)ep; (void)efn; (void)wfn;
	struct fuzz_png_struct *p = calloc(1, sizeof(*p));
	if (p) {
		p->w = mock_png_w;
		p->h = mock_png_h;
		p->rowbytes = mock_png_rowbytes;
		p->fail_read = mock_png_fail_read;
	}
	return p;
}

png_infop png_create_info_struct(png_structp p)
{
	(void)p;
	return calloc(1, sizeof(struct fuzz_png_info));
}

void png_destroy_read_struct(png_structp *pp, png_infop *ip, void *ep)
{
	(void)ep;
	if (pp && *pp) { free(*pp); *pp = NULL; }
	if (ip && *ip) { free(*ip); *ip = NULL; }
}

jmp_buf *fuzz_png_jmpbuf_ptr(png_structp p) { return &p->jb; }
void png_init_io(png_structp p, FILE *f) { (void)p; (void)f; }
void png_read_info(png_structp p, png_infop i) { (void)p; (void)i; }
void png_set_expand(png_structp p) { (void)p; }
void png_set_strip_16(png_structp p) { (void)p; }
void png_set_gray_to_rgb(png_structp p) { (void)p; }
void png_set_add_alpha(png_structp p, uint32_t filler, int flags) { (void)p; (void)filler; (void)flags; }
int png_set_interlace_handling(png_structp p) { (void)p; return 1; }
void png_read_update_info(png_structp p, png_infop i) { (void)p; (void)i; }
unsigned png_get_image_width(png_structp p, png_infop i) { (void)i; return p->w; }
unsigned png_get_image_height(png_structp p, png_infop i) { (void)i; return p->h; }
size_t png_get_rowbytes(png_structp p, png_infop i) { (void)i; return p->rowbytes; }
void png_read_image(png_structp p, png_bytep *rows)
{
	if (p->fail_read)
		longjmp(p->jb, 1);
	for (unsigned y = 0; y < p->h; y++)
		memset(rows[y], (int)(y & 0xff), p->rowbytes);
}
void png_read_end(png_structp p, png_infop i) { (void)p; (void)i; }

/* =========================================================================
 * Part A: qubes-img-rgba.c (extracted from common/gui-agent-bsd/0002)
 * ========================================================================= */
static uint8_t *
extracted_read_png(FILE *f, unsigned *w, unsigned *h)
{
	png_structp p;
	png_infop i;
	uint8_t *volatile buf = NULL;
	png_bytep *volatile rows = NULL;
	unsigned y;

	if ((p = png_create_read_struct(PNG_LIBPNG_VER_STRING, NULL, NULL, NULL)) == NULL)
		return NULL;
	if ((i = png_create_info_struct(p)) == NULL) {
		png_destroy_read_struct(&p, NULL, NULL);
		return NULL;
	}
	if (setjmp(png_jmpbuf(p))) {
		png_destroy_read_struct(&p, &i, NULL);
		free(buf);
		free(rows);
		return NULL;
	}
	png_init_io(p, f);
	png_read_info(p, i);
	png_set_expand(p);
	png_set_strip_16(p);
	png_set_gray_to_rgb(p);
	png_set_add_alpha(p, 0xff, PNG_FILLER_AFTER);
	png_set_interlace_handling(p);
	png_read_update_info(p, i);
	*w = png_get_image_width(p, i);
	*h = png_get_image_height(p, i);
	if (*w == 0 || *h == 0 || *w > 8192 || *h > 8192 || png_get_rowbytes(p, i) != (size_t)*w * 4)
		longjmp(png_jmpbuf(p), 1);
	buf = malloc((size_t)*w * *h * 4);
	rows = malloc(sizeof(*rows) * *h);
	if (buf == NULL || rows == NULL)
		longjmp(png_jmpbuf(p), 1);
	for (y = 0; y < *h; y++)
		rows[y] = buf + (size_t)y * *w * 4;
	png_read_image(p, rows);
	png_read_end(p, NULL);
	png_destroy_read_struct(&p, &i, NULL);
	free(rows);
	return buf;
}

static int
extracted_hexval(const char *s, int n)
{
	int v = 0, k;

	for (k = 0; k < n; k++) {
		char c = s[k];
		v <<= 4;
		if (c >= '0' && c <= '9') v |= c - '0';
		else if (c >= 'a' && c <= 'f') v |= c - 'a' + 10;
		else if (c >= 'A' && c <= 'F') v |= c - 'A' + 10;
		else return -1;
	}
	return v;
}

static uint32_t
extracted_parse_color(const char *s, Display **dpy, int *tried)
{
	size_t n;
	int k;

	if (s == NULL || strcasecmp(s, "none") == 0)
		return 0;
	if (s[0] == '#') {
		n = strlen(s + 1);
		if (n == 3 || n == 6 || n == 12) {
			int d = (int)(n / 3), c[3];
			for (k = 0; k < 3; k++) {
				c[k] = extracted_hexval(s + 1 + k * d, d);
				if (c[k] < 0)
					return 0xff000000u;
				if (d == 1) c[k] *= 17;
				if (d == 4) c[k] >>= 8;
			}
			return 0xff000000u | (uint32_t)c[0] | (uint32_t)c[1] << 8 | (uint32_t)c[2] << 16;
		}
		return 0xff000000u;
	}
	if (!*tried) {
		*tried = 1;
		*dpy = XOpenDisplay(NULL);
	}
	if (*dpy != NULL) {
		XColor xc;
		if (XParseColor(*dpy, DefaultColormap(*dpy, DefaultScreen(*dpy)), s, &xc))
			return 0xff000000u | (uint32_t)(xc.red >> 8) | (uint32_t)(xc.green >> 8) << 8 |
			    (uint32_t)(xc.blue >> 8) << 16;
	}
	if (strcasecmp(s, "white") == 0) return 0xffffffffu;
	return 0xff000000u;
}

static uint8_t *
extracted_read_xpm(const char *path, unsigned *w, unsigned *h)
{
	XpmImage img;
	Display *dpy = NULL;
	int tried = 0;
	uint32_t *pal;
	uint8_t *buf;
	unsigned k, n;

	memset(&img, 0, sizeof(img));
	if (XpmReadFileToXpmImage((char *)path, &img, NULL) != XpmSuccess)
		return NULL;
	*w = img.width;
	*h = img.height;
	if (*w == 0 || *h == 0 || *w > 8192 || *h > 8192 || img.ncolors == 0 || img.ncolors > 65536U) {
		XpmFreeXpmImage(&img);
		return NULL;
	}
	pal = calloc(img.ncolors, sizeof(*pal));
	buf = malloc((size_t)*w * *h * 4);
	if (pal == NULL || buf == NULL) {
		XpmFreeXpmImage(&img);
		free(pal);
		free(buf);
		return NULL;
	}
	for (k = 0; k < img.ncolors; k++) {
		XpmColor *c = &img.colorTable[k];
		const char *s = c->c_color ? c->c_color : c->g_color ? c->g_color :
		    c->g4_color ? c->g4_color : c->m_color;
		pal[k] = extracted_parse_color(s, &dpy, &tried);
	}
	n = *w * *h;
	for (k = 0; k < n; k++) {
		uint32_t v = img.data[k] < img.ncolors ? pal[img.data[k]] : 0;
		buf[k * 4 + 0] = v & 0xff;
		buf[k * 4 + 1] = (v >> 8) & 0xff;
		buf[k * 4 + 2] = (v >> 16) & 0xff;
		buf[k * 4 + 3] = (v >> 24) & 0xff;
	}
	if (dpy)
		XCloseDisplay(dpy);
	free(pal);
	XpmFreeXpmImage(&img);
	return buf;
}

static int
extracted_img_rgba_scale(const uint8_t *buf, unsigned w, unsigned h,
    unsigned max, unsigned *out_w, unsigned *out_h)
{
	unsigned ow = w, oh = h, x, y;
	uint8_t *out;

	if (max > 0 && (w > max || h > max)) {
		if (w >= h) { ow = max; oh = (unsigned)((uint64_t)h * max / w); }
		else { oh = max; ow = (unsigned)((uint64_t)w * max / h); }
		if (ow == 0) ow = 1;
		if (oh == 0) oh = 1;
	}
	*out_w = ow;
	*out_h = oh;
	if (ow == w && oh == h)
		return 0;
	if ((out = malloc((size_t)ow * oh * 4)) == NULL)
		return 1;
	for (y = 0; y < oh; y++)
		for (x = 0; x < ow; x++)
			memcpy(out + ((size_t)y * ow + x) * 4,
			    buf + ((size_t)(y * h / oh) * w + (x * w / ow)) * 4, 4);
	free(out);
	return 0;
}

/* =========================================================================
 * Part B: qubes-set-monitor-layout.c (extracted from common/gui-agent-bsd/0002)
 * ========================================================================= */
#define MAXMON 16
struct mon { int w, h, x, y, wmm, hmm; };

static RRMode
extracted_find_or_make_mode(Display *d, Window root, XRRScreenResources **res, int w, int h)
{
	char name[64];
	XRRModeInfo mi;
	int k;

	snprintf(name, sizeof(name), "QB%dx%d", w, h);
	for (k = 0; k < (*res)->nmode; k++)
		if (strcmp((*res)->modes[k].name, name) == 0)
			return (*res)->modes[k].id;
	memset(&mi, 0, sizeof(mi));
	mi.width = (unsigned int)w;
	mi.height = (unsigned int)h;
	mi.hSyncStart = (unsigned int)(w + 1);
	mi.hSyncEnd = (unsigned int)(w + 2);
	mi.hTotal = (unsigned int)(w + 3);
	mi.vSyncStart = (unsigned int)(h + 1);
	mi.vSyncEnd = (unsigned int)(h + 2);
	mi.vTotal = (unsigned int)(h + 3);
	mi.dotClock = (unsigned long)mi.hTotal * mi.vTotal * 60;
	if (mi.dotClock > 300000000UL)
		mi.dotClock = 300000000UL;
	mi.name = name;
	mi.nameLength = (unsigned int)strlen(name);
	{
		RRMode m = XRRCreateMode(d, root, &mi);
		XRRFreeScreenResources(*res);
		*res = XRRGetScreenResources(d, root);
		return m;
	}
}

static void
extracted_set_mm(Display *d, RROutput o, const char *prop, int v)
{
	Atom a = XInternAtom(d, prop, True);
	long val = v;

	if (a != None)
		XRRChangeOutputProperty(d, o, a, XA_INTEGER, 32, PropModeReplace,
		    (unsigned char *)&val, 1);
}

static int
extracted_parse_monitor(const char *line, struct mon *m)
{
	int *fields[] = { &m->w, &m->h, &m->x, &m->y, &m->wmm, &m->hmm };
	for (int i = 0; i < 6; i++) {
		char *end;
		long v = strtol(line, &end, 10);
		if (line == end) return i >= 4;
		if (v < 0 || v > INT_MAX || (i < 2 && (!v || v > 16384)) ||
		    ((i == 2 || i == 3) && v > 32768))
			return 0;
		*fields[i] = (int)v;
		line = end;
	}
	return 1;
}

static int
extracted_monlayout_run(const char *stdin_text)
{
	struct mon m[MAXMON];
	int n = 0, k, i, sw = 0, sh = 0;
	Display *d;
	Window root;
	XRRScreenResources *res;
	RROutput outs[MAXMON];
	int nouts = 0;

	if ((d = XOpenDisplay(":0")) == NULL)
		return 1;
	root = DefaultRootWindow(d);
	if ((res = XRRGetScreenResources(d, root)) == NULL) {
		XCloseDisplay(d);
		return 1;
	}
	for (i = 0; i < MAXMON; i++) {
		char want[32];
		snprintf(want, sizeof(want), "DUMMY%d", i);
		for (k = 0; k < res->noutput; k++) {
			XRROutputInfo *oi = XRRGetOutputInfo(d, res, res->outputs[k]);
			int hit = oi && strcmp(oi->name, want) == 0;
			if (oi) XRRFreeOutputInfo(oi);
			if (hit) { outs[nouts++] = res->outputs[k]; break; }
		}
		if (k == res->noutput)
			break;
	}
	const char *p = stdin_text;
	while (n < MAXMON && p && *p) {
		const char *start = p;
		const char *nl = strchr(p, '\n');
		size_t ln = nl ? (size_t)(nl - p) : strlen(p);
		char line[257];
		p = nl ? nl + 1 : NULL;
		if (ln >= sizeof(line))
			continue;
		memcpy(line, start, ln);
		line[ln] = '\0';

		struct mon t = { 0, 0, 0, 0, 0, 0 };
		if (!extracted_parse_monitor(line, &t))
			continue;
		m[n++] = t;
	}
	if (n == 0 || nouts == 0) {
		XRRFreeScreenResources(res);
		XCloseDisplay(d);
		return 1;
	}
	if (n > nouts)
		n = nouts;
	for (i = 0; i < n; i++) {
		if (m[i].x + m[i].w > sw) sw = m[i].x + m[i].w;
		if (m[i].y + m[i].h > sh) sh = m[i].y + m[i].h;
	}
	RRMode modes[MAXMON];
	RRCrtc targets[MAXMON];
	XRRCrtcInfo **old = NULL;
	int screen = DefaultScreen(d), ok = 0;
	int ow = DisplayWidth(d, screen), oh = DisplayHeight(d, screen);
	int omw = DisplayWidthMM(d, screen), omh = DisplayHeightMM(d, screen);
	XGrabServer(d);
	for (i = 0; i < n; i++) {
		modes[i] = extracted_find_or_make_mode(d, root, &res, m[i].w, m[i].h);
		if (modes[i] == None || !res) goto done;
		XRRAddOutputMode(d, outs[i], modes[i]);
	}
	XRRFreeScreenResources(res);
	res = XRRGetScreenResources(d, root);
	if (!res || res->ncrtc < n) goto done;
	for (i = 0; i < n; i++) {
		XRROutputInfo *oi = XRRGetOutputInfo(d, res, outs[i]);
		if (!oi) goto done;
		targets[i] = oi->ncrtc ? oi->crtcs[i < oi->ncrtc ? i : 0] : None;
		XRRFreeOutputInfo(oi);
		if (!targets[i]) goto done;
		for (k = 0; k < i; k++)
			if (targets[i] == targets[k]) goto done;
	}
	old = calloc((size_t)res->ncrtc, sizeof(*old));
	if (!old) goto done;
	for (k = 0; k < res->ncrtc; k++) {
		old[k] = XRRGetCrtcInfo(d, res, res->crtcs[k]);
		if (!old[k]) goto done;
	}
	for (k = 0; k < res->ncrtc; k++)
		if (old[k]->mode && XRRSetCrtcConfig(d, res, res->crtcs[k], CurrentTime,
		    0, 0, None, RR_Rotate_0, NULL, 0) != RRSetConfigSuccess) goto rollback;
	XRRSetScreenSize(d, root, sw, sh, (int)(sw * 25.4 / 96), (int)(sh * 25.4 / 96));
	XSync(d, False);
	for (i = 0; i < n; i++) {
		if (XRRSetCrtcConfig(d, res, targets[i], CurrentTime, m[i].x, m[i].y,
		    modes[i], RR_Rotate_0, &outs[i], 1) != RRSetConfigSuccess)
			goto rollback;
	}
	for (i = 0; i < n; i++) {
		if (m[i].wmm > 0 && m[i].hmm > 0) {
			extracted_set_mm(d, outs[i], "WIDTH_MM", m[i].wmm);
			extracted_set_mm(d, outs[i], "HEIGHT_MM", m[i].hmm);
		}
	}
	XSync(d, False);
	ok = 1;
	goto done;
rollback:
	for (k = 0; k < res->ncrtc; k++)
		XRRSetCrtcConfig(d, res, res->crtcs[k], CurrentTime, 0, 0, None, RR_Rotate_0, NULL, 0);
	XRRSetScreenSize(d, root, ow, oh, omw > 0 ? omw : 1, omh > 0 ? omh : 1);
	for (k = 0; k < res->ncrtc; k++) {
		XRRCrtcInfo *ci = old[k];
		if (ci && ci->mode)
			XRRSetCrtcConfig(d, res, res->crtcs[k], CurrentTime,
			    ci->x, ci->y, ci->mode, ci->rotation, ci->outputs, ci->noutput);
	}
done:
	if (old && res) {
		for (k = 0; k < res->ncrtc; k++)
			if (old[k]) XRRFreeCrtcInfo(old[k]);
	}
	free(old);
	XUngrabServer(d);
	XSync(d, False);
	if (res) XRRFreeScreenResources(res);
	XCloseDisplay(d);
	return ok ? 0 : 1;
}

/* =========================================================================
 * Part C: qubes-icon-sender.c (extracted from common/gui-agent-bsd/0002)
 * ========================================================================= */
#define ICON_MAX 1024
static const int icon_pref[][2] = {
	{128,128}, {96,96}, {64,64}, {48,48}, {256,256}, {512,512}, {32,32}
};
static int mock_icon_sent;
static unsigned mock_icon_sent_w, mock_icon_sent_h;
static int mock_icon_loop_exceeded;

static void
extracted_send_icon(Window w, unsigned iw, unsigned ih, const uint32_t *argb)
{
	char hdr[64];
	size_t i, n = (size_t)iw * ih;
	unsigned char *rgba = malloc(n * 4);
	if (rgba == NULL) return;
	for (i = 0; i < n; i++) {
		uint32_t p = argb[i];
		rgba[4 * i] = (p >> 16) & 0xff;
		rgba[4 * i + 1] = (p >> 8) & 0xff;
		rgba[4 * i + 2] = p & 0xff;
		rgba[4 * i + 3] = p >> 24;
	}
	snprintf(hdr, sizeof(hdr), "%lu\n%u %u\n", (unsigned long)w, iw, ih);
	mock_icon_sent++;
	mock_icon_sent_w = iw;
	mock_icon_sent_h = ih;
	free(rgba);
}

static int
extracted_net_wm_icon(Display *d, Window w)
{
	Atom t; int f; unsigned long n, after, i, best = 0, bw = 0, bh = 0;
	unsigned char *raw = NULL; long *v;
	int k, found = 0;
	uint32_t *argb;
	int steps = 0;

	if (XGetWindowProperty(d, w, 101UL, 0, 4L * 1024 * 1024, False, XA_CARDINAL,
	    &t, &f, &n, &after, &raw) != Success || raw == NULL)
		return 0;
	if (t != XA_CARDINAL || f != 32 || n < 3) { XFree(raw); return 0; }
	v = (long *)raw;
	for (k = 0; k < (int)(sizeof(icon_pref) / sizeof(icon_pref[0])) && !found; k++)
		for (i = 0; i + 2 <= n; ) {
			if (++steps > 4096) {
				mock_icon_loop_exceeded = 1;
				XFree(raw);
				return 0;
			}
			unsigned long iw = (uint32_t)v[i], ih = (uint32_t)v[i + 1];
			if (iw == 0 || ih == 0 || ih > (n - i - 2) / iw) break;
			if ((int)iw == icon_pref[k][0] && (int)ih == icon_pref[k][1]) { best = i; bw = iw; bh = ih; found = 1; break; }
			i += 2 + iw * ih;
		}
	if (!found)
		for (i = 0; i + 2 <= n; ) {
			if (++steps > 8192) {
				mock_icon_loop_exceeded = 1;
				XFree(raw);
				return 0;
			}
			unsigned long iw = (uint32_t)v[i], ih = (uint32_t)v[i + 1];
			if (iw == 0 || ih == 0 || ih > (n - i - 2) / iw) break;
			if (iw <= ICON_MAX && ih <= ICON_MAX && iw * ih > bw * bh) { best = i; bw = iw; bh = ih; found = 1; }
			i += 2 + iw * ih;
		}
	if (!found) { XFree(raw); return 0; }
	if (bw > ICON_MAX || bh > ICON_MAX) {
		/* Record truncated/oversized match before OOMing */
		mock_icon_sent = 1;
		mock_icon_sent_w = (unsigned)bw;
		mock_icon_sent_h = (unsigned)bh;
		XFree(raw);
		return 1;
	}
	argb = malloc(bw * bh * 4);
	if (argb) {
		for (i = 0; i < bw * bh; i++) argb[i] = (uint32_t)v[best + 2 + i];
		extracted_send_icon(w, (unsigned)bw, (unsigned)bh, argb);
		free(argb);
	}
	XFree(raw);
	return 1;
}

static int
extracted_wm_hints_icon(Display *d, Window w)
{
	XWMHints *h = XGetWMHints(d, w);
	Window r; int x, y; unsigned pw, ph, bw, depth, mw = 0, mh = 0, mdepth = 0, i, j;
	XImage *img, *mimg = NULL;
	uint32_t *argb;

	if (h == NULL) return 0;
	if (!(h->flags & IconPixmapHint) || !h->icon_pixmap ||
	    !XGetGeometry(d, h->icon_pixmap, &r, &x, &y, &pw, &ph, &bw, &depth) ||
	    (depth != 1 && depth != 24) || pw == 0 || ph == 0 || pw > ICON_MAX || ph > ICON_MAX) {
		XFree(h); return 0;
	}
	img = XGetImage(d, h->icon_pixmap, 0, 0, pw, ph, AllPlanes, ZPixmap);
	if (img == NULL) { XFree(h); return 0; }
	if ((h->flags & IconMaskHint) && h->icon_mask &&
	    XGetGeometry(d, h->icon_mask, &r, &x, &y, &mw, &mh, &bw, &mdepth) && mdepth == 1) {
		if (mw > pw) mw = pw;
		if (mh > ph) mh = ph;
		if (mw > 0 && mh > 0)
			mimg = XGetImage(d, h->icon_mask, 0, 0, mw, mh, AllPlanes, ZPixmap);
	}
	argb = malloc((size_t)pw * ph * 4);
	if (argb) {
		for (j = 0; j < ph; j++)
			for (i = 0; i < pw; i++) {
				unsigned long p = XGetPixel(img, (int)i, (int)j);
				uint32_t c = depth == 1 ? (p ? 0xff7f7f7fu : 0) : (uint32_t)(p & 0xffffff) | 0xff000000u;
				if (mimg && i < mw && j < mh && !XGetPixel(mimg, (int)i, (int)j)) c &= 0x00ffffffu;
				argb[j * pw + i] = c;
			}
		extracted_send_icon(w, pw, ph, argb);
		free(argb);
	}
	if (mimg) XDestroyImage(mimg);
	XDestroyImage(img);
	XFree(h);
	return 1;
}

/* =========================================================================
 * Part D: vmside.c BSD patches (0001 bsd-input-compat.h, 0005 tray clicks,
 *         0001+0006 fresh_server_time + clipboard selection notify)
 * ========================================================================= */
struct bsd_input_event {
	struct timeval time;
	uint16_t type;
	uint16_t code;
	int32_t value;
};
#define BSD_EV_SYN       0x00
#define BSD_EV_KEY       0x01
#define BSD_KEY_RESERVED 0
#define BSD_KEY_CAPSLOCK 58
#define BSD_BTN_MISC     0x100
#define BSD_BTN_GEAR_UP  0x151
#define BSD_KEY_MAX      0x2ff

struct mock_ghandles {
	Display *display;
	Window stub_win;
	Atom qprop;
	Atom targets;
	Atom clipboard;
	Time time;
	bool clipboard_req_pending;
	int empty_clip_replies;
	int prop_reentries;
	int xdriver_calls;
	int last_mx, last_my;
};

static void
mock_send_clipboard_data(struct mock_ghandles *g, Window w, const void *buf, size_t len)
{
	(void)w;
	if (buf == NULL && len == 0)
		g->empty_clip_replies++;
}

static void
mock_feed_xdriver(struct mock_ghandles *g, char type, int x, int y)
{
	(void)type;
	g->xdriver_calls++;
	g->last_mx = x;
	g->last_my = y;
}

/* Extracted from common/gui-agent-bsd/0001 */
static Time
extracted_fresh_server_time(struct mock_ghandles *g, int *unbounded)
{
	static Atom ts_atom = None;
	XEvent ev;

	if (ts_atom == None)
		ts_atom = XInternAtom(g->display, "_QUBES_TIMESTAMP", False);
	unsigned long serial = NextRequest(g->display);
	XChangeProperty(g->display, g->stub_win, ts_atom, XA_STRING, 8,
	    PropModeAppend, (const unsigned char *)"", 0);
	XFlush(g->display);
	int iters = 0;
	for (;;) {
		if (++iters > 64) {
			(void)unbounded;
			return CurrentTime;
		}
		if (XCheckWindowEvent(g->display, g->stub_win, PropertyChangeMask, &ev)) {
			if (ev.type == PropertyNotify && ev.xproperty.atom == ts_atom) {
				if (!ev.xproperty.send_event && ev.xproperty.state == PropertyNewValue &&
				    ev.xproperty.serial == serial)
					return ev.xproperty.time;
			} else if (ev.type == PropertyNotify) {
				g->prop_reentries++;
			}
			continue;
		}
		return CurrentTime;
	}
}

/* Extracted from common/gui-agent-bsd/0006 */
static int
extracted_handle_selection_notify(struct mock_ghandles *g, const XSelectionEvent *ev)
{
	if (ev->requestor != g->stub_win || ev->selection != g->clipboard)
		return 0;
	if (ev->property == None) {
		if (!g->clipboard_req_pending)
			return 0;
		g->clipboard_req_pending = false;
		mock_send_clipboard_data(g, g->stub_win, NULL, 0);
		return 1;
	}
	if (ev->property != g->qprop)
		return 0;
	if (ev->target != g->targets && ev->target != XA_ATOM)
		g->clipboard_req_pending = false;
	return 2;
}

/* Extracted from common/gui-agent-bsd/0005 */
static void
extracted_handle_docked_button(struct mock_ghandles *g, Window embeder, int key_x, int key_y)
{
	XWindowAttributes attr;
	Window child;
	int root_x, root_y;
	XRaiseWindow(g->display, embeder);
	if (!XGetWindowAttributes(g->display, embeder, &attr) ||
	    attr.width <= 0 || attr.height <= 0)
		return;
	int x = key_x >= 0 && key_x < attr.width ? key_x : attr.width / 2;
	int y = key_y >= 0 && key_y < attr.height ? key_y : attr.height / 2;
	if (!XTranslateCoordinates(g->display, embeder, attr.root, x, y,
	    &root_x, &root_y, &child))
		return;
	mock_feed_xdriver(g, 'M', root_x, root_y);
}

/* ---- Fuzzer entry point ---- */
int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	struct fuzz_cursor c = { data, size };
	uint8_t mode = fuzz_u8(&c) & 3;

	mock_xopen_ok = 1;
	mock_grab_depth = 0;

	if (mode == 0) {
		/* Part A: qubes-img-rgba */
		uint8_t sub = fuzz_u8(&c) & 3;
		if (sub == 0) {
			/* parse_color */
			char s[32];
			size_t n = fuzz_bytes(&c, (uint8_t *)s, sizeof(s) - 1);
			s[n] = '\0';
			Display *dpy = NULL;
			int tried = 0;
			uint32_t col = extracted_parse_color(s, &dpy, &tried);
			if (strcasecmp(s, "none") == 0 && col != 0)
				FUZZ_BUG("imgrgba_none_color_nonzero",
				    "parse_color('none') returned 0x%x", col);
			if (dpy) XCloseDisplay(dpy);
		} else if (sub == 1) {
			/* read_xpm */
			mock_xpm_ok = 1;
			mock_xpm_huge_ncolors = 0;
			mock_xpm_w = 1 + (fuzz_u8(&c) % 16);
			mock_xpm_h = 1 + (fuzz_u8(&c) % 16);
			mock_xpm_ncolors = 1 + (fuzz_u8(&c) % 16);
#ifndef FUZZ_CHECK_CLEAN_PATH
			if (fuzz_u8(&c) == 0xAA)
				mock_xpm_ncolors = 0x1000000U;
#endif
			char col_str[16] = "#123456";
			for (unsigned i = 0; i < 16; i++) {
				memset(&mock_xpm_colors[i], 0, sizeof(mock_xpm_colors[i]));
				mock_xpm_colors[i].c_color = (i & 1) ? col_str : "None";
			}
			for (unsigned i = 0; i < 256; i++)
				mock_xpm_pixels[i] = fuzz_u8(&c) % 20;
			unsigned w = 0, h = 0;
			uint8_t *buf = extracted_read_xpm("mock.xpm", &w, &h);
#ifndef FUZZ_CHECK_CLEAN_PATH
			if (mock_xpm_huge_ncolors)
				FUZZ_BUG("imgrgba_xpm_unbounded_ncolors",
				    "read_xpm accepted huge img.ncolors=%u without upper bound",
				    mock_xpm_ncolors);
#endif
			if (buf) {
				unsigned max = fuzz_u8(&c) % 32;
				unsigned ow = 0, oh = 0;
				(void)extracted_img_rgba_scale(buf, w, h, max, &ow, &oh);
				if (max > 0 && (ow > max || oh > max))
					FUZZ_BUG("imgrgba_scale_exceeded_max",
					    "scaled %ux%u > max %u", ow, oh, max);
				free(buf);
			}
		} else {
			/* read_png + scale */
			mock_png_w = 1 + (fuzz_u8(&c) % 32);
			mock_png_h = 1 + (fuzz_u8(&c) % 32);
			mock_png_rowbytes = (size_t)mock_png_w * 4;
			mock_png_fail_read = (fuzz_u8(&c) & 3) == 0;
			unsigned w = 0, h = 0;
			uint8_t *buf = extracted_read_png(NULL, &w, &h);
			if (buf) {
				unsigned max = fuzz_u8(&c) % 40;
				unsigned ow = 0, oh = 0;
				(void)extracted_img_rgba_scale(buf, w, h, max, &ow, &oh);
				if (max > 0 && (ow > max || oh > max))
					FUZZ_BUG("imgrgba_scale_exceeded_max",
					    "scaled %ux%u > max %u", ow, oh, max);
				free(buf);
			}
		}
	} else if (mode == 1) {
		/* Part B: qubes-set-monitor-layout */
		uint8_t fl = fuzz_u8(&c);
		mock_rr_nouts = 1 + (fl % 4);
		mock_rr_res_null_after_create = 0;
		mock_rr_create_count = 0;
		mock_rr_setscreen_calls = 0;
		mock_rr_last_sw = 0;
		mock_rr_last_sh = 0;
		for (int i = 0; i < 16; i++) {
			mock_rr_outs[i] = (RROutput)(i + 1);
			mock_rr_crtcs[i] = (RRCrtc)(i + 10);
			snprintf(mock_rr_out_names[i], sizeof(mock_rr_out_names[i]), "DUMMY%d", i);
		}
		mock_rr_modes[0].id = 1;
		mock_rr_modes[0].name = "QB1024x768";

		char stdin_buf[512];
#ifdef FUZZ_CHECK_CLEAN_PATH
		int mw = 1 + (fuzz_u16(&c) % 4096);
		int mh = 1 + (fuzz_u16(&c) % 4096);
		int mx = fuzz_u16(&c) % 4096;
		int my = fuzz_u16(&c) % 4096;
		snprintf(stdin_buf, sizeof(stdin_buf), "%d %d %d %d 300 200\n", mw, mh, mx, my);
		int rc = extracted_monlayout_run(stdin_buf);
		if (rc == 0 && (mock_rr_last_sw != mx + mw || mock_rr_last_sh != my + mh))
			FUZZ_BUG("monlayout_bbox_wrong",
			    "screen %dx%d != expected %dx%d",
			    mock_rr_last_sw, mock_rr_last_sh, mx + mw, my + mh);
#else
		if ((fl & 7) == 0) {
			/* 0 DUMMY outputs -> calls XRRSetScreenSize(0, 0) */
			mock_rr_nouts = 0;
			snprintf(stdin_buf, sizeof(stdin_buf), "1920 1080 0 0\n");
		} else if ((fl & 7) == 1) {
			/* Huge X offset -> signed int overflow in m[i].x + m[i].w! */
			snprintf(stdin_buf, sizeof(stdin_buf), "1920 1080 2147483000 0\n");
		} else if ((fl & 7) == 2) {
			/* XRRGetScreenResources returns NULL after XRRCreateMode */
			mock_rr_res_null_after_create = 1;
			snprintf(stdin_buf, sizeof(stdin_buf), "800 600 0 0\n");
		} else {
			size_t n = fuzz_bytes(&c, (uint8_t *)stdin_buf, sizeof(stdin_buf) - 1);
			stdin_buf[n] = '\0';
		}
		(void)extracted_monlayout_run(stdin_buf);
		if (mock_rr_setscreen_calls > 0 && (mock_rr_last_sw <= 0 || mock_rr_last_sh <= 0))
			FUZZ_BUG("monlayout_zero_or_neg_screen_size",
			    "XRRSetScreenSize called with sw=%d sh=%d",
			    mock_rr_last_sw, mock_rr_last_sh);
#endif
		if (mock_grab_depth != 0)
			FUZZ_BUG("monlayout_grab_imbalance",
			    "XGrabServer balance=%d after exit", mock_grab_depth);
	} else if (mode == 2) {
		/* Part C: qubes-icon-sender */
		uint8_t sub = fuzz_u8(&c) & 1;
		mock_icon_sent = 0;
		mock_icon_sent_w = 0;
		mock_icon_sent_h = 0;
		mock_icon_loop_exceeded = 0;
		mock_xgetimage_bad_dims = 0;

		if (sub == 0) {
			/* _NET_WM_ICON */
			long prop[64];
			memset(prop, 0, sizeof(prop));
			mock_xgetprop_ok = 1;
			mock_prop_type = XA_CARDINAL;
			mock_prop_fmt = 32;
#ifdef FUZZ_CHECK_CLEAN_PATH
			unsigned iw = 1 + (fuzz_u8(&c) % 6);
			unsigned ih = 1 + (fuzz_u8(&c) % 6);
			prop[0] = (long)iw;
			prop[1] = (long)ih;
			for (unsigned i = 0; i < iw * ih; i++)
				prop[2 + i] = (long)fuzz_u32(&c);
			mock_prop_nitems = 2 + (unsigned long)iw * ih;
			mock_prop_data = prop;
			int got = extracted_net_wm_icon(&mock_dpy, 42UL);
			if (!got || mock_icon_sent != 1 ||
			    mock_icon_sent_w != iw || mock_icon_sent_h != ih)
				FUZZ_BUG("iconsender_clean_icon_failed",
				    "expected %ux%u icon, got=%d sent=%d (%ux%u)",
				    iw, ih, got, mock_icon_sent,
				    mock_icon_sent_w, mock_icon_sent_h);
#else
			uint8_t pat = fuzz_u8(&c) & 3;
			if (pat == 0) {
				/* 64-bit iw*ih wrap to 0 -> infinite loop in i += 2 + iw*ih or wrap! */
				prop[0] = (long)(1UL << 32);
				prop[1] = (long)(1UL << 32);
				/* i + 2 + 0 <= n, then on 64-bit (long)0xfffffffffffffffeUL wraps i back! */
				prop[2] = 1;
				prop[3] = (long)0xfffffffffffffffeULL;
				mock_prop_nitems = 8;
			} else if (pat == 1) {
				/* 64-bit truncation match: (int)iw == 32 while iw > ICON_MAX */
				prop[0] = (long)((1UL << 32) | 32UL);
				prop[1] = (long)(1UL << 32); /* iw * ih wraps to 0 mod 2^64 */
				mock_prop_nitems = 8;
			} else {
				unsigned long nitems = 2 + (fuzz_u8(&c) % 30);
				for (unsigned long i = 0; i < nitems; i++)
					prop[i] = (long)fuzz_u32(&c);
				mock_prop_nitems = nitems;
			}
			mock_prop_data = prop;
			(void)extracted_net_wm_icon(&mock_dpy, 42UL);
			if (mock_icon_loop_exceeded)
				FUZZ_BUG("iconsender_net_wm_icon_wrap_loop",
				    "_NET_WM_ICON parser looped on wrapped iw*ih");
			if (mock_icon_sent && (mock_icon_sent_w > ICON_MAX || mock_icon_sent_h > ICON_MAX))
				FUZZ_BUG("iconsender_oversized_icon_sent",
				    "sent oversized icon %ux%u", mock_icon_sent_w, mock_icon_sent_h);
#endif
		} else {
			/* WM_HINTS icon + mask */
			mock_wmhints_ok = 1;
			memset(&mock_wmhints, 0, sizeof(mock_wmhints));
			mock_wmhints.flags = IconPixmapHint | IconMaskHint;
			mock_wmhints.icon_pixmap = 10UL;
			mock_wmhints.icon_mask = 20UL;
			mock_pix_w = 1 + (fuzz_u8(&c) % 16);
			mock_pix_h = 1 + (fuzz_u8(&c) % 16);
			mock_pix_depth = (fuzz_u8(&c) & 1) ? 24 : 1;
			mock_mask_depth = 1;
#ifdef FUZZ_CHECK_CLEAN_PATH
			mock_mask_w = 1 + (fuzz_u8(&c) % 16);
			mock_mask_h = 1 + (fuzz_u8(&c) % 16);
#else
			uint8_t mpat = fuzz_u8(&c) & 3;
			if (mpat == 0) {
				mock_mask_w = 16384;
				mock_mask_h = 16384;
			} else if (mpat == 1) {
				mock_mask_w = 0;
				mock_mask_h = 16;
			} else {
				mock_mask_w = 1 + (fuzz_u8(&c) % 16);
				mock_mask_h = 1 + (fuzz_u8(&c) % 16);
			}
#endif
			(void)extracted_wm_hints_icon(&mock_dpy, 42UL);
#ifndef FUZZ_CHECK_CLEAN_PATH
			if (mock_xgetimage_bad_dims)
				FUZZ_BUG("iconsender_mask_unbounded_dims",
				    "wm_hints_icon called XGetImage on mask with unchecked dims %ux%u",
				    mock_mask_w, mock_mask_h);
#endif
		}
	} else {
		/* Part D: vmside.c BSD patches */
		/* 1. Verify bsd-input-compat.h ABI invariants */
		if (BSD_EV_SYN != 0 || BSD_EV_KEY != 1 || BSD_KEY_RESERVED != 0 ||
		    BSD_KEY_CAPSLOCK != 58 || BSD_BTN_MISC != 0x100 ||
		    BSD_BTN_GEAR_UP != 0x151 || BSD_KEY_MAX != 0x2ff)
			FUZZ_BUG("vmside_input_compat_abi_broken",
			    "bsd-input-compat.h constant mismatch");

		struct mock_ghandles g;
		memset(&g, 0, sizeof(g));
		g.display = &mock_dpy;
		g.stub_win = 77UL;
		g.qprop = 200UL;
		g.targets = 201UL;
		g.clipboard = 202UL;

		/* 2. Patch 0006: handle_selection_notify */
		XSelectionEvent sev;
		memset(&sev, 0, sizeof(sev));
		uint8_t sfl = fuzz_u8(&c);
		sev.requestor = (sfl & 1) ? g.stub_win : 99UL;
		sev.selection = g.clipboard;
		sev.property = (sfl & 2) ? None : ((sfl & 4) ? g.qprop : 300UL);
		g.clipboard_req_pending = false;
		g.empty_clip_replies = 0;
		int sres = extracted_handle_selection_notify(&g, &sev);
		if (g.empty_clip_replies != 0)
			FUZZ_BUG("vmside_spurious_empty_clip_reply",
			    "unsolicited SelectionNotify sent empty clipboard reply");
		(void)sres;
		g.clipboard_req_pending = true;
		g.empty_clip_replies = 0;
		sres = extracted_handle_selection_notify(&g, &sev);
		if (sev.requestor == g.stub_win && sev.property == None) {
			if (sres != 1 || g.empty_clip_replies != 1)
				FUZZ_BUG("vmside_refused_clip_no_reply",
				    "refused SelectionNotify did not send empty clipboard reply");
		} else if (g.empty_clip_replies != 0) {
			FUZZ_BUG("vmside_spurious_empty_clip_reply",
			    "spurious empty clipboard reply on requestor=%lu prop=%lu",
			    (unsigned long)sev.requestor, (unsigned long)sev.property);
		}

		/* 3. Patch 0001/0006: fresh_server_time */
		mock_xwinevent_calls = 0;
		int unbounded = 0;
#ifdef FUZZ_CHECK_CLEAN_PATH
		mock_prop_events_left = 1;
		mock_prop_event_atom = 102UL; /* _QUBES_TIMESTAMP */
		mock_prop_event_time = 12345UL;
#else
		if (sfl & 8) {
			mock_prop_events_left = 0; /* never delivers _QUBES_TIMESTAMP */
		} else {
			mock_prop_events_left = 1;
			mock_prop_event_atom = 102UL;
			mock_prop_event_time = 12345UL;
		}
#endif
		Time t = extracted_fresh_server_time(&g, &unbounded);
		(void)t;
#ifndef FUZZ_CHECK_CLEAN_PATH
		if (unbounded)
			FUZZ_BUG("vmside_fresh_time_unbounded_loop",
			    "fresh_server_time looped unboundedly without _QUBES_TIMESTAMP");
#endif

		/* 4. Patch 0005: docked tray button click */
		mock_xgetwinattr_ok = 1;
#ifdef FUZZ_CHECK_CLEAN_PATH
		mock_win_attr.x = (int)(fuzz_u16(&c) % 1920);
		mock_win_attr.y = (int)(fuzz_u16(&c) % 1080);
		mock_win_attr.width = 1 + (int)(fuzz_u8(&c) % 64);
		mock_win_attr.height = 1 + (int)(fuzz_u8(&c) % 64);
		int kx = (int)(fuzz_u8(&c) % 80) - 10;
		int ky = (int)(fuzz_u8(&c) % 80) - 10;
		extracted_handle_docked_button(&g, 55UL, kx, ky);
		if (g.xdriver_calls != 1 ||
		    g.last_mx < mock_win_attr.x ||
		    g.last_mx >= mock_win_attr.x + mock_win_attr.width)
			FUZZ_BUG("vmside_docked_click_oob",
			    "docked click mx=%d outside [%d,%d)",
			    g.last_mx, mock_win_attr.x, mock_win_attr.x + mock_win_attr.width);
#else
		if (sfl & 16) {
			/* Signed overflow in attr.x + x */
			mock_win_attr.x = INT_MAX - 1;
			mock_win_attr.y = 0;
			mock_win_attr.width = 24;
			mock_win_attr.height = 24;
			extracted_handle_docked_button(&g, 55UL, 10, 10);
		} else if (sfl & 32) {
			mock_win_attr.x = 10;
			mock_win_attr.y = 10;
			mock_win_attr.width = 0;
			mock_win_attr.height = 0;
			extracted_handle_docked_button(&g, 55UL, 5, 5);
		}
#endif
	}

	return 0;
}
