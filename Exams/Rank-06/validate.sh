#!/usr/bin/env bash
set -u

DIR="$(cd "$(dirname "$0")" && pwd)"
SRC="${1:-$DIR/mini_serv_practice.c}"
BIN="$(mktemp /tmp/opencode/mini_serv_validate.XXXXXX)"
PORT="${PORT:-19555}"
PY="$(mktemp /tmp/opencode/mini_serv_validate.XXXXXX.py)"

cleanup() {
    pkill -f "$BIN" 2>/dev/null || true
    rm -f "$BIN" "$PY"
}
trap cleanup EXIT

if [[ ! -f "$SRC" ]]; then
    echo "Source not found: $SRC"
    exit 1
fi

if ! cc -Wall -Wextra -Werror "$SRC" -o "$BIN" 2>/tmp/opencode/mini_serv_compile.log; then
    echo "COMPILE FAIL"
    cat /tmp/opencode/mini_serv_compile.log
    exit 1
fi

cat > "$PY" <<'PYEOF'
import os, socket, subprocess, sys, time

BIN = os.environ["BIN"]
PORT = int(os.environ["PORT"])

def conn():
    s = socket.create_connection(("127.0.0.1", PORT), timeout=1)
    s.settimeout(0.25)
    time.sleep(0.05)
    return s

def read(s, expected=None, timeout=0.4):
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
            s.settimeout(0.05)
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

results = []

p = subprocess.run([BIN], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
results.append(check("no args stderr", p.stderr, b"Wrong number of arguments\n"))
results.append(check("no args exit code", p.returncode, 1))

srv = subprocess.Popen([BIN, str(PORT)], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
time.sleep(0.15)
try:
    if srv.poll() is not None:
        print("[FAIL] server started")
        print(f"  stderr: {srv.stderr.read()!r}")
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
            time.sleep(0.1)
            results.append(check("A sees B leave", read(a, b"client 1 just left"), b"server: client 1 just left\n"))
            results.append(check("C sees B leave", read(c, b"client 1 just left"), b"server: client 1 just left\n"))

            d = conn()
            results.append(check("A sees D arrive id 3", read(a, b"client 3 just arrived"), b"server: client 3 just arrived\n"))
            a.close(); c.close(); d.close()
            time.sleep(0.1)
            results.append(check("server alive", srv.poll() is None, True))
        except (OSError, socket.timeout) as e:
            print(f"[FAIL] client test crashed: {e}")
            results.append(False)
finally:
    srv.kill()
    srv.wait()

print(f"\n{sum(results)}/{len(results)} passed")
sys.exit(0 if all(results) else 1)
PYEOF

BIN="$BIN" PORT="$PORT" python3 "$PY"
