/* FreeBSD net80211 backend for the shared tray controller. */
#include <openssl/evp.h>
#include <sys/stat.h>
#include <time.h>

static void
parse_nodes(struct result *r, const unsigned char *p, size_t len)
{
	while (len >= sizeof(struct ieee80211req_scan_result) && r->count < NETWORKS) {
		struct ieee80211req_scan_result s;
		memcpy(&s, p, sizeof(s));
		if (s.isr_len < sizeof(s) || s.isr_len > len ||
		    s.isr_ie_off < sizeof(s) || s.isr_ie_off + s.isr_ssid_len > s.isr_len)
			break;
		const unsigned char *id = p + s.isr_ie_off;
		int n = s.isr_ssid_len;
		int locked = !!(s.isr_capinfo & IEEE80211_CAPINFO_PRIVACY);
		int valid = n > 0 && n <= 32;
		for (int i = 0; valid && i < n; i++)
			if (id[i] < 32 || id[i] > 126) valid = 0;
		for (int i = 0; valid && i < r->count; i++)
			if ((int)strlen(r->nets[i].ssid) == n && r->nets[i].locked == locked &&
			    !memcmp(r->nets[i].ssid, id, n)) valid = 0;
		if (valid) {
			struct network *net = &r->nets[r->count++];
			memcpy(net->ssid, id, n);
			net->ssid[n] = 0;
			net->locked = locked;
		}
		len -= s.isr_len;
		p += s.isr_len;
	}
}

/* An active scan request on an associated interface makes net80211 leave
 * the network unless the driver can scan in the background (iwm cannot).
 * Then only the cached scan results are read. 0 means: do not request. */
static int
scan_flags(int associated, int bgscan)
{
	int f = IEEE80211_IOC_SCAN_ACTIVE | IEEE80211_IOC_SCAN_ONCE |
	    IEEE80211_IOC_SCAN_NOPICK | IEEE80211_IOC_SCAN_NOJOIN;
	if (!associated)
		return f;
	return bgscan ? f | IEEE80211_IOC_SCAN_BGSCAN : 0;
}

static int
associated(int fd, const char *name)
{
	struct ifmediareq m = {0};
	strlcpy(m.ifm_name, name, sizeof(m.ifm_name));
	return !ioctl(fd, SIOCGIFMEDIA, &m) && (m.ifm_status & IFM_AVALID) &&
	    (m.ifm_status & IFM_ACTIVE);
}

static int
bgscan_capable(int fd, const char *name)
{
	/* One channel slot is the smallest reply net80211 accepts. */
	union {
		struct ieee80211_devcaps_req dc;
		unsigned char space[IEEE80211_DEVCAPS_SIZE(1)];
	} caps;
	struct ieee80211req req = {0};
	memset(&caps, 0, sizeof(caps));
	strlcpy(req.i_name, name, sizeof(req.i_name));
	req.i_type = IEEE80211_IOC_DEVCAPS;
	req.i_data = &caps;
	req.i_len = IEEE80211_DEVCAPS_SIZE(1);
	return !ioctl(fd, SIOCG80211, &req) &&
	    (caps.dc.dc_drivercaps & IEEE80211_C_BGSCAN);
}

static int
discover(int fd, char *name, struct result *r)
{
	struct ieee80211req req = {0};
	struct ieee80211_scan_req sr = {0};
	unsigned char buf[32768];
	if (!run((char *[]){"/sbin/ifconfig", name, "up", NULL}, NULL))
		return 0;
	strlcpy(req.i_name, name, sizeof(req.i_name));
	sr.sr_flags = scan_flags(associated(fd, name), bgscan_capable(fd, name));
	if (sr.sr_flags) {
		sr.sr_duration = IEEE80211_IOC_SCAN_FOREVER;
		req.i_type = IEEE80211_IOC_SCAN_REQ;
		req.i_data = &sr;
		req.i_len = sizeof(sr);
		if (ioctl(fd, SIOCS80211, &req) && errno != EINPROGRESS && errno != EBUSY)
			return 0;
		sleep(2);
	}
	for (int i = 0; i < 10; i++) {
		req.i_type = IEEE80211_IOC_SCAN_RESULTS;
		req.i_data = buf;
		req.i_len = sizeof(buf);
		if (ioctl(fd, SIOCG80211, &req) == 0 && req.i_len <= sizeof(buf)) {
			parse_nodes(r, buf, req.i_len);
			if (r->count) return 1;
		} else if (errno != EBUSY && errno != EAGAIN)
			return 0;
		usleep(500000);
	}
	return 1;
}

static void
hex(char *dst, const unsigned char *src, size_t n)
{
	for (size_t i = 0; i < n; i++)
		snprintf(dst+2*i, 3, "%02x", src[i]);
}

static pid_t
wait_child(pid_t pid, int *status)
{
	pid_t rc;
	do { rc = waitpid(pid, status, 0); } while (rc < 0 && errno == EINTR);
	return rc;
}

/* Use a pipe instead of a configuration file. Encode the network name as
 * hex so received text cannot introduce supplicant configuration directives. */
static int
supplicant(struct request *q)
{
	char id[65] = {0}, key[65] = {0}, config[320], pidfile[96];
	unsigned char psk[32] = {0};
	size_t n = strlen(q->ssid);
	hex(id, (unsigned char *)q->ssid, n);
	if (*q->pass) {
		if (!PKCS5_PBKDF2_HMAC_SHA1(q->pass, strlen(q->pass),
		    (unsigned char *)q->ssid, n, 4096, sizeof(psk), psk)) {
			explicit_bzero(psk, sizeof(psk));
			return 0;
		}
		hex(key, psk, sizeof(psk));
		explicit_bzero(psk, sizeof(psk));
	}
	int len = snprintf(config, sizeof(config), "ctrl_interface=/var/run/qubes-tray-wpa\nnetwork={\n ssid=%s\n %s%s\n}\n",
	    id, *key ? "psk=" : "key_mgmt=NONE", key);
	explicit_bzero(key, sizeof(key));
	snprintf(pidfile, sizeof(pidfile), "/var/run/wpa_supplicant/%s.pid", q->name);
	int fds[2], status, ok = 0;
	if (mkdir("/var/run/wpa_supplicant", 0700) && errno != EEXIST) goto done;
	if (mkdir("/var/run/qubes-tray-wpa", 0700) && errno != EEXIST) goto done;
	if (len < 0 || (size_t)len >= sizeof(config) || pipe(fds)) goto done;
	pid_t pid = fork();
	if (!pid) {
		if (dup2(fds[0], STDIN_FILENO) < 0) _exit(1);
		closefrom(3);
		alarm(12);
		execl("/usr/sbin/wpa_supplicant", "wpa_supplicant", "-B", "-i",
		    q->name, "-D", "bsd", "-P", pidfile, "-c", "/dev/fd/0", NULL);
		_exit(1);
	}
	close(fds[0]);
	ok = pid > 0 && !transfer(fds[1], config, len, 1);
	close(fds[1]);
	if (pid > 0)
		ok = wait_child(pid, &status) == pid && WIFEXITED(status) &&
		    !WEXITSTATUS(status) && ok;
done:
	explicit_bzero(config, sizeof(config));
	return ok;
}

/* Carrier can appear before the WPA handshake finishes. Keep the status
 * output private and require a complete state line before starting DHCP. */
enum wpa { WPA_UNKNOWN, WPA_COMPLETED, WPA_HANDSHAKE, WPA_SEARCHING };

static enum wpa
wpa_line(const char *line)
{
	if (strncmp(line, "wpa_state=", 10)) return WPA_UNKNOWN;
	line += 10;
	if (!strcmp(line, "COMPLETED\n")) return WPA_COMPLETED;
	if (!strcmp(line, "4WAY_HANDSHAKE\n") || !strcmp(line, "GROUP_HANDSHAKE\n"))
		return WPA_HANDSHAKE;
	if (!strcmp(line, "DISCONNECTED\n") || !strcmp(line, "SCANNING\n") ||
	    !strcmp(line, "AUTHENTICATING\n") || !strcmp(line, "ASSOCIATING\n") ||
	    !strcmp(line, "ASSOCIATED\n") || !strcmp(line, "INACTIVE\n"))
		return WPA_SEARCHING;
	return WPA_UNKNOWN;
}

/* A wrong passphrase shows as handshakes that fall back to searching. One
 * failed handshake can be noise; two in a row are reported as a refusal. */
struct authwatch { int in_handshake, failures; };
enum { AUTH_WAIT, AUTH_DONE, AUTH_REFUSED };

static int
auth_step(struct authwatch *w, enum wpa state)
{
	if (state == WPA_COMPLETED) return AUTH_DONE;
	if (state == WPA_HANDSHAKE) w->in_handshake = 1;
	else if (state == WPA_SEARCHING && w->in_handshake) {
		w->in_handshake = 0;
		if (++w->failures >= 2) return AUTH_REFUSED;
	}
	return AUTH_WAIT;
}

static enum wpa
wpa_status(const char *name)
{
	int fds[2], status;
	enum wpa state = WPA_UNKNOWN;
	if (pipe(fds)) return state;
	pid_t pid = fork();
	if (!pid) {
		if (dup2(fds[1], STDOUT_FILENO) < 0) _exit(1);
		closefrom(3);
		alarm(2);
		execl("/usr/sbin/wpa_cli", "wpa_cli", "-p", "/var/run/qubes-tray-wpa",
		    "-i", name, "status", NULL);
		_exit(1);
	}
	close(fds[1]);
	FILE *fp = fdopen(fds[0], "r");
	if (fp) {
		char line[512];
		while (fgets(line, sizeof(line), fp)) {
			enum wpa s = wpa_line(line);
			if (s != WPA_UNKNOWN) state = s;
		}
		explicit_bzero(line, sizeof(line));
		fclose(fp);
	} else close(fds[0]);
	if (!(pid > 0 && wait_child(pid, &status) == pid &&
	    WIFEXITED(status) && !WEXITSTATUS(status)))
		state = WPA_UNKNOWN;
	return state;
}

static int
configure_freebsd(struct request *q, int type)
{
	char *name = q->name;
	if (type == IFM_IEEE80211)
		run((char *[]){"/usr/sbin/service", "wpa_supplicant", "onestop", name, NULL}, NULL);
	run((char *[]){"/usr/sbin/service", "dhclient", "onestop", name, NULL}, NULL);
	if (q->op == DISCONNECT)
		return run((char *[]){"/sbin/ifconfig", name, "down", NULL}, NULL);
	if (q->op == JOIN) {
		/* The scan address is temporary. Send only the network name to
		 * the same per-network, per-boot address helper as saved profiles. */
		struct request identity = {0};
		strlcpy(identity.ssid, q->ssid, sizeof(identity.ssid));
		if (!run((char *[]){"/opt/qubes/bin/qubes-wifi-mac", "tray-join",
		    name, NULL}, &identity)) return 0;
		if (!supplicant(q)) return 0;
		explicit_bzero(q->pass, sizeof(q->pass));
		struct timespec start, now;
		struct authwatch watch = {0};
		int have_start = clock_gettime(CLOCK_MONOTONIC, &start) == 0, step;
		while ((step = auth_step(&watch, wpa_status(name))) != AUTH_DONE) {
			if (step == AUTH_REFUSED || !have_start ||
			    clock_gettime(CLOCK_MONOTONIC, &now) ||
			    now.tv_sec - start.tv_sec >= 25) {
				/* Stopping the supplicant also lowers the interface.
				 * Keep scanning available without auto-joining another AP. */
				if (run((char *[]){"/usr/sbin/service", "wpa_supplicant",
				    "onestop", name, NULL}, NULL))
					run((char *[]){"/sbin/ifconfig", name, "roaming",
					    "manual", "up", NULL}, NULL);
#ifdef AUTH_REJECTED
				if (step == AUTH_REFUSED) return AUTH_REJECTED;
#endif
				return AUTH_TIMEOUT;
			}
			usleep(500000);
		}
	} else if (!run((char *[]){"/sbin/ifconfig", name, "up", NULL}, NULL))
		return 0;
	run((char *[]){"/sbin/ifconfig", name, "inet6", "-ifdisabled", "accept_rtadv", NULL}, NULL);
	if (!run((char *[]){"/sbin/dhclient", "-b", name, NULL}, NULL))
		return 0;
	/* IPv6 autoconfiguration with temporary addresses, as qubes-uplink and
	 * OpenBSD's autoconf: a router solicitation now, detached so the reply
	 * to the tray is not held up while the address forms. */
	run((char *[]){"/usr/sbin/daemon", "-f", "/opt/qubes/bin/qubes-ipv6-privacy",
	    name, NULL}, NULL);
	return 1;
}
