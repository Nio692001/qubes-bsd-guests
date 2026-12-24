/* FreeBSD fallback for images without ssh-askpass. No echo or clipboard.
 * It asks the window manager for keyboard focus and takes it on map and on
 * any click, so typed characters reach it; Connect and Enter with fewer than
 * 8 characters say so instead of doing nothing. */
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/keysym.h>
#include <X11/Xproto.h>
#include <stdio.h>
#include <sys/resource.h>
#include <signal.h>
#include <string.h>
#include <unistd.h>

/* A focus request can race the window manager mapping the frame. Ignore
 * only that refusal; any other X error still ends the prompt. */
static int (*xerror_default)(Display *, XErrorEvent *);
static int
xerror(Display *d, XErrorEvent *e)
{
	if (e->request_code == X_SetInputFocus)
		return 0;
	return xerror_default(d, e);
}

static char input[64], ch[8];

static void
terminate_prompt(int sig)
{
	(void)sig;
	for (size_t i = 0; i < sizeof(input); i++) ((volatile char *)input)[i] = 0;
	for (size_t i = 0; i < sizeof(ch); i++) ((volatile char *)ch)[i] = 0;
	_exit(1);
}

int
main(int argc, char **argv)
{
	struct rlimit zero = {0, 0};
	if (setrlimit(RLIMIT_CORE, &zero) || signal(SIGTERM, terminate_prompt) == SIG_ERR)
		return 1;
	if (argc != 2 || !getuid() || !geteuid()) return 1;
	Display *d = XOpenDisplay(NULL);
	if (!d) return 1;
	xerror_default = XSetErrorHandler(xerror);
	int s = DefaultScreen(d);
	Window w = XCreateSimpleWindow(d, DefaultRootWindow(d), 0, 0, 440, 140,
	    0, BlackPixel(d,s), WhitePixel(d,s));
	GC gc = DefaultGC(d,s);
	XClassHint hint = {argv[1], "QubesNetworkPrompt"};
	XSetClassHint(d, w, &hint);
	XStoreName(d, w, "Wi-Fi sign-in");
	Atom closemsg = XInternAtom(d, "WM_DELETE_WINDOW", False);
	XSetWMProtocols(d, w, &closemsg, 1);
	XWMHints wm = {.flags = InputHint, .input = True};
	XSetWMHints(d, w, &wm);
	XSelectInput(d, w, ExposureMask | KeyPressMask | ButtonPressMask | StructureNotifyMask);
	XMapRaised(d, w);
	char stars[64];
	memset(stars, '*', sizeof(stars));
	int n = 0, ok = 0, tooshort = 0;
	for (;;) {
		XEvent e;
		XNextEvent(d, &e);
		if (e.type == ClientMessage && (Atom)e.xclient.data.l[0] == closemsg) break;
		if (e.type == MapNotify)
			XSetInputFocus(d, w, RevertToParent, CurrentTime);
		if (e.type == ButtonPress) {
			int x = e.xbutton.x, y = e.xbutton.y;
			XSetInputFocus(d, w, RevertToParent, e.xbutton.time);
			if (y >= 92 && y <= 122) {
				if (x >= 12 && x <= 112) break;
				if (x >= 316 && x <= 416) {
					if (n >= 8) { ok = 1; break; }
					tooshort = 1;
				}
			}
		}
		if (e.type == KeyPress) {
			KeySym key;
			int len = XLookupString(&e.xkey, ch, sizeof(ch), &key, NULL);
			if (key == XK_Escape) break;
			if (key == XK_Return) {
				if (n >= 8) { ok = 1; break; }
				tooshort = 1;
			} else tooshort = 0;
			if (key == XK_BackSpace && n) input[--n] = 0;
			else if (len == 1 && ch[0] >= 32 && ch[0] <= 126 && n < 63)
				input[n++] = ch[0];
			explicit_bzero(ch, sizeof(ch));
		}
		XClearWindow(d,w);
		const char *label = "Wi-Fi passphrase (8 to 63 characters)";
		XDrawString(d,w,gc,12,22,label,strlen(label));
		XDrawRectangle(d,w,gc,12,34,404,28);
		XDrawString(d,w,gc,20,53,stars,n);
		if (tooshort) {
			const char *why = "Enter at least 8 characters, then Connect.";
			XDrawString(d,w,gc,12,80,why,strlen(why));
		}
		XDrawRectangle(d,w,gc,12,92,100,30);
		XDrawString(d,w,gc,36,112,"Cancel",6);
		XDrawRectangle(d,w,gc,316,92,100,30);
		XDrawString(d,w,gc,342,112,"Connect",7);
	}
	explicit_bzero(ch, sizeof(ch));
	if (ok) ok = write(STDOUT_FILENO, input, n) == n;
	explicit_bzero(input, sizeof(input));
	XCloseDisplay(d);
	return !ok;
}
