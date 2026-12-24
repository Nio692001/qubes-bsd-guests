#!/bin/sh
# Offline unit tests for doas:6.4_1 verification in mkimg-tmplx-freebsd-rel.sh.
set -eu
ROOT=$(cd "$(dirname "$0")/../../../../.." && pwd)
MKIMG="$ROOT/freebsd-src-snapshot/build/image/mkimg-tmplx-freebsd-rel.sh"
T=$(mktemp -d)
trap 'rm -rf -- "${T:?}"' EXIT HUP INT TERM

pass=0; fail=0
check() {
	name=$1; shift
	if "$@"; then
		pass=$((pass + 1)); echo "PASS $name"
	else
		fail=$((fail + 1)); echo "FAIL $name"
	fi
}

# Dry-run advertises doas:6.4_1 and (audio and doas required)
test_dry_run() {
	out=$(sh "$MKIMG" --dry-run) || return 1
	printf '%s\n' "$out" | grep -Fq 'doas:6.4_1' &&
		printf '%s\n' "$out" | grep -Fq '(audio and doas required)'
}
check 'dry-run includes doas:6.4_1 and (audio and doas required)' test_dry_run

# Production script invokes verify_doas_install exactly once outside its definition
test_invoked() {
	cnt=$(awk '
		/^verify_doas_install\(\) \{/ { indep = 1; next }
		indep && /^\}/ { indep = 0; next }
		!indep && /^[[:space:]]*verify_doas_install([[:space:]]|$)/ { n++ }
		END { print n + 0 }
	' "$MKIMG")
	[ "$cnt" -eq 1 ]
}
check 'mkimg invokes verify_doas_install exactly once' test_invoked

# Extract verify_doas_install() from mkimg-tmplx-freebsd-rel.sh
sed -n '/^verify_doas_install() {/,/^}/p' "$MKIMG" > "$T/fn.sh"
[ -s "$T/fn.sh" ] || { echo "FAIL verify_doas_install not found" >&2; exit 1; }

cat > "$T/harness.sh" <<'SH'
set -eu
die() { echo "DIE: $*" >&2; exit 1; }
stat() {
	[ "${1:-}" = "-f" ] && [ "${2:-}" = "%Mp%Lp:%Su:%Sg" ] && [ "${3:-}" = "$M/usr/local/bin/doas" ] || return 2
	printf '%s\n' "${MOCK_STAT:-4755:root:wheel}"
}
pkg() {
	[ "${1:-}" = "-r" ] && [ "${2:-}" = "$M" ] && [ "${3:-}" = "check" ] && [ "${4:-}" = "-s" ] && [ "${5:-}" = "doas" ] || return 2
	[ "${MOCK_PKG_FAIL:-0}" = 0 ]
}
. "$FN"
verify_doas_install
SH

reset_fixture() {
	M="$T/m"
	rm -rf "$M"
	mkdir -p "$M/usr/local/bin" "$M/usr/local/etc"
	printf '#!/bin/sh\n' > "$M/usr/local/bin/doas"
	chmod 755 "$M/usr/local/bin/doas"
}

run_case() {
	want=$1; mock_stat=${2:-4755:root:wheel}; mock_pkg_fail=${3:-0}
	rc=0
	env M="$M" FN="$T/fn.sh" MOCK_STAT="$mock_stat" MOCK_PKG_FAIL="$mock_pkg_fail" \
		sh "$T/harness.sh" >/dev/null 2>&1 || rc=$?
	[ "$rc" -eq "$want" ]
}

# (a) valid regular executable 4755:root:wheel doas + no doas.conf + pkg check OK -> pass
reset_fixture
check 'valid doas 4755:root:wheel with no doas.conf passes' run_case 0

# (b) missing doas -> fail
reset_fixture
rm -f "$M/usr/local/bin/doas"
check 'missing doas fails' run_case 1

# (b2) directory at doas path -> fail
reset_fixture
rm -f "$M/usr/local/bin/doas"
mkdir "$M/usr/local/bin/doas"
check 'directory at doas path fails' run_case 1

# (c) symlinked doas -> fail
reset_fixture
rm -f "$M/usr/local/bin/doas"
printf '#!/bin/sh\n' > "$T/real-doas"
chmod 755 "$T/real-doas"
ln -s "$T/real-doas" "$M/usr/local/bin/doas"
check 'symlinked doas fails' run_case 1

# (d) non-executable doas -> fail
reset_fixture
chmod 644 "$M/usr/local/bin/doas"
check 'non-executable doas fails' run_case 1

# (e) non-setuid 755:root:wheel -> fail
reset_fixture
check 'non-setuid 755:root:wheel fails' run_case 1 755:root:wheel 0

# (f) wrong owner 4755:root:operator -> fail
reset_fixture
check 'wrong owner 4755:root:operator fails' run_case 1 4755:root:operator 0

# (g) regular /usr/local/etc/doas.conf present -> fail
reset_fixture
printf 'permit user as root\n' > "$M/usr/local/etc/doas.conf"
check 'regular /usr/local/etc/doas.conf fails' run_case 1

# (h) dangling symlink /usr/local/etc/doas.conf present -> fail
reset_fixture
ln -s "$T/nonexistent-doas.conf" "$M/usr/local/etc/doas.conf"
check 'dangling symlink /usr/local/etc/doas.conf fails' run_case 1

# (i) pkg check -s doas fails -> fail
reset_fixture
check 'pkg check -s doas failure fails' run_case 1 4755:root:wheel 1

# (j) symlinked parent directory /usr/local/bin -> fail
reset_fixture
rm -rf "$M/usr/local/bin"
mkdir -p "$T/real-bin"
printf '#!/bin/sh\n' > "$T/real-bin/doas"
chmod 755 "$T/real-bin/doas"
ln -s "$T/real-bin" "$M/usr/local/bin"
check 'symlinked /usr/local/bin fails' run_case 1

echo "TEST-MKIMG-FBSD-DOAS: $pass pass, $fail fail"
[ "$fail" -eq 0 ]
