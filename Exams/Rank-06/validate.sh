#!/usr/bin/env bash
set -u

DIR="$(cd "$(dirname "$0")" && pwd)"
SRC="${1:-$DIR/mini_serv_practice.c}"
BIN="$(mktemp /tmp/opencode/mini_serv_validate.XXXXXX)"
PORT="${PORT:-19555}"
PY="$(mktemp /tmp/opencode/mini_serv_validate.XXXXXX.py)"
VGLOG="$(mktemp /tmp/opencode/mini_serv_valgrind.XXXXXX.log)"
ERRLOG="$(mktemp /tmp/opencode/mini_serv_stderr.XXXXXX.log)"
PRELOG="$(mktemp /tmp/opencode/valgrind_preflight.XXXXXX.log)"
VALGRIND="${VALGRIND:-0}"
STRICT_VALGRIND="${STRICT_VALGRIND:-0}"
SANITIZE="${SANITIZE:-0}"

cleanup() {
    pkill -f "$BIN" 2>/dev/null || true
    rm -f "$BIN" "$PY" "$VGLOG" "$ERRLOG" "$PRELOG"
}
trap cleanup EXIT

if [[ ! -f "$SRC" ]]; then
    echo "Source not found: $SRC"
    exit 1
fi

VALGRIND_BIN=""
if [[ "$VALGRIND" == "1" ]]; then
    VALGRIND_BIN="$(command -v valgrind || true)"
    if [[ -z "$VALGRIND_BIN" ]]; then
        if [[ "$STRICT_VALGRIND" == "1" ]]; then
            echo "VALGRIND=1 requested but valgrind was not found"
            exit 1
        fi
        echo "[SKIP] valgrind unavailable: valgrind not found"
        VALGRIND="0"
        SANITIZE="1"
    elif ! "$VALGRIND_BIN" --error-exitcode=99 /bin/true >/dev/null 2>"$PRELOG"; then
        if [[ "$STRICT_VALGRIND" == "1" ]]; then
            echo "VALGRIND=1 requested but valgrind cannot run:"
            tail -n 8 "$PRELOG"
            exit 1
        fi
        echo "[SKIP] valgrind unavailable: valgrind cannot start on this machine"
        echo "       using sanitizer fallback (install libc6-dbg/debuginfo to enable valgrind)"
        VALGRIND="0"
        SANITIZE="1"
    fi
fi

if [[ "$VALGRIND" == "1" && "$SANITIZE" == "1" ]]; then
    echo "[WARN] SANITIZE ignored because VALGRIND=1 is active"
    SANITIZE="0"
fi

if [[ "$SANITIZE" == "1" ]]; then
    CFLAGS="-Wall -Wextra -Werror -g -O0 -fsanitize=address,undefined -fno-omit-frame-pointer"
    export ASAN_OPTIONS="${ASAN_OPTIONS:-detect_leaks=0:abort_on_error=1}"
    export UBSAN_OPTIONS="${UBSAN_OPTIONS:-halt_on_error=1:print_stacktrace=1}"
else
    CFLAGS="-Wall -Wextra -Werror"
fi

if ! cc $CFLAGS "$SRC" -o "$BIN" 2>/tmp/opencode/mini_serv_compile.log; then
    echo "COMPILE FAIL"
    cat /tmp/opencode/mini_serv_compile.log
    exit 1
fi

cat > "$PY" <<'PYEOF'
import os, re, socket, subprocess, sys, time

BIN = os.environ["BIN"]
PORT = int(os.environ["PORT"])
VGLOG = os.environ["VGLOG"]
ERRLOG = os.environ["ERRLOG"]
VALGRIND = os.environ.get("VALGRIND", "0") == "1"
SANITIZE = os.environ.get("SANITIZE", "0") == "1"
VALGRIND_BIN = os.environ.get("VALGRIND_BIN", "valgrind")
TIME_SCALE = 3 if (VALGRIND or SANITIZE) else 1

def pause(seconds):
    time.sleep(seconds * TIME_SCALE)

def conn():
    s = socket.create_connection(("127.0.0.1", PORT), timeout=1 * TIME_SCALE)
    s.settimeout(0.25 * TIME_SCALE)
    pause(0.05)
    return s

def read(s, expected=None, timeout=0.4):
    timeout *= TIME_SCALE
    s.settimeout(timeout)
    data = b""
    end = time.time() + timeout
    while time.time() < end:
        try:
            chunk = s.recv(4096)
            if not chunk:
                break
            data += chunk
            if expected and expected in data:
                break
            s.settimeout(0.05 * TIME_SCALE)
        except socket.timeout:
            if expected and expected in data:
                break
    return data

def check(name, got, want):
    if got == want:
        print(f"[PASS] {name}")
        return True
    print(f"[FAIL] {name}")
    print(f"  want: {want!r}")
    print(f"  got:  {got!r}")
    return False

def check_bool(name, cond, detail=None):
    if cond:
        print(f"[PASS] {name}")
        return True
    print(f"[FAIL] {name}")
    if detail is not None:
        print(f"  detail: {detail!r}")
    return False

def read_log(path):
    try:
        with open(path, "r", errors="replace") as f:
            return f.read()
    except OSError as e:
        return f"__READ_ERROR__ {e}"

def server_command():
    if not VALGRIND:
        return [BIN, str(PORT)]
    return [
        VALGRIND_BIN,
        "--leak-check=full",
        "--show-leak-kinds=all",
        "--errors-for-leak-kinds=definite,indirect",
        "--track-fds=yes",
        f"--log-file={VGLOG}",
        BIN,
        str(PORT),
    ]

def valgrind_results():
    if not VALGRIND:
        return []

    log = read_log(VGLOG)
    if log.startswith("__READ_ERROR__"):
        print(f"[FAIL] valgrind log read: {log}")
        return [False]

    if "Fatal error at startup" in log or "Cannot continue -- exiting now" in log:
        print("[FAIL] valgrind runtime")
        print("  Valgrind cannot run on this machine; install debuginfo for ld-linux/libc")
        for line in log.strip().splitlines()[-8:]:
            print(f"    {line}")
        return [False]

    checks = []

    invalid = len(re.findall(r"Invalid (?:read|write) of size", log))
    checks.append(check("valgrind invalid memory access", invalid, 0))

    def lost_bytes(kind):
        m = re.search(rf"{kind}:\s*(\d+)\s+bytes", log)
        return int(m.group(1)) if m else -1

    checks.append(check("valgrind definitely lost bytes", lost_bytes("definitely lost"), 0))
    checks.append(check("valgrind indirectly lost bytes", lost_bytes("indirectly lost"), 0))

    m = re.search(r"ERROR SUMMARY:\s*(\d+)\s+errors", log)
    errors = int(m.group(1)) if m else -1
    checks.append(check("valgrind error summary", errors, 0))

    m = re.search(r"FILE DESCRIPTORS:\s*(\d+)\s+open", log)
    if m:
        total = int(m.group(1))
        tail = log[m.end():m.end() + 120]
        mstd = re.search(r"(\d+)\s+std", tail)
        std = int(mstd.group(1)) if mstd else 3
        extra = total - std
    else:
        extra = -1

    # One extra fd is expected: the listening socket, since the server is stopped by signal.
    checks.append(check_bool("valgrind no client fd leaks", 0 <= extra <= 1, extra))

    return checks

def sanitizer_results():
    if not SANITIZE:
        return []

    log = read_log(ERRLOG)
    checks = []

    sanitizer_errors = re.findall(
        r"ERROR: (?:AddressSanitizer|LeakSanitizer|UndefinedBehaviorSanitizer)",
        log,
    )
    checks.append(check("sanitizer memory errors", len(sanitizer_errors), 0))

    ubsan_errors = [line for line in log.splitlines() if "runtime error:" in line]
    checks.append(check("sanitizer undefined behavior", len(ubsan_errors), 0))

    if sanitizer_errors or ubsan_errors:
        print("  sanitizer output:")
        for line in log.strip().splitlines()[-12:]:
            print(f"    {line}")

    return checks

results = []

p = subprocess.run([BIN], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
stderr = p.stderr
if SANITIZE and b"ERROR: AddressSanitizer" in stderr:
    results.append(check("no args clean under sanitizer", stderr, b"Wrong number of arguments\n"))
else:
    results.append(check("no args stderr", stderr, b"Wrong number of arguments\n"))
results.append(check("no args exit code", p.returncode, 1))

with open(ERRLOG, "w") as errf:
    srv = subprocess.Popen(server_command(), stdout=subprocess.PIPE, stderr=errf)
pause(0.15)
try:
    if srv.poll() is not None:
        print("[FAIL] server started")
        print(f"  stderr: {read_log(ERRLOG)[-500:]!r}")
        results.append(False)
    else:
        results.append(True)
        try:
            a = conn()
            b = conn()
            results.append(check("A sees B arrive", read(a, b"client 1 just arrived"), b"server: client 1 just arrived\n"))

            c = conn()
            results.append(check("A sees C arrive", read(a, b"client 2 just arrived"), b"server: client 2 just arrived\n"))
            results.append(check("B sees C arrive", read(b, b"client 2 just arrived"), b"server: client 2 just arrived\n"))
            results.append(check("C gets no own arrival", read(c, timeout=0.15), b""))

            b.sendall(b"hello\n")
            results.append(check("A receives hello", read(a, b"client 1: hello"), b"client 1: hello\n"))
            results.append(check("C receives hello", read(c, b"client 1: hello"), b"client 1: hello\n"))
            results.append(check("B gets no echo", read(b, timeout=0.15), b""))

            b.sendall(b"one\ntwo\n")
            want = b"client 1: one\nclient 1: two\n"
            results.append(check("A receives multi-line", read(a, want), want))
            results.append(check("C receives multi-line", read(c, want), want))

            b.sendall(b"part")
            results.append(check("partial not sent", read(a, timeout=0.15), b""))
            results.append(check("partial not sent C", read(c, timeout=0.15), b""))
            b.sendall(b"ial\n")
            results.append(check("partial completed", read(a, b"client 1: partial"), b"client 1: partial\n"))
            results.append(check("partial completed C", read(c, b"client 1: partial"), b"client 1: partial\n"))

            b.close()
            pause(0.1)
            results.append(check("A sees B leave", read(a, b"client 1 just left"), b"server: client 1 just left\n"))
            results.append(check("C sees B leave", read(c, b"client 1 just left"), b"server: client 1 just left\n"))

            d = conn()
            results.append(check("A sees D arrive id 3", read(a, b"client 3 just arrived"), b"server: client 3 just arrived\n"))
            a.close(); c.close(); d.close()
            pause(0.1)
            results.append(check("server alive", srv.poll() is None, True))
        except (OSError, socket.timeout) as e:
            print(f"[FAIL] client test crashed: {e}")
            results.append(False)
finally:
    if srv.poll() is None:
        srv.terminate()
        try:
            srv.wait(timeout=5 * TIME_SCALE)
        except subprocess.TimeoutExpired:
            srv.kill()
            srv.wait()
    else:
        srv.wait()

results.extend(valgrind_results())
results.extend(sanitizer_results())

print(f"\n{sum(results)}/{len(results)} passed")
sys.exit(0 if all(results) else 1)
PYEOF

BIN="$BIN" PORT="$PORT" VALGRIND="$VALGRIND" VALGRIND_BIN="$VALGRIND_BIN" VGLOG="$VGLOG" ERRLOG="$ERRLOG" SANITIZE="$SANITIZE" python3 "$PY"
