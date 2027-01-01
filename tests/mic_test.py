# Tests the mic helper with a counting signal instead of a mic, so it's clear exactly
# which samples ended up in each recording.
#   python3 mic_test.py <helper built with -D TESTING> <scratch folder>
# It goes by when each command was really sent: on a busy Mac a pause of 0.4 s can easily take 0.5.
import os, struct, subprocess, sys, threading, time
from concurrent.futures import ThreadPoolExecutor
HELPER, SCRATCH, ONLY = sys.argv[1], sys.argv[2], sys.argv[3:]        # then the names of single tests, if you like
RATE = 16000

class Mic:
    def __init__(self, name, *args, mic=True):
        self.dir = os.path.join(SCRATCH, "mic test " + name); os.makedirs(self.dir, exist_ok=True)   # a space, like the real folder
        self.silent, self.none = os.path.join(self.dir, "silent"), os.path.join(self.dir, "no mic")
        for f in (self.silent, self.none):
            if os.path.exists(f): os.remove(f)
        if not mic: open(self.none, "w").close()
        self.p = subprocess.Popen([HELPER, *args], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1, env={**os.environ, "GO_SILENT": self.silent, "NO_MIC": self.none})
        self.lines, self.n, self.sent = [], 0, {}
        threading.Thread(target=self.read, daemon=True).start()
        if "--ondemand" not in args or mic: self.wait("ready" if mic else "waiting")
    def read(self):
        for l in self.p.stdout: self.lines.append((time.time(), l.strip()))
    def wait(self, start, limit=5):
        t = time.time()
        while time.time() - t < limit:
            for _, l in self.lines:
                if l == start or l.startswith(start + " "): return l
            time.sleep(0.005)
        raise AssertionError(f"never heard '{start}': {[l for _, l in self.lines if not l.startswith('L ')]}")
    def raw(self, text):
        self.p.stdin.write(text); self.p.stdin.flush()
        for l in text.splitlines(): self.sent.setdefault(" ".join(l.split()[1:3]), time.time())
    def took(self, a, b): return self.sent[b] - self.sent[a]                      # seconds between "start 1" and "stop 1"
    def send(self, cmd): self.n += 1; self.raw(f"{self.n} {cmd}\n")
    def path(self, i): return os.path.join(self.dir, f"rec {i}.wav")
    def start(self, i, back=0.6): self.send(f"start {i} {back} {self.path(i)}")
    def end(self): self.p.stdin.close(); return self.p.wait(3)

def wav(path):
    d = open(path, "rb").read()
    assert d[:4] == b"RIFF" and d[8:16] == b"WAVEfmt ", "not a WAV"
    size = struct.unpack("<I", d[40:44])[0]
    assert size == len(d) - 44, f"says {size} bytes, has {len(d) - 44}"
    s = struct.unpack(f"<{size // 2}h", d[44:])
    for a, b in zip(s, s[1:]): assert b == (a + 1) % 30000, f"jumps from {a} to {b}"        # nothing missing, nothing twice
    return s
def near(a, b, tol, what): assert abs(a - b) <= tol, f"{what}: {a:.3f}, expected {b:.3f}"
def follows(a, b): assert b[0] == (a[-1] + 1) % 30000, f"second begins {(b[0] - a[-1] - 1 + 15000) % 30000 - 15000} samples after the first ends"

def hold():
    m = Mic("hold"); time.sleep(1.2); m.start(1); time.sleep(1.0); m.send("stop 1")
    l = m.wait("saved 1"); s = wav(m.path(1)); t = m.took("start 1", "stop 1"); near(len(s) / RATE, 0.6 + t + 0.3, 0.06, "length")
    near(float(l.split()[2]), len(s) / RATE, 0.01, "length it reports"); levels = [x for _, x in m.lines if x.startswith("L 1 ")]
    near(len(levels), (t + 0.3) / 0.064, 3, "level readings"); assert m.end() == 0
def again_in_tail():
    m = Mic("tail"); time.sleep(1); m.start(1); time.sleep(0.5); m.send("stop 1"); time.sleep(0.1); m.start(2); m.wait("saved 1"); time.sleep(0.5); m.send("stop 2"); m.wait("saved 2")
    a, b = wav(m.path(1)), wav(m.path(2)); follows(a, b); near(len(a) / RATE, 0.6 + m.took("start 1", "start 2"), 0.06, "first"); near(len(b) / RATE, m.took("start 2", "stop 2") + 0.3, 0.06, "second"); m.end()
def again_soon():
    m = Mic("soon"); time.sleep(1); m.start(1); time.sleep(0.4); m.send("stop 1"); m.wait("saved 1"); time.sleep(0.2); m.start(2); time.sleep(0.3); m.send("stop 2"); m.wait("saved 2")
    a, b = wav(m.path(1)), wav(m.path(2)); follows(a, b); near(len(b) / RATE, m.took("stop 1", "stop 2"), 0.06, "second"); m.end()
def cancelled():
    m = Mic("cancel"); time.sleep(1); m.start(1); time.sleep(0.8); m.send("cancel 1 0.3"); m.start(2, 1.0); time.sleep(0.3); m.send("stop 2"); m.wait("saved 2")
    assert not os.path.exists(m.path(1)), "the cancelled file is still there"; near(len(wav(m.path(2))) / RATE, 0.3 + m.took("cancel 1", "stop 2") + 0.3, 0.06, "reaches back only to the cancel"); m.end()
def both_at_once():
    m = Mic("both"); time.sleep(1); m.raw(f"1 start 1 0.8 {m.path(1)}\n2 stop 1\n"); m.wait("saved 1"); near(len(wav(m.path(1))) / RATE, 1.1, 0.06, "length"); m.end()
def repeats():
    m = Mic("repeats"); time.sleep(1); one = f"1 start 1 0.6 {m.path(1)}\n"; m.raw(one); time.sleep(0.2); m.raw(one + "2 ping\n"); time.sleep(0.2); m.raw("2 ping\n3 stop 1\n"); m.wait("saved 1")
    ls = [l for _, l in m.lines]; assert ls.count("started 1") == 1 and ls.count("got 1") == 2, ls; near(len(wav(m.path(1))) / RATE, 0.6 + m.took("start 1", "stop 1") + 0.3, 0.06, "length"); m.end()
def unknown():
    m = Mic("unknown"); m.send("stop 7"); assert m.wait("saved 7") == "saved 7 0 -100"; m.send("cancel 9 0"); m.raw("rubbish\n"); m.wait("error"); m.send("ping"); m.wait("got 3"); m.end()
def bad_folder():
    m = Mic("bad"); m.send("start 1 0.6 /nowhere/x.wav"); m.wait("error"); m.send("stop 1"); assert m.wait("saved 1") == "saved 1 0 -100"; m.end()
def memory():
    m = Mic("memory", "--memory", "3"); time.sleep(3.2); m.start(1, 2.5); time.sleep(0.2); m.send("stop 1"); m.wait("saved 1"); near(len(wav(m.path(1))) / RATE, 2.5 + m.took("start 1", "stop 1") + 0.3, 0.06, "length"); m.end()
def limit():
    m = Mic("limit"); time.sleep(1.5); m.start(1, 5); time.sleep(0.2); m.send("stop 1"); m.wait("saved 1"); near(len(wav(m.path(1))) / RATE, 1 + m.took("start 1", "stop 1") + 0.3, 0.06, "holds one second and no more"); m.end()
def goes_silent():
    m = Mic("silent"); time.sleep(0.5); m.start(1, 0.3); time.sleep(0.5); open(m.silent, "w").close(); t = time.time() - m.sent["start 1"]; assert m.p.wait(4) == 4, "exit code"; m.wait("saved 1"); near(len(wav(m.path(1))) / RATE, 0.3 + t, 0.08, "kept what it heard")
def killed():
    m = Mic("killed"); time.sleep(0.7); m.start(1); time.sleep(0.6); m.p.terminate(); m.p.wait(3)
    d = open(m.path(1), "rb").read(); assert struct.unpack("<I", d[40:44])[0] == 0 and len(d) > 44 + 32000 * 1.0, "the sound is on disk already"
def key():
    m = Mic("key", "--key", "63"); assert m.wait("key") == "key 0"; m.end()
def waits_for_a_mic():
    m = Mic("waits", "--key", "63", mic=False); assert m.wait("key") == "key 0"; m.send("ping"); m.wait("got 1"); m.start(1); m.wait("got 2"); time.sleep(2.2)      # longer than the check for a silent mic
    assert m.p.poll() is None and not any(l.startswith(("started", "ready", "error")) for _, l in m.lines), m.lines
    os.remove(m.none); m.wait("ready", 2); time.sleep(1); m.start(2); time.sleep(0.5); m.send("stop 2"); m.wait("saved 2"); near(len(wav(m.path(2))) / RATE, 0.6 + m.took("start 2", "stop 2") + 0.3, 0.06, "length"); time.sleep(1.2); assert m.end() == 0
def quits_while_waiting():
    m = Mic("quits", mic=False); time.sleep(0.3); assert m.end() == 0
def no_mic_at_all():
    m = Mic("none", "--ondemand", mic=False); assert m.p.wait(3) == 2, "exit code"

tests = [hold, again_in_tail, again_soon, cancelled, both_at_once, repeats, unknown, bad_folder, memory, limit, goes_silent, killed, key, waits_for_a_mic, quits_while_waiting, no_mic_at_all]
def one(t):
    try: t(); return t.__name__, None
    except Exception as e: return t.__name__, f"{type(e).__name__}: {e}"
with ThreadPoolExecutor(5) as ex:
    res = list(ex.map(one, [t for t in tests if not ONLY or t.__name__ in ONLY]))
# a hiccup of the Mac isn't a fault of the helper: what failed gets one more go, by itself
again = [one(t) if e else None for t, (_, e) in zip([t for t in tests if not ONLY or t.__name__ in ONLY], res)]
res = [(r[0] + ("" if r[1] else " (the second time)"), r[1]) if r else old for r, old in zip(again, res)]
for name, e in res: print(("FAIL  " if e else "ok    ") + name.replace("_", " ") + (f"\n        {e}" if e else ""))
print(f"\n{sum(1 for _, e in res if not e)} right, {sum(1 for _, e in res if e)} wrong"); sys.exit(any(e for _, e in res))
