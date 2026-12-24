# SPDX-License-Identifier: BSD-3-Clause
"""Static link, target, and symbol-definition sanity check for fuzz/.

Runs locally with Python 3 only (no C compiler required). Parses fuzz/Makefile,
verifies every listed ASan and TSan target has valid harness sources and include
paths, checks that every local #include resolves, confirms LLVMFuzzerTestOneInput
is defined by each driver, and verifies that project/mock functions called by
each driver are defined in its linked C files or headers/macros.
"""
import re
import tempfile
import unittest
from pathlib import Path

FUZZ = Path(__file__).resolve().parent
ROOT = FUZZ.parent

EXPECTED_TARGETS = [
    "fuzz_vmexec",
    "fuzz_usbpolicy_import",
    "fuzz_xnb_ring_obsd",
    "fuzz_qvhci_proto",
    "fuzz_sio_qubes_audio",
    "fuzz_qrexec_errno_gnttab",
    "fuzz_fstrim_obsd",
    "fuzz_gui_helpers",
    "fuzz_network_tray_control",
    "fuzz_net_arp_wifi_meminfo",
]
EXPECTED_TSAN_TARGETS = [
    "fuzz_xnb_ring_obsd",
    "fuzz_qvhci_proto",
]
EXPECTED_OPENBSD_REPLAY_TARGETS = [
    "fuzz_fstrim_obsd",
    "fuzz_net_arp_wifi_meminfo",
    "fuzz_usbpolicy_import",
    "fuzz_xnb_ring_obsd",
    "fuzz_qvhci_proto",
    "fuzz_sio_qubes_audio",
    "fuzz_qrexec_errno_gnttab",
    "fuzz_network_tray_control",
]

CHECKED_PREFIXES = (
    "vmexec_",
    "usbpolicy_",
    "xnb_",
    "fbsd_",
    "obsd_",
    "sio_qubes_",
    "_sio_",
    "_sndio_",
    "qa_",
    "libvchan_",
    "qdb_",
    "osdep_gnt",
    "errno_to_linux",
    "errno_from_linux",
    "fstrim_",
    "tray_",
    "nettray_",
    "prompt_",
    "gwarp_",
    "proxyarp_",
    "wifikey_",
    "meminfo_",
    "na_",
    "extracted_",
    "fuzz_",
)

DEFINE_RE = re.compile(r"^[ \t]*#[ \t]*define[ \t]+([A-Za-z_]\w*)", re.M)
RENAME_RE = re.compile(r"^[ \t]*#[ \t]*define[ \t]+([A-Za-z_]\w*)[ \t]+([A-Za-z_]\w*)[ \t]*$", re.M)
MACRO_FN_RE = re.compile(
    r"^[ \t]*#[ \t]*define[ \t]+(\w+)\(([^)]*)\)(.*(?:\\\n.*)*)", re.M
)
INCLUDE_LOCAL_RE = re.compile(r'^[ \t]*#[ \t]*include[ \t]+"([^"]+)"', re.M)
INCLUDE_ANGLE_MOCK_RE = re.compile(
    r'^[ \t]*#[ \t]*include[ \t]+<(libvchan\.h|qubesdb-client\.h|png\.h|gui-fatal\.h|openssl/evp\.h|X11/[A-Za-z0-9_./]+\.h)>',
    re.M,
)
CONTROL = {"if", "for", "while", "switch", "return", "sizeof", "_Static_assert"}


def strip_c(text):
    """Blank out comments and string/char literals while preserving line offsets."""
    out, i, n = [], 0, len(text)
    while i < n:
        c = text[i]
        if text.startswith("/*", i):
            j = text.find("*/", i + 2)
            j = n if j < 0 else j + 2
        elif text.startswith("//", i):
            j = text.find("\n", i)
            j = n if j < 0 else j
        elif c in "\"'":
            j = i + 1
            while j < n and text[j] != c:
                j += 2 if text[j] == "\\" else 1
            j += 1
        else:
            out.append(c)
            i += 1
            continue
        out.append(re.sub(r"[^\n]", " ", text[i:j]))
        i = j
    return "".join(out)


def is_checked_symbol(name):
    return any(name.startswith(p) for p in CHECKED_PREFIXES)


def scan_c(text):
    """Return (functions defined at file scope, checked symbols called in bodies)."""
    code = strip_c(text)
    code = re.sub(
        r"(?m)^[ \t]*#.*(?:\\\n.*)*",
        lambda m: re.sub(r"[^\n]", " ", m.group(0)),
        code,
    )
    depth = [0] * (len(code) + 1)
    d = 0
    for i, c in enumerate(code):
        depth[i] = d
        if c == "{":
            d += 1
        elif c == "}":
            d -= 1
    defined, called = set(), set()
    for m in re.finditer(r"\b([A-Za-z_]\w*)\s*\(", code):
        name = m.group(1)
        if depth[m.start()] > 0:
            if is_checked_symbol(name):
                called.add(name)
            continue
        if name in CONTROL:
            continue
        j, level = m.end(), 1
        while j < len(code) and level:
            level += {"(": 1, ")": -1}.get(code[j], 0)
            j += 1
        rest = code[j:].lstrip()
        if rest.startswith("{") or re.match(
            r"__attribute__\s*\(\(.*?\)\)\s*\{", rest, re.S
        ):
            defined.add(name)
    return defined, called


def parse_makefile():
    """Expand TARGETS, TSAN_TARGETS, and per-target H_/U_/I_/C_ variables."""
    text = (FUZZ / "Makefile").read_text(encoding="utf-8").replace("\\\n", " ")
    raw = dict(re.findall(r"^([A-Za-z0-9_]+)\s*:=[ \t]*(.*)$", text, re.M))

    def expand(value):
        for _ in range(5):
            value = re.sub(r"\$\((\w+)\)", lambda m: raw.get(m.group(1), ""), value)
        return value.split()

    targets = expand(raw["TARGETS"])
    tsan_targets = expand(raw["TSAN_TARGETS"])
    info = {}
    for t in targets:
        info[t] = {k: expand(raw.get(f"{k}_{t}", "")) for k in ("H", "U", "I", "C")}
    return targets, tsan_targets, info


def resolve_include(inc, cur_dir, inc_dirs):
    for base in [cur_dir] + inc_dirs:
        cand = (base / inc).resolve()
        if cand.is_file():
            return cand
    return None


def collect_units(initial_paths, inc_dirs):
    """Collect compiled C files and any .c/.h files they locally #include."""
    seen, todo = [], [Path(p).resolve() for p in initial_paths]
    unresolved = []
    while todo:
        path = todo.pop()
        if path in seen:
            continue
        seen.append(path)
        text = path.read_text(encoding="utf-8")
        for inc in INCLUDE_LOCAL_RE.findall(text):
            res = resolve_include(inc, path.parent, inc_dirs)
            if res is None:
                unresolved.append((path.name, inc))
            else:
                todo.append(res)
        for inc in INCLUDE_ANGLE_MOCK_RE.findall(text):
            res = resolve_include(inc, path.parent, inc_dirs)
            if res is None:
                unresolved.append((path.name, f"<{inc}>"))
            else:
                todo.append(res)
    return seen, unresolved


def dropped_by_macro(name, units, macros):
    """True if every call of name is an unused first arg of a function-like macro."""
    hits = 0
    for path in units:
        code = strip_c(path.read_text(encoding="utf-8"))
        for m in re.finditer(r"\b%s\s*\(" % re.escape(name), code):
            hits += 1
            outer = re.search(r"\b(\w+)\s*\(\s*$", code[: m.start()])
            if not outer or outer.group(1) not in macros:
                return False
            params, body = macros[outer.group(1)]
            if not params or re.search(r"\b%s\b" % re.escape(params[0]), body):
                return False
    return hits > 0


class FuzzLinkSanityTests(unittest.TestCase):
    def test_makefile_lists_expected_targets(self):
        targets, tsan_targets, info = parse_makefile()
        self.assertEqual(sorted(targets), sorted(EXPECTED_TARGETS))
        self.assertEqual(sorted(tsan_targets), sorted(EXPECTED_TSAN_TARGETS))
        for name in targets:
            self.assertTrue(info[name]["H"], f"{name} missing H_ harness")
            for rel in info[name]["H"] + info[name]["U"]:
                self.assertTrue((FUZZ / rel).is_file(), f"missing source {rel}")
            for flag in info[name]["I"]:
                if flag.startswith("-I"):
                    inc_dir = (FUZZ / flag[2:]).resolve()
                    self.assertTrue(inc_dir.is_dir(), f"missing include dir {inc_dir}")

    def test_tsan_runner_exports_entry_and_cov_hooks(self):
        runner = FUZZ / "common/tsan_runner.c"
        self.assertTrue(runner.is_file())
        defined, _ = scan_c(runner.read_text(encoding="utf-8"))
        for sym in (
            "main",
            "__sanitizer_cov_trace_pc_guard_init",
            "__sanitizer_cov_trace_pc_guard",
        ):
            self.assertIn(sym, defined, f"tsan_runner.c missing {sym}")

    def test_openbsd_replay_runner_and_script(self):
        runner = FUZZ / "common/replay_main.c"
        script = FUZZ / "replay-openbsd.sh"
        self.assertTrue(runner.is_file(), "missing common/replay_main.c")
        self.assertTrue(script.is_file(), "missing replay-openbsd.sh")
        defined, _ = scan_c(runner.read_text(encoding="utf-8"))
        self.assertIn("main", defined, "replay_main.c missing main")
        self.assertIn("LLVMFuzzerTestOneInput", runner.read_text(encoding="utf-8"))
        stext = script.read_text(encoding="utf-8")
        self.assertIn("MALLOC_OPTIONS=CFGUJ", stext)
        self.assertIn("-fstack-protector-strong", stext)
        for target in EXPECTED_OPENBSD_REPLAY_TARGETS:
            self.assertIn(f"run_target {target}", stext, f"replay-openbsd.sh missing {target}")

    def test_every_driver_resolves_includes_and_defines_called_symbols(self):
        targets, tsan_targets, info = parse_makefile()
        for name in targets:
            with self.subTest(target=name):
                v = info[name]
                inc_dirs = [(FUZZ / p[2:]).resolve() for p in v["I"] if p.startswith("-I")]
                init_srcs = [FUZZ / p for p in v["H"] + v["U"]]
                if name in tsan_targets:
                    init_srcs.append(FUZZ / "common/tsan_runner.c")
                units, unresolved = collect_units(init_srcs, inc_dirs)
                self.assertEqual(unresolved, [], f"{name} has unresolved local includes")

                defined, called, macros, renames = set(), set(), {}, []
                for path in units:
                    text = path.read_text(encoding="utf-8")
                    d, c = scan_c(text)
                    defined |= d
                    called |= c
                    defined |= set(DEFINE_RE.findall(text))
                    renames.extend(RENAME_RE.findall(text))
                    for m in MACRO_FN_RE.finditer(text):
                        macros[m.group(1)] = (
                            [a.strip() for a in m.group(2).split(",")],
                            m.group(3),
                        )
                for old_name, new_name in renames:
                    if old_name in defined:
                        defined.add(new_name)

                self.assertIn(
                    "LLVMFuzzerTestOneInput",
                    defined,
                    f"{name} does not define LLVMFuzzerTestOneInput",
                )
                # Weak optional hooks are allowed to be undefined.
                weak_optional = {"fuzz_register_seeds"}
                missing = {
                    f
                    for f in (called - defined - weak_optional)
                    if not dropped_by_macro(f, units, macros)
                }
                self.assertEqual(
                    sorted(missing),
                    [],
                    f"{name} calls undefined project/mock symbols: {sorted(missing)}",
                )

    def test_scanner_handles_comments_strings_and_macros(self):
        sample = """
        /* xnb_not_called(x) */
        static int xnb_a(int x, int y)
        {
            if (xnb_b(x) && f("xnb_c(")) return xnb_d(y);
            return 0;
        }
        int xnb_decl_only(void);
        #define xnb_mac(z) xnb_target(z)
        """
        defined, called = scan_c(sample)
        self.assertEqual(defined, {"xnb_a"})
        self.assertEqual(called, {"xnb_b", "xnb_d"})
        self.assertIn("xnb_mac", DEFINE_RE.findall(sample))

    def test_dropped_macro_argument_needs_no_definition(self):
        with tempfile.TemporaryDirectory() as tmp:
            unit = Path(tmp) / "u.c"
            unit.write_text(
                "void f(void) { drop1(xnb_unused(), 1); keep1(xnb_used(), 2); }\n",
                encoding="utf-8",
            )
            hdr = "#define drop1(a, b) g(b)\n#define keep1(a, b) g(a, b)\n"
            macros = {
                m.group(1): ([a.strip() for a in m.group(2).split(",")], m.group(3))
                for m in MACRO_FN_RE.finditer(hdr)
            }
            self.assertTrue(dropped_by_macro("xnb_unused", [unit], macros))
            self.assertFalse(dropped_by_macro("xnb_used", [unit], macros))


if __name__ == "__main__":
    unittest.main()
