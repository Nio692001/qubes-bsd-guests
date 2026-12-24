#!/bin/sh
# Login banners corrupt the stdout of qrexec services. Keep the package-owned
# skeleton intact and direct both account creation tools to a quiet copy.
# Exit 0 on success, 20 on unsupported fortune constructs (destination unchanged),
# and 1 on all other failures.
set -eu
fail_code() { rc=$1; shift; echo "QUIET-LOGIN FAIL $*" >&2; exit "$rc"; }
fail() { fail_code 1 "$@"; }
[ "$#" -eq 1 ] || fail "usage: quiet-login.sh ROOT"
R=$1
[ -n "$R" ] || fail "unsafe root $R"
while :; do
	case "$R" in
	/|.|*[!/])
		case "$R" in
		*/.) R=${R%/.}; [ -n "$R" ] || R=/ ;;
		*) break ;;
		esac
		;;
	*/) R=${R%/} ;;
	*) break ;;
	esac
done
[ -n "$R" ] && [ ! -L "$R" ] && [ -d "$R" ] || fail "unsafe root $R"
base=${R%/}
stock=$base/usr/share/skel
skel=/usr/local/share/qubes/skel
local_skel=$base$skel
n=0
tmp=
trap '[ -z "$tmp" ] || rm -f "$tmp"' EXIT
trap 'exit 1' HUP INT TERM

# Check existing paths, including dangling links, before restoring any backups.
check_file() {
	[ ! -L "$1" ] && { [ ! -e "$1" ] || [ -f "$1" ]; } || fail "unsafe file $1"
}
mode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }
nlink() { stat -c %h "$1" 2>/dev/null || stat -f %l "$1"; }
for dir in usr usr/share usr/share/skel usr/local usr/local/share usr/local/share/qubes \
    usr/local/share/qubes/skel etc rw rw/home usr/home root; do
	[ ! -L "$base/$dir" ] && { [ ! -e "$base/$dir" ] || [ -d "$base/$dir" ]; } || fail "unsafe directory $dir"
done
[ -d "$stock" ] || fail "missing $stock"
check_file "$base/etc/pw.conf"
check_file "$base/etc/adduser.conf"
for name in dot.profile dot.login; do
	check_file "$stock/$name.pre-gui10b"
	check_file "$local_skel/$name"
done
for src in "$stock"/dot.*; do
	case "$src" in *.pre-*) continue ;; esac
	check_file "$src"
	check_file "$local_skel/${src##*/}"
done

# Some images link /home to /usr/home. Visit the latter directly so an
# absolute link can never take us outside the mounted image.
set -- "$base/root"
if [ -L "$base/home" ]; then
	case $(readlink "$base/home") in usr/home|/usr/home) ;; *) fail "unsafe home link" ;; esac
else
	set -- "$@" "$base"/home/*
fi
set -- "$@" "$base"/rw/home/* "$base"/usr/home/*
for home do
	[ ! -L "$home" ] || fail "linked home $home"
	check_file "$home/.profile"
	check_file "$home/.login"
done

# Pre-validate all backups before touching either stock skeleton file.
for name in dot.profile dot.login; do
	if [ -e "$stock/$name" ]; then
		[ "$(nlink "$stock/$name")" = 1 ] || fail "hardlinked stock $stock/$name"
	fi
	backup=$stock/$name.pre-gui10b
	[ -e "$backup" ] || continue
	[ -s "$backup" ] || fail "empty backup $backup"
	[ "$(nlink "$backup")" = 1 ] || fail "hardlinked backup $backup"
	[ -r "$backup" ] || fail "unreadable backup $backup"
	case "$name" in
	dot.profile) sh -n "$backup" >/dev/null 2>&1 || fail "syntax $backup" ;;
	esac
done

# Rewrite only unambiguous single-statement fortune login-banner constructs,
# preserve provably harmless non-invocations, and fail closed (exit 20) on any
# unsupported or ambiguously quoted construct without modifying the destination file.
# Return 0 when rewritten, 10 when unchanged, and 20 when unsupported.
quiet_login() {
	source_name=${1%.pre-gui10b}
	awk -v shell="${source_name##*.}" '
	    function has_fortune(s) {
	        return (s ~ /(^|[^A-Za-z0-9_])fortune([^A-Za-z0-9_]|$)/)
	    }
	    function strip_quotes_all(s,   t) {
	        t = s
	        gsub(sq, "", t)
	        gsub(dq, "", t)
	        gsub(/\\/, "", t)
	        return t
	    }
	    function has_fortune_any(s) {
	        return (has_fortune(s) || has_fortune(strip_quotes_all(s)))
	    }
	    function opaque_unsafe(s) {
	        return (has_fortune_any(s) || s ~ ("\\$[{A-Za-z_(0-9@*#?$!" sq "-]") || index(s, "`") > 0)
	    }
	    function push_mode(m, is_cmd, dcmd) {
	        mode[++sp] = m
	        ap[sp] = 0
	        sub_is_cmd[sp] = (is_cmd ? 1 : 0)
	        csh_expr[sp] = 0
	        dq_cmd[sp] = (dcmd ? 1 : 0)
	        st_cpos[sp] = cpos
	        st_wmode[sp] = wmode
	        st_cstate[sp] = cstate
	        st_pfx[sp] = prefix_cmd
	        st_redir[sp] = redir_next
	        st_fst[sp] = for_st
	        st_csp[sp] = case_sp
	        st_wtext[sp] = wtext
	        st_wstrip[sp] = wstrip
	        st_wquoted[sp] = wquoted
	        st_rw[sp] = rword_ok
	        st_ac[sp] = after_compound
	        st_cc[sp] = csh_cond
	    }
	    function pop_mode(   m) {
	        m = mode[sp]
	        cpos = st_cpos[sp]
	        wmode = st_wmode[sp]
	        cstate = st_cstate[sp]
	        prefix_cmd = st_pfx[sp]
	        redir_next = st_redir[sp]
	        for_st = st_fst[sp]
	        wtext = st_wtext[sp]
	        rword_ok = st_rw[sp]
	        after_compound = st_ac[sp]
	        csh_cond = st_cc[sp]
	        wquoted = (m == "sub" ? st_wquoted[sp] : (st_wquoted[sp] || wquoted))
	        if (m == "sub") {
	            wstrip = st_wstrip[sp]
	            case_sp = st_csp[sp]
	        }
	        sp--
	    }
	    function start_word() {
	        if (wmode != 0)
	            return
	        if (redir_next) {
	            wmode = 4
	            redir_next = 0
	        } else if (prefix_cmd == 3) {
	            wmode = 2
	        } else if (cpos) {
	            wmode = 1
	        } else {
	            wmode = 2
	        }
	        wtext = ""
	        wstrip = ""
	        wquoted = 0
	    }
	    function finish_word(is_login, top,   aval) {
	        if (wmode == 0)
	            return
	        if (wmode == 1) {
	            for_st = 0
	            after_compound = 0
	            csh_cond = 0
	            if (prefix_cmd == 4) {
	                if (index(wstrip, "$") > 0 || index(wstrip, "`") > 0 || index(wstrip, bs) > 0 ||
	                    has_fortune_any(wstrip) || strip_quotes_all(wstrip) ~ /(^|[^A-Za-z0-9_])alias([^A-Za-z0-9_]|$)/) {
	                    failed = 20
	                    exit 20
	                }
	                prefix_cmd = 4
	                cpos = 1
	                rword_ok = 0
	            } else if (prefix_cmd == 5) {
	                if (is_login) {
	                    if (wstrip ~ /^[A-Za-z_][A-Za-z0-9_]*$/) {
	                        prefix_cmd = 7
	                        cpos = 1
	                        rword_ok = 0
	                    } else {
	                        failed = 20
	                        exit 20
	                    }
	                } else if (wstrip == "--" || wstrip == "-p" || wstrip ~ /^[A-Za-z_][A-Za-z0-9_]*$/) {
	                    prefix_cmd = 5
	                    cpos = 1
	                    rword_ok = 0
	                } else if (wstrip ~ /^[A-Za-z_][A-Za-z0-9_]*=[A-Za-z0-9._\/+-]+([[:space:]]+[A-Za-z0-9._\/%:+-]+)*$/) {
	                    aval = wstrip
	                    sub(/^[^=]*=/, "", aval)
	                    sub(/[[:space:]].*$/, "", aval)
	                    if (has_fortune_any(wstrip) || aval ~ /^(eval|exec|command|builtin|trap|alias|for|case|if|then|elif|else|while|until|do|!|\{|fortune)$/) {
	                        failed = 20
	                        exit 20
	                    }
	                    prefix_cmd = 5
	                    cpos = 1
	                    rword_ok = 0
	                } else {
	                    failed = 20
	                    exit 20
	                }
	            } else if (prefix_cmd == 7) {
	                if (!is_login || wstrip !~ /^[A-Za-z0-9._\/+-]+([[:space:]]+[A-Za-z0-9._\/%:+-]+)*$/) {
	                    failed = 20
	                    exit 20
	                }
	                aval = wstrip
	                sub(/[[:space:]].*$/, "", aval)
	                if (has_fortune_any(wstrip) || aval ~ /^(eval|exec|command|builtin|trap|alias|for|case|if|then|elif|else|while|until|do|!|\{|fortune)$/) {
	                    failed = 20
	                    exit 20
	                }
	                prefix_cmd = 7
	                cpos = 1
	                rword_ok = 0
	            } else if (prefix_cmd == 1) {
	                if (wstrip == "--") {
	                    prefix_cmd = 6
	                    cpos = 1
	                    rword_ok = 0
	                } else if (wstrip ~ /^-[A-Za-z]*[vV][A-Za-z]*$/) {
	                    prefix_cmd = 0
	                    cpos = 0
	                    rword_ok = 0
	                } else if (wstrip ~ /^-[A-Za-z]+$/) {
	                    prefix_cmd = 1
	                    cpos = 1
	                    rword_ok = 0
	                } else if (wstrip == "command" || wstrip == "builtin") {
	                    prefix_cmd = 1
	                    cpos = 1
	                    rword_ok = 0
	                } else if (wstrip == "exec") {
	                    prefix_cmd = 2
	                    cpos = 1
	                    rword_ok = 0
	                } else if (wstrip == "eval" || wstrip == "trap") {
	                    prefix_cmd = 4
	                    cpos = 1
	                    rword_ok = 0
	                } else if (wstrip == "alias") {
	                    prefix_cmd = 5
	                    cpos = 1
	                    rword_ok = 0
	                } else {
	                    prefix_cmd = 0
	                    cpos = 0
	                    rword_ok = 0
	                }
	            } else if (prefix_cmd == 2) {
	                if (wstrip == "--") {
	                    prefix_cmd = 6
	                    cpos = 1
	                    rword_ok = 0
	                } else if (wstrip == "-a") {
	                    prefix_cmd = 3
	                    cpos = 1
	                    rword_ok = 0
	                } else if (wstrip ~ /^-[A-Za-z]+$/) {
	                    prefix_cmd = 2
	                    cpos = 1
	                    rword_ok = 0
	                } else if (wstrip == "command" || wstrip == "builtin") {
	                    prefix_cmd = 1
	                    cpos = 1
	                    rword_ok = 0
	                } else if (wstrip == "exec") {
	                    prefix_cmd = 2
	                    cpos = 1
	                    rword_ok = 0
	                } else if (wstrip == "eval" || wstrip == "trap") {
	                    prefix_cmd = 4
	                    cpos = 1
	                    rword_ok = 0
	                } else if (wstrip == "alias") {
	                    prefix_cmd = 5
	                    cpos = 1
	                    rword_ok = 0
	                } else {
	                    prefix_cmd = 0
	                    cpos = 0
	                    rword_ok = 0
	                }
	            } else if (prefix_cmd == 6) {
	                if (wstrip == "command" || wstrip == "builtin") {
	                    prefix_cmd = 1
	                    cpos = 1
	                    rword_ok = 0
	                } else if (wstrip == "exec") {
	                    prefix_cmd = 2
	                    cpos = 1
	                    rword_ok = 0
	                } else if (wstrip == "eval" || wstrip == "trap") {
	                    prefix_cmd = 4
	                    cpos = 1
	                    rword_ok = 0
	                } else if (wstrip == "alias") {
	                    prefix_cmd = 5
	                    cpos = 1
	                    rword_ok = 0
	                } else {
	                    prefix_cmd = 0
	                    cpos = 0
	                    rword_ok = 0
	                }
	            } else {
	                if (wstrip == "command" || wstrip == "builtin") {
	                    prefix_cmd = 1
	                    cpos = 1
	                    rword_ok = 0
	                } else if (wstrip == "exec") {
	                    prefix_cmd = 2
	                    cpos = 1
	                    rword_ok = 0
	                } else if (wstrip == "eval" || wstrip == "trap") {
	                    prefix_cmd = 4
	                    cpos = 1
	                    rword_ok = 0
	                } else if (wstrip == "alias") {
	                    prefix_cmd = 5
	                    cpos = 1
	                    rword_ok = 0
	                } else if (!is_login && rword_ok && !wquoted && wtext == "for") {
	                    for_st = 1
	                    cpos = 0
	                    rword_ok = 0
	                } else if (!is_login && rword_ok && !wquoted && wtext == "case") {
	                    if (top == "sub")
	                        sticky_opaque = 1
	                    case_st[++case_sp] = 1
	                    cstate = 1
	                    cpos = 0
	                    rword_ok = 0
	                } else if (!is_login && rword_ok && !wquoted && wtext == "esac") {
	                    if (case_sp > 0)
	                        case_sp--
	                    cstate = (case_sp > 0 ? case_st[case_sp] : 0)
	                    cpos = (cstate == 0 ? 1 : 0)
	                    rword_ok = 1
	                    after_compound = 1
	                } else if (!is_login && rword_ok && !wquoted && wtext ~ /^(\}|fi|done)$/) {
	                    cpos = 1
	                    rword_ok = 1
	                    after_compound = 1
	                } else if (!is_login && rword_ok && !wquoted && wtext ~ /^(if|then|elif|else|while|until|do|!|\{)$/) {
	                    cpos = 1
	                    rword_ok = 1
	                } else if (is_login && rword_ok && !wquoted && wtext ~ /^(if|then|else|while)$/) {
	                    cpos = 1
	                    rword_ok = 1
	                    if (wtext == "if" || wtext == "while")
	                        csh_cond = 1
	                } else {
	                    cpos = 0
	                    rword_ok = 0
	                }
	            }
	        } else if (wmode == 2) {
	            after_compound = 0
	            csh_cond = 0
	            if (prefix_cmd == 3) {
	                prefix_cmd = 2
	                cpos = 1
	                rword_ok = 0
	                for_st = 0
	            } else if (for_st == 1) {
	                for_st = 2
	                cpos = 0
	            } else if (for_st == 2) {
	                for_st = 0
	                if (!wquoted && wtext == "do") {
	                    cpos = 1
	                    rword_ok = 1
	                }
	            } else if (cstate == 1) {
	                case_st[case_sp] = 11
	                cstate = 11
	                cpos = 0
	            } else if (cstate == 11 && !wquoted && wtext == "in") {
	                case_st[case_sp] = 2
	                cstate = 2
	                cpos = 0
	            } else if (cstate == 2) {
	                if (!wquoted && wtext == "esac") {
	                    if (case_sp > 0)
	                        case_sp--
	                    cstate = (case_sp > 0 ? case_st[case_sp] : 0)
	                    cpos = (cstate == 0 ? 1 : 0)
	                    rword_ok = 1
	                    after_compound = 1
	                } else {
	                    if (case_sp > 0)
	                        case_st[case_sp] = 21
	                    cstate = 21
	                    cpos = 0
	                }
	            } else if (cstate == 21) {
	                cpos = 0
	            }
	        } else if (wmode == 3) {
	            rword_ok = 0
	            after_compound = 0
	            csh_cond = 0
	        } else if (wmode == 4) {
	            if (!after_compound)
	                rword_ok = 0
	            csh_cond = 0
	        }
	        wmode = 0
	        wtext = ""
	        wstrip = ""
	        wquoted = 0
	    }
	    function brace_in_dq(   k) {
	        for (k = sp; k >= 1 && mode[k] == "brace"; k--)
	            ;
	        return (k >= 1 && mode[k] == "dq")
	    }
	    function opaque_suffix_has_fortune(arr, cnt, strip_last,   start, k, seg, s) {
	        for (start = 1; start <= cnt; start++) {
	            s = ""
	            for (k = start; k <= cnt; k++) {
	                seg = arr[k]
	                if (k < cnt || strip_last)
	                    seg = substr(seg, 1, length(seg) - 1)
	                s = s seg
	            }
	            if (opaque_unsafe(s))
	                return 1
	        }
	        return 0
	    }
	    function scan_state(s, is_login,   len, i, c, aws, top, op2, was_cmdsub, cmdw, nc, outer_cpos, outer_rw, outer_ac, inner_cpos, inner_rw, inner_expr) {
	        len = length(s)
	        code = s
	        comment = ""
	        ended_cont = 0
	        last_op = 0
	        aws = 1
	        if (sp == 0) {
	            cstate = (case_sp > 0 ? case_st[case_sp] : 0)
	            cpos = (cstate == 0 ? 1 : 0)
	            rword_ok = (cstate == 0 ? 1 : 0)
	        } else {
	            cpos = (is_login && mode[sp] == "sub" && csh_expr[sp] ? 0 : 1)
	            cstate = 0
	            rword_ok = (is_login && mode[sp] == "sub" && csh_expr[sp] ? 0 : 1)
	        }
	        after_compound = 0
	        csh_cond = 0
	        wmode = 0
	        prefix_cmd = 0
	        redir_next = 0
	        for_st = 0
	        wtext = ""
	        wstrip = ""
	        wquoted = 0
	        i = 1
	        while (i <= len) {
	            c = substr(s, i, 1)
	            top = (sp > 0 ? mode[sp] : "")
	            if (top == "arith") {
	                if (c == bs) {
	                    if (i == len) {
	                        ended_cont = 1
	                        i++
	                        continue
	                    }
	                    i += 2
	                } else if (substr(s, i, 3) == "$((") {
	                    push_mode("arith", 0, 0)
	                    i += 3
	                } else if (!is_login && substr(s, i, 2) == "${") {
	                    push_mode("brace", 0, 0)
	                    i += 2
	                } else if (substr(s, i, 2) == "))") {
	                    if (ap[sp] > 0) {
	                        ap[sp]--
	                        i++
	                    } else {
	                        pop_mode()
	                        i += 2
	                    }
	                } else if (c == "(") {
	                    ap[sp]++
	                    i++
	                } else if (c == ")") {
	                    if (ap[sp] > 0)
	                        ap[sp]--
	                    i++
	                } else if (!is_login && substr(s, i, 2) == "$" sq) {
	                    failed = 20
	                    exit 20
	                } else if (c == sq) {
	                    push_mode("sq", 0, 0)
	                    i++
	                } else if (c == dq) {
	                    push_mode("dq", 0, 0)
	                    i++
	                } else if (substr(s, i, 2) == "$(") {
	                    push_mode("sub", 1, 0)
	                    cpos = 1
	                    rword_ok = 1
	                    after_compound = 0
	                    csh_cond = 0
	                    wmode = 0
	                    cstate = 0
	                    prefix_cmd = 0
	                    redir_next = 0
	                    for_st = 0
	                    wtext = ""
	                    wstrip = ""
	                    wquoted = 0
	                    i += 2
	                    aws = 1
	                    last_op = 0
	                    continue
	                } else if (c == "`") {
	                    push_mode("bt", 0, 0)
	                    i++
	                } else {
	                    i++
	                }
	                aws = 0
	                last_op = 0
	                continue
	            }
	            if (top == "sq") {
	                if (c == sq)
	                    pop_mode()
	                else
	                    wstrip = wstrip c
	                i++
	                aws = 0
	                last_op = 0
	                continue
	            }
	            if (top == "dq") {
	                if (c == bs && i == len) {
	                    ended_cont = 1
	                    i++
	                    continue
	                } else if (dq_cmd[sp] && ((c == "$" && substr(s, i + 1, 1) ~ /[{A-Za-z_(0-9@*#?$!-]/) || c == "`")) {
	                    failed = 20
	                    exit 20
	                } else if (!is_login && substr(s, i, 3) == "$((") {
	                    push_mode("arith", 0, 0)
	                    i += 3
	                } else if (!is_login && substr(s, i, 2) == "$(") {
	                    push_mode("sub", 1, 0)
	                    cpos = 1
	                    rword_ok = 1
	                    after_compound = 0
	                    csh_cond = 0
	                    wmode = 0
	                    cstate = 0
	                    prefix_cmd = 0
	                    redir_next = 0
	                    for_st = 0
	                    wtext = ""
	                    wstrip = ""
	                    wquoted = 0
	                    i += 2
	                    aws = 1
	                    last_op = 0
	                    continue
	                } else if (!is_login && substr(s, i, 2) == "${") {
	                    push_mode("brace", 0, 0)
	                    i += 2
	                } else if (c == "`") {
	                    push_mode("bt", 0, 0)
	                    i++
	                } else if (!is_login && c == bs) {
	                    nc = substr(s, i + 1, 1)
	                    if (nc == "$" || nc == "`" || nc == dq || nc == bs)
	                        wstrip = wstrip nc
	                    else
	                        wstrip = wstrip bs nc
	                    i += 2
	                } else if (c == dq) {
	                    pop_mode()
	                    i++
	                } else {
	                    wstrip = wstrip c
	                    i++
	                }
	                aws = 0
	                last_op = 0
	                continue
	            }
	            if (top == "bt") {
	                if (c == "$" || (c == bs && i < len)) {
	                    failed = 20
	                    exit 20
	                }
	                if (c == bs) {
	                    ended_cont = 1
	                    i++
	                    continue
	                } else if (c == "`") {
	                    pop_mode()
	                    i++
	                } else if (substr(s, i, 2) == "<<") {
	                    sticky_opaque = 1
	                    i += 2
	                } else {
	                    i++
	                }
	                aws = 0
	                last_op = 0
	                continue
	            }
	            if (top == "brace") {
	                if (c == bs) {
	                    if (i == len) {
	                        ended_cont = 1
	                        i++
	                        continue
	                    }
	                    i += 2
	                } else if (c == "}") {
	                    pop_mode()
	                    i++
	                } else if (substr(s, i, 3) == "$((") {
	                    push_mode("arith", 0, 0)
	                    i += 3
	                } else if (substr(s, i, 2) == "$(") {
	                    push_mode("sub", 1, 0)
	                    cpos = 1
	                    rword_ok = 1
	                    after_compound = 0
	                    csh_cond = 0
	                    wmode = 0
	                    cstate = 0
	                    prefix_cmd = 0
	                    redir_next = 0
	                    for_st = 0
	                    wtext = ""
	                    wstrip = ""
	                    wquoted = 0
	                    i += 2
	                    aws = 1
	                    last_op = 0
	                    continue
	                } else if (substr(s, i, 2) == "${") {
	                    push_mode("brace", 0, 0)
	                    i += 2
	                } else if (c == "`") {
	                    push_mode("bt", 0, 0)
	                    i++
	                } else if (c == dq) {
	                    push_mode("dq", 0, 0)
	                    i++
	                } else if (!is_login && !brace_in_dq() && substr(s, i, 2) == "$" sq) {
	                    failed = 20
	                    exit 20
	                } else if (c == sq && !brace_in_dq()) {
	                    push_mode("sq", 0, 0)
	                    i++
	                } else {
	                    i++
	                }
	                aws = 0
	                last_op = 0
	                continue
	            }
	            # Only inspect unquoted command words. Quoted arguments and
	            # comments may contain the same text literally.
	            if (c == "#" && aws) {
	                finish_word(is_login, top)
	                code = substr(s, 1, i - 1)
	                comment = substr(s, i)
	                break
	            }
	            if (c ~ /[[:space:]]/) {
	                finish_word(is_login, top)
	                aws = 1
	                i++
	                continue
	            }
	            op2 = substr(s, i, 2)
	            if (op2 == "<<") {
	                finish_word(is_login, top)
	                sticky_opaque = 1
	                for_st = 0
	                rword_ok = 1
	                after_compound = 0
	                csh_cond = 0
	                aws = 0
	                last_op = 0
	                i += 2
	                continue
	            } else if (op2 == ">>" || op2 == "<>" || op2 == "<&" || op2 == ">&" || op2 == ">|" || c == "<" || c == ">") {
	                if (wmode == 1 && !wquoted && wtext ~ /^[0-9]+$/) {
	                    wmode = 0
	                    wtext = ""
	                    wstrip = ""
	                } else {
	                    finish_word(is_login, top)
	                }
	                redir_next = 1
	                aws = 0
	                last_op = 0
	                i += (op2 == ">>" || op2 == "<>" || op2 == "<&" || op2 == ">&" || op2 == ">|" ? 2 : 1)
	                continue
	            } else if (op2 == ";;" || (op2 == ";&" && case_sp > 0)) {
	                finish_word(is_login, top)
	                if (case_sp > 0)
	                    case_st[case_sp] = 2
	                cstate = (case_sp > 0 ? 2 : 0)
	                cpos = 0
	                rword_ok = 0
	                after_compound = 0
	                csh_cond = 0
	                prefix_cmd = 0
	                redir_next = 0
	                for_st = 0
	                aws = 1
	                last_op = 0
	                i += 2
	                continue
	            } else if (op2 == "&&" || op2 == "||") {
	                finish_word(is_login, top)
	                if (is_login && top == "sub" && csh_expr[sp]) {
	                    aws = 1
	                    last_op = 0
	                    i += 2
	                    continue
	                }
	                cpos = 1
	                rword_ok = 1
	                after_compound = 0
	                csh_cond = 0
	                prefix_cmd = 0
	                redir_next = 0
	                for_st = 0
	                aws = 1
	                last_op = 1
	                i += 2
	                continue
	            } else if (c == "|") {
	                finish_word(is_login, top)
	                if (is_login && top == "sub" && csh_expr[sp]) {
	                    aws = 1
	                    last_op = 0
	                    i++
	                    continue
	                }
	                if (cstate == 2 || cstate == 21) {
	                    if (case_sp > 0)
	                        case_st[case_sp] = 21
	                    cstate = 21
	                    aws = 1
	                    last_op = 0
	                    i++
	                    continue
	                }
	                cpos = 1
	                rword_ok = 1
	                after_compound = 0
	                csh_cond = 0
	                prefix_cmd = 0
	                redir_next = 0
	                for_st = 0
	                aws = 1
	                last_op = 1
	                i++
	                continue
	            } else if (c == ";" || c == "&") {
	                finish_word(is_login, top)
	                if (c == "&" && is_login && top == "sub" && csh_expr[sp]) {
	                    aws = 1
	                    last_op = 0
	                    i++
	                    continue
	                }
	                cpos = 1
	                rword_ok = 1
	                after_compound = 0
	                csh_cond = 0
	                prefix_cmd = 0
	                redir_next = 0
	                for_st = 0
	                aws = 1
	                last_op = 0
	                i++
	                continue
	            } else if (c == "(") {
	                if (cstate == 11 && wmode == 2)
	                    finish_word(is_login, top)
	                if (cstate == 2 && wmode == 0) {
	                    if (case_sp > 0)
	                        case_st[case_sp] = 21
	                    cstate = 21
	                    aws = 1
	                    i++
	                    continue
	                }
	                finish_word(is_login, top)
	                if (is_login) {
	                    if (csh_cond) {
	                        outer_cpos = 1
	                        outer_rw = 1
	                        outer_ac = 1
	                        inner_cpos = 0
	                        inner_rw = 0
	                        inner_expr = 1
	                    } else if (!cpos) {
	                        outer_cpos = 0
	                        outer_rw = 0
	                        outer_ac = 0
	                        inner_cpos = 0
	                        inner_rw = 0
	                        inner_expr = 1
	                    } else {
	                        outer_cpos = 1
	                        outer_rw = 1
	                        outer_ac = 1
	                        inner_cpos = 1
	                        inner_rw = 1
	                        inner_expr = 0
	                    }
	                } else {
	                    outer_cpos = 1
	                    outer_rw = 1
	                    outer_ac = 1
	                    inner_cpos = 1
	                    inner_rw = 1
	                    inner_expr = 0
	                }
	                cpos = outer_cpos
	                rword_ok = outer_rw
	                after_compound = outer_ac
	                csh_cond = 0
	                prefix_cmd = 0
	                redir_next = 0
	                for_st = 0
	                push_mode("sub", 0, 0)
	                csh_expr[sp] = inner_expr
	                cpos = inner_cpos
	                rword_ok = inner_rw
	                after_compound = 0
	                csh_cond = 0
	                wmode = 0
	                cstate = 0
	                prefix_cmd = 0
	                redir_next = 0
	                for_st = 0
	                wtext = ""
	                wstrip = ""
	                wquoted = 0
	                aws = 1
	                last_op = 0
	                i++
	                continue
	            } else if (c == ")") {
	                if (cstate == 2 || cstate == 21) {
	                    cstate = 21
	                    finish_word(is_login, top)
	                    if (case_sp > 0)
	                        case_st[case_sp] = 0
	                    cstate = 0
	                    cpos = 1
	                    rword_ok = 1
	                    after_compound = 0
	                    csh_cond = 0
	                    prefix_cmd = 0
	                    redir_next = 0
	                    for_st = 0
	                    aws = 1
	                    last_op = 0
	                    i++
	                    continue
	                }
	                finish_word(is_login, top)
	                was_cmdsub = (top == "sub" && sub_is_cmd[sp])
	                if (top == "sub")
	                    pop_mode()
	                aws = (was_cmdsub ? 0 : 1)
	                last_op = 0
	                i++
	                continue
	            } else if (is_login && c == "{") {
	                failed = 20
	                exit 20
	            } else if (c == "$") {
	                if (!is_login && op2 == "$" sq) {
	                    failed = 20
	                    exit 20
	                }
	                start_word()
	                if (wmode == 1 && substr(s, i + 1, 1) ~ /[{A-Za-z_(0-9@*#?$!-]/) {
	                    failed = 20
	                    exit 20
	                }
	                wquoted = 1
	                if (!is_login && substr(s, i, 3) == "$((") {
	                    push_mode("arith", 0, 0)
	                    i += 3
	                } else if (!is_login && op2 == "$(") {
	                    push_mode("sub", 1, 0)
	                    cpos = 1
	                    rword_ok = 1
	                    after_compound = 0
	                    csh_cond = 0
	                    wmode = 0
	                    cstate = 0
	                    prefix_cmd = 0
	                    redir_next = 0
	                    for_st = 0
	                    wtext = ""
	                    wstrip = ""
	                    wquoted = 0
	                    aws = 1
	                    last_op = 0
	                    i += 2
	                    continue
	                } else if (!is_login && op2 == "${") {
	                    push_mode("brace", 0, 0)
	                    i += 2
	                } else if (is_login && op2 == "${") {
	                    i += 2
	                } else {
	                    i++
	                }
	                aws = 0
	                last_op = 0
	                continue
	            } else if (c == "`") {
	                start_word()
	                if (wmode == 1) {
	                    failed = 20
	                    exit 20
	                }
	                wquoted = 1
	                push_mode("bt", 0, 0)
	                aws = 0
	                last_op = 0
	                i++
	                continue
	            } else if (c == sq) {
	                start_word()
	                wquoted = 1
	                push_mode("sq", 0, 0)
	                aws = 0
	                last_op = 0
	                i++
	                continue
	            } else if (c == dq) {
	                start_word()
	                wquoted = 1
	                cmdw = (wmode == 1 ? 1 : 0)
	                push_mode("dq", 0, cmdw)
	                aws = 0
	                last_op = 0
	                i++
	                continue
	            } else if (c == bs) {
	                if (i == len) {
	                    ended_cont = 1
	                    i++
	                    continue
	                }
	                start_word()
	                wquoted = 1
	                wstrip = wstrip substr(s, i + 1, 1)
	                aws = 0
	                last_op = 0
	                i += 2
	                continue
	            } else {
	                start_word()
	                if (wmode == 1 && prefix_cmd == 0 && !wquoted && c == "=" && wtext ~ /^[A-Za-z_][A-Za-z_0-9]*$/) {
	                    wmode = 3
	                } else if (wmode == 1 || wmode == 2) {
	                    wtext = wtext c
	                    wstrip = wstrip c
	                }
	                aws = 0
	                last_op = 0
	                i++
	            }
	        }
	        if (!ended_cont && sp > 0 && mode[sp] != "sub" && (prefix_cmd == 4 || prefix_cmd == 5 || prefix_cmd == 7)) {
	            failed = 20
	            exit 20
	        }
	        if (!ended_cont && (sp == 0 || mode[sp] == "sub"))
	            finish_word(is_login, (sp > 0 ? mode[sp] : ""))
	    }
	    function is_safe_echo(c, is_login,   len, idx, ch, sqq, dqq, res) {
	        len = length(c)
	        sqq = 0
	        dqq = 0
	        res = ""
	        idx = 1
	        while (idx <= len) {
	            ch = substr(c, idx, 1)
	            if (sqq) {
	                if (is_login && ch == "!")
	                    return 0
	                if (ch == sq)
	                    sqq = 0
	                res = res "X"
	                idx++
	            } else if (dqq) {
	                if (ch == bs) {
	                    if (is_login || idx == len)
	                        return 0
	                    res = res "XX"
	                    idx += 2
	                    continue
	                }
	                if (ch == "$" || ch == "`" || (is_login && ch == "!"))
	                    return 0
	                if (ch == dq)
	                    dqq = 0
	                res = res "X"
	                idx++
	            } else {
	                if (ch == bs || ch == "$" || ch == "`" || ch == "<" || ch == ">" || ch == "(" || ch == ")" || ch == "{" || ch == "}" || (is_login && ch == "!"))
	                    return 0
	                if (ch == sq) {
	                    sqq = 1
	                    res = res "X"
	                } else if (ch == dq) {
	                    dqq = 1
	                    res = res "X"
	                } else {
	                    res = res ch
	                }
	                idx++
	            }
	        }
	        if (sqq || dqq)
	            return 0
	        if (is_login)
	            return (res ~ /^[[:space:]]*(echo|printf)([[:space:]]+[^;&|]+)?[[:space:]]*$/)
	        return (res ~ /^[[:space:]]*(echo|printf)([[:space:]]+[^;&|]+)?[[:space:]]*$/ ||
	                res ~ /^[[:space:]]*true[[:space:]]*&&[[:space:]]*(echo|printf)([[:space:]]+[^;&|]+)?[[:space:]]*$/ ||
	                res ~ /^[[:space:]]*if[[:space:]]+true[[:space:]]*;[[:space:]]*then[[:space:]]+(echo|printf)([[:space:]]+[^;&|]+)?[[:space:]]*;[[:space:]]*fi([[:space:]]*;)?[[:space:]]*$/)
	    }
	    function is_safe_test_nonfortune(c,   rest) {
	        if (c !~ re_psafe_test)
	            return 0
	        rest = c
	        sub(/^[[:space:]]*if[[:space:]]+[^;]+;[[:space:]]*then[[:space:]]+/, "", rest)
	        sub(/[[:space:]]*;[[:space:]]*fi([[:space:]]*;)?[[:space:]]*$/, "", rest)
	        return !has_fortune_any(rest)
	    }
	    BEGIN {
	        sq = "\047"
	        dq = "\042"
	        bs = "\\"
	        sp = 0
	        sticky_opaque = 0
	        after_op = 0
	        last_op = 0
	        case_depth = 0
	        case_sp = 0
	        expect_pat = 0
	        cont_n = 0
	        cont_buf = ""
	        changed = 0
	        failed = 0

	        FP = "((/[A-Za-z0-9._+-]+)*/)?fortune"
	        FCMD = "(command[[:space:]]+)?" FP "([[:space:]]+[A-Za-z0-9._/%:+-]+)*"
	        FCOND = "(\\[[[:space:]]+-x[[:space:]]+" FP "[[:space:]]+]|test[[:space:]]+-x[[:space:]]+" FP "|command[[:space:]]+-v[[:space:]]+" FP "([[:space:]]*2>[[:space:]]*/dev/null)*[[:space:]]*1?>[[:space:]]*/dev/null([[:space:]]*(2>&1|2>[[:space:]]*/dev/null))*)"
	        LFCMD = FP "([[:space:]]+[A-Za-z0-9._/%:+-]+)*"
	        CASE_WORD = "([A-Za-z0-9._/%:+-]+|\\$[A-Za-z_][A-Za-z0-9_]*|\\$[{][A-Za-z_][A-Za-z0-9_]*[}]|\"\\$[A-Za-z_][A-Za-z0-9_]*\"|\"\\$[{][A-Za-z_][A-Za-z0-9_]*[}]\"|\"[A-Za-z0-9._/%:+-]+\")"

	        re_p1 = "^[[:space:]]*if[[:space:]]+" FCOND "[[:space:]]*;[[:space:]]*then[[:space:]]+" FCMD "[[:space:]]*;[[:space:]]*fi([[:space:]]*;)?[[:space:]]*$"
	        re_p2a = "^[[:space:]]*" FCMD "[[:space:]]*$"
	        re_p2b = "^[[:space:]]*" FCMD "[[:space:]]*;[[:space:]]*(fi([[:space:]]*;)?|else)[[:space:]]*$"
	        re_p3 = "^[[:space:]]*" FCOND "[[:space:]]*&&[[:space:]]*" FCMD "[[:space:]]*$"
	        re_p4 = "^[[:space:]]*if[[:space:]]+" FCOND "[[:space:]]*;[[:space:]]*then[[:space:]]+" FCMD "[[:space:]]*$"

	        re_psafe_guard = "^[[:space:]]*(if|elif)[[:space:]]+" FCOND "([[:space:]]*;[[:space:]]*then([[:space:]]+:)?)?[[:space:]]*$"
	        re_psafe_and = "^[[:space:]]*" FCOND "[[:space:]]*&&[[:space:]]*:[[:space:]]*$"
	        re_psafe_test = "^[[:space:]]*if[[:space:]]+(test[[:space:]]+-[nz][[:space:]]+[A-Za-z0-9._/%:+-]+|\\[[[:space:]]+-[nz][[:space:]]+[A-Za-z0-9._/%:+-]+[[:space:]]+])[[:space:]]*;[[:space:]]*then[[:space:]]+[A-Za-z_][A-Za-z0-9_]*([[:space:]]+[A-Za-z0-9._/%:+-]+)*[[:space:]]*;[[:space:]]*fi([[:space:]]*;)?[[:space:]]*$"
	        re_case_hdr = "^[[:space:]]*case[[:space:]]+" CASE_WORD "[[:space:]]+in[[:space:]]*$"
	        re_case_pat = "^[[:space:]]*[A-Za-z0-9_.*?-]+([[:space:]]*[|][[:space:]]*[A-Za-z0-9_.*?-]+)*[[:space:]]*\\)[[:space:]]*$"

	        re_l1 = "^[[:space:]]*if[[:space:]]*\\([[:space:]]*-x[[:space:]]+" FP "[[:space:]]*\\)[[:space:]]+" LFCMD "[[:space:]]*$"
	        re_l2 = "^[[:space:]]*" LFCMD "[[:space:]]*$"
	        re_lsafe_if = "^[[:space:]]*if[[:space:]]*\\([[:space:]]*-x[[:space:]]+" FP "[[:space:]]*\\)[[:space:]]*then[[:space:]]*$"
	    }
	    {
	        line = $0
	        is_login = (shell == "login")

	        if (sticky_opaque) {
	            if (opaque_unsafe(line)) {
	                failed = 20
	                exit 20
	            }
	            bs_n = 0
	            for (k = length(line); k >= 1 && substr(line, k, 1) == bs; k--)
	                bs_n++
	            cont_lines[++cont_n] = line
	            if (bs_n % 2 == 1)
	                next
	            if (opaque_suffix_has_fortune(cont_lines, cont_n, 0)) {
	                failed = 20
	                exit 20
	            }
	            for (k = 1; k <= cont_n; k++)
	                print cont_lines[k]
	            cont_n = 0
	            cont_buf = ""
	            next
	        }

	        saved_sp = sp
	        saved_case_sp = case_sp
	        saved_sticky = sticky_opaque
	        for (k = 1; k <= saved_case_sp; k++)
	            saved_case_st[k] = case_st[k]
	        for (k = 1; k <= saved_sp; k++) {
	            saved_mode[k] = mode[k]
	            saved_ap[k] = ap[k]
	            saved_cmd[k] = sub_is_cmd[k]
	            saved_csh_expr[k] = csh_expr[k]
	            saved_dq_cmd[k] = dq_cmd[k]
	            saved_st_cpos[k] = st_cpos[k]
	            saved_st_wmode[k] = st_wmode[k]
	            saved_st_cstate[k] = st_cstate[k]
	            saved_st_pfx[k] = st_pfx[k]
	            saved_st_redir[k] = st_redir[k]
	            saved_st_fst[k] = st_fst[k]
	            saved_st_csp[k] = st_csp[k]
	            saved_st_wtext[k] = st_wtext[k]
	            saved_st_wstrip[k] = st_wstrip[k]
	            saved_st_wquoted[k] = st_wquoted[k]
	            saved_st_rw[k] = st_rw[k]
	            saved_st_ac[k] = st_ac[k]
	            saved_st_cc[k] = st_cc[k]
	        }
	        cand = cont_buf line
	        scan_state(cand, is_login)

	        if (ended_cont) {
	            sp = saved_sp
	            case_sp = saved_case_sp
	            sticky_opaque = saved_sticky
	            for (k = 1; k <= saved_case_sp; k++)
	                case_st[k] = saved_case_st[k]
	            for (k = 1; k <= saved_sp; k++) {
	                mode[k] = saved_mode[k]
	                ap[k] = saved_ap[k]
	                sub_is_cmd[k] = saved_cmd[k]
	                csh_expr[k] = saved_csh_expr[k]
	                dq_cmd[k] = saved_dq_cmd[k]
	                st_cpos[k] = saved_st_cpos[k]
	                st_wmode[k] = saved_st_wmode[k]
	                st_cstate[k] = saved_st_cstate[k]
	                st_pfx[k] = saved_st_pfx[k]
	                st_redir[k] = saved_st_redir[k]
	                st_fst[k] = saved_st_fst[k]
	                st_csp[k] = saved_st_csp[k]
	                st_wtext[k] = saved_st_wtext[k]
	                st_wstrip[k] = saved_st_wstrip[k]
	                st_wquoted[k] = saved_st_wquoted[k]
	                st_rw[k] = saved_st_rw[k]
	                st_ac[k] = saved_st_ac[k]
	                st_cc[k] = saved_st_cc[k]
	            }
	            cont_lines[++cont_n] = line
	            cont_buf = cont_buf substr(line, 1, length(line) - 1)
	            next
	        }

	        if (cont_n > 0) {
	            cont_lines[++cont_n] = line
	            if (has_fortune_any(code) || ((sticky_opaque || saved_sp > 0 || sp > 0) && has_fortune_any(cand)) || (sticky_opaque && opaque_unsafe(cand))) {
	                failed = 20
	                exit 20
	            }
	            for (k = 1; k <= cont_n; k++)
	                print cont_lines[k]
	            if (sp == 0 && !sticky_opaque && code !~ /^[[:space:]]*$/) {
	                after_op = last_op
	                if (saved_sp == 0)
	                    expect_pat = 0
	            }
	            cont_n = 0
	            cont_buf = ""
	            next
	        }

	        if (sticky_opaque) {
	            if (opaque_unsafe(line)) {
	                failed = 20
	                exit 20
	            }
	            print line
	            next
	        }

	        if (saved_sp > 0 || sp > 0) {
	            if (has_fortune_any(code)) {
	                failed = 20
	                exit 20
	            }
	            if (sp == 0 && code !~ /^[[:space:]]*$/)
	                after_op = last_op
	            print line
	            next
	        }

	        if (code !~ /^[[:space:]]*$/) {
	            if (after_op && has_fortune_any(code)) {
	                failed = 20
	                exit 20
	            }
	            after_op = last_op
	        }

	        if (is_login) {
	            if (code ~ re_l1 || code ~ re_l2) {
	                print "# " line
	                changed = 1
	                next
	            }
	            if (has_fortune_any(code) && !(code ~ re_lsafe_if || is_safe_echo(code, 1))) {
	                failed = 20
	                exit 20
	            }
	            print line
	            next
	        }

	        if (case_depth > 0 && expect_pat) {
	            if (code ~ re_case_pat) {
	                expect_pat = 0
	                print line
	                next
	            }
	            if (code ~ /^[[:space:]]*esac([[:space:]]*;)?[[:space:]]*$/) {
	                case_depth--
	                expect_pat = 0
	                print line
	                next
	            }
	            if (code ~ /^[[:space:]]*$/) {
	                print line
	                next
	            }
	            if (has_fortune_any(code)) {
	                failed = 20
	                exit 20
	            }
	            expect_pat = 0
	            print line
	            next
	        }

	        if (code ~ re_case_hdr) {
	            case_depth++
	            expect_pat = 1
	            print line
	            next
	        }
	        if (code ~ /^[[:space:]]*;[;&][[:space:]]*$/) {
	            if (case_depth > 0)
	                expect_pat = 1
	            print line
	            next
	        }
	        if (code ~ /^[[:space:]]*esac([[:space:]]*;)?[[:space:]]*$/) {
	            if (case_depth > 0)
	                case_depth--
	            expect_pat = 0
	            print line
	            next
	        }

	        if (code ~ re_p1 || code ~ re_p2a) {
	            print ": # " line
	            changed = 1
	            next
	        }
	        if (code ~ re_p2b) {
	            match(code, /^[[:space:]]*/)
	            ind = substr(code, 1, RLENGTH)
	            semi = index(code, ";")
	            print ind ":" substr(code, semi) comment
	            changed = 1
	            next
	        }
	        if (code ~ re_p3) {
	            amp = index(code, "&&")
	            print substr(code, 1, amp + 1) " :" (comment != "" ? " " comment : "")
	            changed = 1
	            next
	        }
	        if (code ~ re_p4) {
	            match(code, /;[[:space:]]*then[[:space:]]+/)
	            print substr(code, 1, RSTART + RLENGTH - 1) ":" (comment != "" ? " " comment : "")
	            changed = 1
	            next
	        }

	        if (has_fortune_any(code) && !(code ~ re_psafe_guard || code ~ re_psafe_and || is_safe_test_nonfortune(code) || is_safe_echo(code, 0))) {
	            failed = 20
	            exit 20
	        }
	        print line
	    }
	    END {
	        if (failed)
	            exit failed
	        if (cont_n > 0) {
	            if (sticky_opaque) {
	                if (opaque_suffix_has_fortune(cont_lines, cont_n, 1))
	                    exit 20
	            } else {
	                scan_state(cont_buf, shell == "login")
	                if (has_fortune_any(code) || ((sticky_opaque || sp > 0) && has_fortune_any(cont_buf)) || (sticky_opaque && opaque_unsafe(cont_buf)))
	                    exit 20
	            }
	            for (k = 1; k <= cont_n; k++)
	                print cont_lines[k]
	        }
	        exit (changed ? 0 : 10)
	    }
	' "$1"
}

# Check every effective input before restoring backups or changing any home.
preflight() {
	[ -f "$1" ] || return 0
	rc=0
	quiet_login "$1" >/dev/null || rc=$?
	case $rc in 0|10) ;; *) fail_code "$rc" "unsupported fortune construct $1" ;; esac
	case "$1" in *.profile) sh -n "$1" || fail "syntax $1" ;; esac
}
for name in dot.profile dot.login; do
	if [ -f "$stock/$name.pre-gui10b" ]; then
		# Keep the original suffix for the shell-specific scanner.
		preflight "$stock/$name.pre-gui10b"
	else
		preflight "$stock/$name"
	fi
done
for home do
	preflight "$home/.profile"
	preflight "$home/.login"
done

mkdir -p "$local_skel" "$base/etc" || fail "create directories"
for name in dot.profile dot.login; do
	backup=$stock/$name.pre-gui10b
	[ -f "$backup" ] || continue
	tmp=$(mktemp "$stock/$name.XXXXXX") || fail "temporary file for $stock/$name"
	cp -p "$backup" "$tmp" || fail "copy backup $backup"
	[ -s "$tmp" ] && [ -r "$tmp" ] && cmp -s "$backup" "$tmp" || fail "verify backup $backup"
	mv -f "$tmp" "$stock/$name" || fail "restore $name"
	tmp=
	rm -f "$backup" || fail "remove backup $backup"
	n=$((n+1))
done

# Build the final version beside its destination. Preserve owner and mode
# (including read-only skeleton files), validate shell profiles, and replace only when needed.
write_file() {
	src=$1 dst=$2 action=$3
	tmp=$(mktemp "$dst.XXXXXX") || fail "temporary file for $dst"
	if [ "$action" = quiet ]; then
		perm=$(mode "$src") || fail "mode $src"
		cp -p "$src" "$tmp" || fail "copy $src"
		chmod u+w "$tmp" || fail "prepare $dst"
		rc=0
		quiet_login "$src" > "$tmp" || rc=$?
		case $rc in
		0)
			chmod "$perm" "$tmp" || fail "mode $dst"
			;;
		10)
			cp -p "$src" "$tmp" || fail "copy $src"
			chmod "$perm" "$tmp" || fail "mode $dst"
			;;
		20)
			fail_code 20 "unsupported fortune construct $src"
			;;
		*)
			fail "quiet $src"
			;;
		esac
		case ${dst##*.} in
		profile) sh -n "$tmp" >/dev/null 2>&1 || fail "syntax $dst" ;;
		esac
		if [ "$rc" = 10 ] && [ "$src" = "$dst" ]; then
			rm -f "$tmp"
			tmp=
			return 0
		fi
	else
		if [ -f "$src" ]; then
			perm=$(mode "$src") || fail "mode $src"
			cp -p "$src" "$tmp" || fail "copy $src"
		else
			perm=644
			src=/dev/null
		fi
		if [ "$action" != copy ]; then
			chmod u+w "$tmp" || fail "prepare $dst"
			case $action in
			skeleton|udotdir)
				awk -v key="$action" -v line="$4" '
				    $0 ~ ("^[[:space:]]*" key "[[:space:]]*=") {
				        if (!seen++) print line
				        next
				    }
				    {print}
				    END {if (!seen) print line}
				' "$src" > "$tmp" || fail "configure $dst"
				;;
			esac
			chmod "$perm" "$tmp" || fail "mode $dst"
		fi
		case ${dst##*.} in
		profile) sh -n "$tmp" >/dev/null 2>&1 || fail "syntax $dst" ;;
		esac
	fi
	same_owner=1
	if [ "$(id -u)" = 0 ] && [ -f "$dst" ]; then
		og_dst=$(stat -c %u:%g "$dst" 2>/dev/null || stat -f %u:%g "$dst") || fail "owner $dst"
		og_tmp=$(stat -c %u:%g "$tmp" 2>/dev/null || stat -f %u:%g "$tmp") || fail "owner $tmp"
		[ "$og_dst" = "$og_tmp" ] || same_owner=0
	fi
	dst_mode=
	if [ -f "$dst" ]; then
		dst_mode=$(mode "$dst") || fail "mode $dst"
	fi
	if [ -f "$dst" ] && [ "$same_owner" = 1 ] && cmp -s "$tmp" "$dst" && [ "$dst_mode" = "$perm" ]; then
		rm -f "$tmp"
	else
		mv -f "$tmp" "$dst" || fail "install $dst"
		n=$((n+1))
	fi
	tmp=
}

for src in "$stock"/dot.*; do
	[ -f "$src" ] || continue
	case "$src" in
	*.pre-*) continue ;;
	*/dot.profile|*/dot.login) action=quiet ;;
	*) action=copy ;;
	esac
	write_file "$src" "$local_skel/${src##*/}" "$action"
done
for home do
	for file in "$home/.profile" "$home/.login"; do
		[ -f "$file" ] || continue
		write_file "$file" "$file" quiet
	done
done
write_file "$base/etc/pw.conf" "$base/etc/pw.conf" skeleton "skeleton = \"$skel\""
write_file "$base/etc/adduser.conf" "$base/etc/adduser.conf" udotdir "udotdir=$skel"
echo "QUIET-LOGIN OK $n"
