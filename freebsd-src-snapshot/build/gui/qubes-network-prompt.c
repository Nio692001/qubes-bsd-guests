/* FreeBSD fallback for images without ssh-askpass. No echo or clipboard. */
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/keysym.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

int
main(int argc, char **argv)
{
	if (argc != 2 || !getuid() || !geteuid()) return 1;
	Display *d = XOpenDisplay(NULL);
	if (!d) return 1;
	int s = DefaultScreen(d);
	Window w = XCreateSimpleWindow(d, DefaultRootWindow(d), 0, 0, 440, 126,
	    0, BlackPixel(d,s), WhitePixel(d,s));
	GC gc = DefaultGC(d,s);
	XClassHint hint = {argv[1], "QubesNetworkPrompt"};
	XSetClassHint(d, w, &hint);
	XStoreName(d, w, "Wi-Fi sign-in");
	Atom closemsg = XInternAtom(d, "WM_DELETE_WINDOW", False);
	XSetWMProtocols(d, w, &closemsg, 1);
	XSelectInput(d, w, ExposureMask | KeyPressMask | ButtonPressMask);
	XMapRaised(d, w);
	char input[64] = {0}, stars[64];
	memset(stars, '*', sizeof(stars));
	int n = 0, ok = 0;
	for (;;) {
		XEvent e;
		XNextEvent(d, &e);
		if (e.type == ClientMessage && (Atom)e.xclient.data.l[0] == closemsg) break;
		if (e.type == ButtonPress) {
			int x = e.xbutton.x, y = e.xbutton.y;
			if (y >= 78 && y <= 108) {
				if (x >= 12 && x <= 112) break;
				if (x >= 316 && x <= 416 && n >= 8) { ok = 1; break; }
			}
		}
		if (e.type == KeyPress) {
			KeySym key;
			char ch[8];
			int len = XLookupString(&e.xkey, ch, sizeof(ch), &key, NULL);
			if (key == XK_Escape) break;
			if (key == XK_Return && n >= 8) { ok = 1; break; }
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
		XDrawRectangle(d,w,gc,12,78,100,30);
		XDrawString(d,w,gc,36,98,"Cancel",6);
		XDrawRectangle(d,w,gc,316,78,100,30);
		XDrawString(d,w,gc,342,98,"Connect",7);
	}
	if (ok) ok = write(STDOUT_FILENO, input, n) == n;
	explicit_bzero(input, sizeof(input));
	XCloseDisplay(d);
	return !ok;
}
