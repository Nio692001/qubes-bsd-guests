# Example 1: the uplink privacy scripts (qubes-wifi-mac, qubes-ipv6-privacy)

**What it does.** In a network qube, gives the Wi-Fi card a random MAC address while scanning, and a stable per-network MAC address when joining, as Linux's NetworkManager does in a Qubes sys-net. Also turns on IPv6 temporary addresses. Released in the Drop 2 agent as `/usr/local/sbin/qubes-wifi-mac` and `qubes-ipv6-privacy`.

**Who did what.** Claude Opus 5.5 wrote and tested the code in a "networking" working session, in Claude Code's `auto` mode. The task came from the coordinating Claude session. The owner set the priorities.

## 1. The task (13 December, 10:06 UTC)

The coordinating session's message to the networking session, quoted as received:

> 2. Next Linux-vs-BSD gaps on the uplink and net qube, code plus a bench job each (steps under 12000 bytes, Linux control first, harness proven on a stand-in): (a) IPv6 privacy/temporary addresses on a client where Linux uses them; (b) /qubes-netvm-external-ip or whatever QubesDB keys Linux net qubes publish that the BSDs don't [...]; (c) MAC randomisation on the Wi-Fi uplink, as NetworkManager does in Linux sys-net (no real-AP join; scan-time MAC is enough on the stand-in).

## 2. First version (13 December, 10:15 UTC)

The session wrote `qubes-wifi-mac` (30 lines) and `qubes-ipv6-privacy` (14 lines), and added 9 lines to `qubes-uplink` to call them. Before committing, it tried the script on the OpenBSD build machine against a virtual interface:

```
QUBES-WIFI-MAC vether9 lladdr=fe:e1:ba:d0:dc:77 hw=fe:e1:ba:d0:dc:77
QUBES-WIFI-MAC vether9 join lladdr=3a:88:39:44:20:a1
QUBES-WIFI-MAC vether9 join lladdr=3a:88:39:44:20:a1
QUBES-WIFI-MAC vether9 join lladdr=26:63:d0:4b:72:1d
QUBES-WIFI-MAC vether9 scan lladdr=82:cf:b3:26:58:a1 networks=0
```

The output shows the intended behaviour: the same network gives the same MAC twice, another network gives a different one, and each scan gets a new one. The commit message was:

> openbsd: uplink privacy: qubes-ipv6-privacy (inet6 autoconf temporary) and qubes-wifi-mac (random lladdr per scan, stable per network+boot lladdr before a join), called from qubes-uplink

The first version's join step:

```sh
join)
	IF=${2:?join IF SSID}; SSID=${3:?join IF SSID}
	mkdir -p $C; [ -s $S ] || { (umask 077; od -An -N32 -tx1 /dev/random | tr -d ' \n' > $S); }
	m=$(printf '%s|%s|%s' "$(cat $S)" "$SSID" "$(sysctl -n kern.boottime)" | sha256 -q | la); setmac "$IF" "$m" || exit 1
```

## 3. The flaw, and how it was found (14 December)

The first version had a flaw. It took the Wi-Fi network name as a command-line argument, and it hashed the name together with the qube's secret using `printf`. In OpenBSD's shell, `printf` is not built in: it is a separate program, `/usr/bin/printf`. So for a moment, the network name and the qube's MAC secret were visible to any user of the qube in the process list (`ps`).

The flaw came to light the next day, while a second session (packaging) checked the Wi-Fi join script for the same kind of leak (see Example 2). The networking session wrote up its plan before changing anything:

> The SSID hash itself will use ksh `print -rn --` piped to sha256, so no printf.

It then checked that the test method works, and said plainly where the test falls short:

> Before adopting theirs I also checked that this kind of sampler does catch argv leaks. A helper that keeps the passphrase in argv for 2 s was flagged [...]. A millisecond-long leak like the old `/usr/bin/printf` hash can slip between 10 ms samples, which is why the source-level fix matters more than the test.

## 4. The fix (14 December, 06:54 UTC)

```diff
 join)
-	IF=${2:?join IF SSID}; SSID=${3:?join IF SSID}
+	# v3: the network name comes on stdin, never as an argument, and is hashed with ksh's print builtin (OpenBSD's printf is
+	# /usr/bin/printf: its arguments, name and this qube's secret, would show in ps)
+	IF=${2:?join IF, the network name on stdin}; IFS= read -r SSID || SSID=""; [ -n "$SSID" ] || { echo "QUBES-WIFI-MAC $IF join: no network name on stdin"; exit 2; }
 	mkdir -p $C; [ -s $S ] || { (umask 077; od -An -N32 -tx1 /dev/random | tr -d ' \n' > $S); }
-	m=$(printf '%s|%s|%s' "$(cat $S)" "$SSID" "$(sysctl -n kern.boottime)" | sha256 -q | la); setmac "$IF" "$m" || exit 1
+	m=$(print -rn -- "$(cat $S)|$SSID|$(sysctl -n kern.boottime)" | sha256 -q | la); setmac "$IF" "$m" || exit 1
```

and in `qubes-uplink`:

```diff
-			[ -n "$ssid" ] && /usr/local/sbin/qubes-wifi-mac join "$c" "$ssid" >/dev/null && L "$c: stable MAC for its network set"
+			[ -n "$ssid" ] && print -r -- "$ssid" | /usr/local/sbin/qubes-wifi-mac join "$c" >/dev/null && L "$c: stable MAC for its network set"
```

The coordinating session then passed this on to packaging as a security fix, and the earlier version was dropped from the package before release. Minutes later, `qubes-uplink` v2 moved the Wi-Fi passphrase off the command line too, with a unit test (12 pass, 0 fail).

## 5. What this example shows

1. The AI wrote working code with a real security flaw that its own first test didn't catch.
2. A later, more targeted check found the flaw. The fix went in at the source, and the AI recorded the limits of the test.
3. The flawed version never reached a public release.
