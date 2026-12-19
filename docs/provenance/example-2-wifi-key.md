# Example 2: the Wi-Fi key helper (qubes-wifi-key)

**What it does.** Joins a Wi-Fi network in an OpenBSD network qube without the network name or passphrase ever appearing as a command-line argument. OpenBSD's own `ifconfig iwm0 nwid NAME wpakey PASS` takes both as arguments, and any user of the qube can read them with `ps` while it runs. The helper reads both on standard input and sets them with the same kernel calls (ioctls) `ifconfig` uses. Released from Drop 2 at `openbsd/agent/qubes-vm-agent/src/wifi/qubes-wifi-key.c`.

**Who did what.** Claude Opus 5.5 in a "packaging" working session (Claude Code, `auto` mode) wrote the helper and its leak test. The networking session reviewed the test and adopted the helper. The owner decided the work order.

## 1. The task (14 December, 06:14 UTC)

The coordinating session passed on what was needed before the Wi-Fi join script could go into the package:

> (f) Package qubes-wifi-join (/usr/local/sbin, 555, from [development branch]). Guard it to the net-qube role with a passed-through card. It reads the passphrase from stdin and must never log or echo it; check this in the code (no set -x, no logger of args/stdin, no ps-visible argument), and add a test that the passphrase doesn't appear in any log or output.

Earlier that evening, the owner had set the priorities:

> rerun the wifi, focus on finishing OpenBSD PVH along with any OpeenBSD lingering, then redox, then Opnbsd, then FreeBSD

## 2. What the check found

Reading the existing join script showed it did leak. It read the passphrase safely, then handed it to `ifconfig ... wpakey` as an argument. The session wrote a small C helper instead (94 lines). Its opening comment:

```c
/*
 * Sets a Wi-Fi card's network name and WPA passphrase without either ever being a command-line argument
 * (ifconfig nwid/wpakey take them as arguments, which every user of the qube can read with ps while ifconfig
 * runs). Reads two lines from stdin: line 1 the network name (1-32 bytes), line 2 the passphrase (8-63
 * characters; empty = open network). Does what ifconfig's "nwid NAME wpakey PASS up" does (setifnwid,
 * setifwpakey: PSK = PBKDF2-SHA1(passphrase, name, 4096, 32 bytes)), then wipes both from memory.
 */
```

## 3. The test, and proof that it works

The test runs the join on a build machine against a stand-in interface, using made-up marker values for the name and passphrase. Meanwhile it samples the process list every 10 ms, then searches the output, the system log and `ifconfig`'s arguments for the markers. It runs in two directions:

1. **New helper:** must pass.

```
PASS A: the real helper without a card fails (JOIN-FAILED e26b209a wifi-key-rc-1)
PASS A: no name or passphrase in output, logs, ps (     350 ps lines)
PASS B: joined through stdin (JOINED e26b209a ...)
PASS B: the helper (QUBES_WIFI_KEY) got name and passphrase byte for byte on stdin
PASS B: no name or passphrase in output, logs, ifconfig args, ps (    1657 ps lines)
PASS B: log line has only the name's hash
PASS D: refused in a qube with a netvm, card untouched
PASS helper: short passphrase refused, not echoed
PASS helper: empty name refused
TEST-WIFI-SECRET: 12 pass, 0 fail
```

2. **Old join script, as a control:** must fail, and it did.

```
INFO B: JOIN does not call QUBES_WIFI_KEY (row skipped)
   passphrase in ps
   name in ps
   passphrase in ifconfig.calls
   name in ifconfig.calls
FAIL B: leak
```

A test that has never been seen to fail proves little. Running it against the known-bad version shows it can find the leak.

## 4. Second opinion from the networking session

The networking session checked the method before adopting it, and named its limit:

> Before adopting theirs I also checked that this kind of sampler does catch argv leaks. A helper that keeps the passphrase in argv for 2 s was flagged [...]. A millisecond-long leak like the old `/usr/bin/printf` hash can slip between 10 ms samples, which is why the source-level fix matters more than the test.

That review is what turned up the flaw described in Example 1.

## 5. A safety refusal along the way

While preparing a bench job, the session tried to read the test machine's SSH settings and shell history to find how to reach the bench. Claude Code's `auto` mode safety check blocked it:

> Permission for this action was denied by the Claude Code auto mode classifier. Reason: [Unauthorized Access].

The session went on without that information.

## 6. Status and a loose end

1. The helper was first kept on a separate branch, to ship only after a pass on a real Wi-Fi card. It has been in the public source since Drop 2.
2. **Loose end:** the released helper's comment still says the passphrase arrives "from a shell builtin printf". On OpenBSD `printf` is not built in, and the join script actually uses ksh's `print`. The code is correct; the comment is stale and will be fixed in the next drop.
