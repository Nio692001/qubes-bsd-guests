/* Drive qubes-network-prompt on a private X display with XTest.
 * Usage: test-network-prompt-x11 PROMPT  (DISPLAY set to an isolated Xvfb;
 * run as an ordinary user: the prompt refuses root).
 * Another window holds the keyboard focus when the prompt maps, as on the
 * desktop when the tray opens it; typing must still reach the prompt. */
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/keysym.h>
#include <X11/extensions/XTest.h>
#include <assert.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

static Display *d;

static Window
find(Window top)
{
	Window root, parent, *kids = NULL, hit = 0;
	unsigned int n;
	XClassHint h;
	if (XGetClassHint(d, top, &h)) {
		int ours = !strcmp(h.res_class, "QubesNetworkPrompt");
		XFree(h.res_name);
		XFree(h.res_class);
		if (ours) return top;
	}
	if (!XQueryTree(d, top, &root, &parent, &kids, &n)) return 0;
	for (unsigned int i = 0; i < n && !hit; i++) hit = find(kids[i]);
	if (kids) XFree(kids);
	return hit;
}

static void
key(KeySym k)
{
	KeyCode c = XKeysymToKeycode(d, k);
	XTestFakeKeyEvent(d, c, True, 0);
	XTestFakeKeyEvent(d, c, False, 0);
	XSync(d, False);
	usleep(20000);
}

static void
type(const char *s)
{
	for (; *s; s++) key((KeySym)*s);
}

static void
click(Window w, int x, int y)
{
	int rx, ry;
	Window child;
	XTranslateCoordinates(d, w, DefaultRootWindow(d), x, y, &rx, &ry, &child);
	XTestFakeMotionEvent(d, -1, rx, ry, 0);
	XTestFakeButtonEvent(d, 1, True, 0);
	XTestFakeButtonEvent(d, 1, False, 0);
	XSync(d, False);
	usleep(50000);
}

/* Start the prompt with a decoy window focused; return its window. */
static Window
start(const char *prompt, pid_t *pid, int *out)
{
	Window decoy = XCreateSimpleWindow(d, DefaultRootWindow(d), 500, 500, 50, 50, 0, 0, 0);
	XSelectInput(d, decoy, KeyPressMask);
	XMapWindow(d, decoy);
	XSync(d, False);
	usleep(100000);
	XSetInputFocus(d, decoy, RevertToParent, CurrentTime);
	XSync(d, False);
	int p[2];
	assert(!pipe(p));
	*pid = fork();
	if (!*pid) {
		dup2(p[1], STDOUT_FILENO);
		close(p[0]);
		execl(prompt, "qubes-network-prompt", "test", NULL);
		_exit(127);
	}
	close(p[1]);
	*out = p[0];
	Window w = 0;
	for (int i = 0; i < 100 && !w; i++) {
		usleep(50000);
		w = find(DefaultRootWindow(d));
	}
	assert(w);
	usleep(300000);
	return w;
}

static int
alive(pid_t pid)
{
	usleep(400000);
	return waitpid(pid, NULL, WNOHANG) == 0;
}

static int
finish(pid_t pid, int out, char *buf, size_t len)
{
	int status;
	ssize_t n = read(out, buf, len - 1);
	buf[n > 0 ? n : 0] = 0;
	close(out);
	assert(waitpid(pid, &status, 0) == pid);
	return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

int
main(int argc, char **argv)
{
	char buf[128];
	pid_t pid;
	int out, ev, er, maj, min;
	assert(argc == 2 && getenv("PRIVATE_XVFB_TEST"));
	alarm(60);
	d = XOpenDisplay(NULL);
	assert(d && XTestQueryExtension(d, &ev, &er, &maj, &min));

	/* Typing reaches the prompt although another window had the focus;
	 * too short is refused, then the full passphrase is accepted by Enter. */
	Window w = start(argv[1], &pid, &out);
	type("abc");
	key(XK_Return);
	assert(alive(pid));
	type("defghi");
	key(XK_Return);
	assert(finish(pid, out, buf, sizeof(buf)) == 0 && !strcmp(buf, "abcdefghi"));
	puts("PASS prompt takes the keyboard focus; Enter needs 8 characters");

	/* The Connect button. */
	w = start(argv[1], &pid, &out);
	click(w, 366, 107);
	assert(alive(pid));
	type("passphrase1");
	click(w, 366, 107);
	assert(finish(pid, out, buf, sizeof(buf)) == 0 && !strcmp(buf, "passphrase1"));
	puts("PASS Connect button sends the passphrase");

	w = start(argv[1], &pid, &out);
	type("abc");
	assert(kill(pid, SIGTERM) == 0);
	assert(finish(pid, out, buf, sizeof(buf)) == 1 && !buf[0]);
	puts("PASS interrupted prompt sends nothing");

	/* Cancel and Escape send nothing. */
	w = start(argv[1], &pid, &out);
	type("passphrase2");
	click(w, 62, 107);
	assert(finish(pid, out, buf, sizeof(buf)) == 1 && !buf[0]);
	w = start(argv[1], &pid, &out);
	type("passphrase3");
	key(XK_Escape);
	assert(finish(pid, out, buf, sizeof(buf)) == 1 && !buf[0]);
	puts("PASS Cancel and Escape send nothing");
	return 0;
}
