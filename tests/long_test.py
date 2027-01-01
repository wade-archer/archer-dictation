# Long dictations with the real speech engine: spoken by the Mac's own voices, cut up by split.lua,
# turned into text and compared with what was said. Skipped without the speech model, which the app downloads when it's first opened.
#   python3 long_test.py <runlua> <scratch folder> [all]
import glob, math, os, random, re, struct, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
RUNLUA, W, ALL = sys.argv[1], os.path.join(sys.argv[2], "long"), len(sys.argv) > 3
T = os.path.dirname(os.path.abspath(__file__)); BASE = os.path.expanduser("~/Library/Application Support/Archer Dictation")
MODEL = BASE + "/models/ggml-large-v3-turbo-q5_0.bin"
ENGINE = next((e for d in (T + "/../build/app", "/Applications", os.path.expanduser("~/Applications")) for e in glob.glob(glob.escape(d) + "/*.app/Contents/Helpers/Transcriber.app/Contents/MacOS/whisper-cli")), None)
if not ENGINE or not os.path.exists(MODEL): print("skipped: needs " + ("the speech model, which Archer Dictation downloads when you first open it" if ENGINE else "the speech engine: run app/build.sh first")); sys.exit()
os.makedirs(W, exist_ok=True); RATE = 16000
STORY = """I went down to the workshop early because the van was making a strange noise again. The mechanic had already opened the bonnet and was shaking his head, which is never a good sign. He said the belt was worn, the battery was tired and somebody had left a spanner sitting on top of the engine. I laughed because I knew exactly whose spanner it was. We found a new belt in the back room, but the battery had to come from another shop across town. While we waited, he told me about a trip he took along the coast with his brother, sleeping in the back of a truck and cooking fish over a small fire. By the time the battery arrived the rain had started, so we pushed the van inside and finished the job with a torch. It started first time, which surprised both of us. I paid him, bought him a coffee, and drove home slowly with the heater on."""
EMAIL = """Hi Sarah, thanks for sending through the notes from yesterday. I have had a look and I think we are close, but there are a few things I would like to change before we show the client. First, the opening feels slow, so let us start with the crowd and bring the music in earlier. Second, the interview in the middle runs too long, and he repeats himself, so please trim it to the part about the team. Third, the evening shots look too warm next to the morning ones, and I would rather match them now than fix them later. I also noticed the logo is cut off on phones, so could you check the vertical version as well. If you can send me a new cut by lunch tomorrow, I will write the captions while you export the final files. Let me know if any of that does not make sense, and thank you again for turning this around so quickly."""
SHORT = ["Please book the van for Thursday morning.", "We need to leave early to beat the traffic.", "I will bring the cameras and the spare batteries.", "Tell the others to meet us at the front gate."]
random.seed(3)
def soft(n):                                       # room noise: low, and never quite steady
    y, o = 0.0, []
    for i in range(n): y = 0.9 * y + random.gauss(0, 0.1); o.append(y * (1 + 0.25 * math.sin(i / 9000) + 0.15 * math.sin(i / 2300)))
    r = math.sqrt(sum(v * v for v in o) / n); return [v / r for v in o]
ROOM = soft(RATE * 8)
def read(p):
    d = open(p, "rb").read(); i = d.find(b"data"); n = struct.unpack("<I", d[i + 4:i + 8])[0]; return list(struct.unpack(f"<{n // 2}h", d[i + 8:i + 8 + n]))
def level(s): p = sum(x * x for x in s) / len(s) / 32768 ** 2; return 10 * math.log10(p) if p > 0 else -100
def voice(who, rate, text, name):
    a = f"{W}/{name}"; subprocess.run(["say", "-v", who, "-r", str(rate), "-o", a + ".aiff", text], check=True); subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1", a + ".aiff", a + ".wav"], check=True); return read(a + ".wav")
def words(s): return re.findall(r"[a-z']+", s.lower().replace("-", " "))
def wrong(ref, got):                               # word by word: missing, added or different
    n, m = len(ref), len(got); d = [[i + j if not i * j else 0 for j in range(m + 1)] for i in range(n + 1)]
    for i in range(1, n + 1):
        for j in range(1, m + 1): d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (ref[i - 1] != got[j - 1]))
    i, j, o = n, m, []
    while i or j:
        if i and j and d[i][j] == d[i - 1][j - 1] + (ref[i - 1] != got[j - 1]):
            if ref[i - 1] != got[j - 1]: o.append(f"{ref[i - 1]}->{got[j - 1]}")
            i, j = i - 1, j - 1
        elif i and d[i][j] == d[i - 1][j] + 1: o.append("-" + ref[i - 1]); i -= 1
        else: o.append("+" + got[j - 1]); j -= 1
    return o[::-1]
def case(c):
    name, parts, text, room = c; s = [0] * 4000
    for x in parts: s += x if isinstance(x, list) else [0] * int(RATE * x)
    g = 32768 * 10 ** (room / 20); s = [max(-32768, min(32767, int(a + g * ROOM[i % len(ROOM)]))) for i, a in enumerate(s)]
    p = f"{W}/{name.replace(' ', '_').replace(',', '')}{room}"; b = struct.pack(f"<{len(s)}h", *s)
    open(p + ".wav", "wb").write(b"RIFF" + struct.pack("<I", 36 + len(b)) + b"WAVEfmt " + struct.pack("<IHHIIHH", 16, 1, 1, RATE, RATE * 2, 2, 16) + b"data" + struct.pack("<I", len(b)) + b)
    levels = [level(s[i:i + 1024]) for i in range(0, len(s) - 1023, 1024)][9:]      # the first 0.6 s, from before the key went down, has none
    open(p + ".levels", "w").write("\n".join(f"{x:.1f}" for x in levels) + "\n")
    r = subprocess.run([RUNLUA, T + "/cut.lua", T + "/../spoon/ArcherDictation.spoon", p + ".wav", p + ".levels", p + "-"], capture_output=True, text=True)
    if r.returncode: return name, room, len(s) / RATE, 0, ["CUTTING FAILED " + r.stderr], 1
    got = []
    for f in r.stdout.split("\n")[:-1]:
        got.append(subprocess.run([ENGINE, "-m", MODEL, "-f", f, "-l", "en", "-nt", "-np", "-t", "4", "--prompt", "Archer Works, Byron Bay, Final Cut Pro."], capture_output=True, text=True).stdout)
    return name, room, len(s) / RATE, len(got), wrong(words(text), words(" ".join(got))), len(words(text))
cases = []
for who, rate in (("Karen", 165), ("Daniel", 150)) + ((("Samantha", 180), ("Moira", 170), ("Rishi", 175)) if ALL else ()):
    for n, text in (("story", STORY), ("email", EMAIL)):
        if ALL or (n == "story") == (who == "Karen"): cases.append((f"{n} read by {who}", [voice(who, rate, text, n + who)], text, -60))
S = [voice("Karen", 175, t, f"s{i}") for i, t in enumerate(SHORT)]
def pauses(name, gaps, room): cases.append((name, [x for a, g in zip(S, gaps) for x in (a, g)], " ".join(SHORT), room))
pauses("pauses of 20 s then 30 s of quiet", [20, 1, 20, 30], -50)
if ALL:
    for room in (-62, -50):
        pauses("ends with 30 s of quiet", [1, 1, 1, 30], room); pauses("ends with 60 s of quiet", [1, 1, 1, 60], room); pauses("pauses of 8 s", [8, 8, 8, 1], room)
        pauses("25 s then 25 s", [1, 25, 1, 25], room); pauses("one pause of 28 s", [1, 28, 1, 1], room); pauses("quiet first", [0.1, 15, 15, 0.3], room)
else: pauses("ends with 60 s of quiet", [1, 1, 1, 60], -62)
bad = 0
with ThreadPoolExecutor(2) as ex:
    for name, room, secs, pieces, w, n in ex.map(case, cases):
        ok = len(w) <= n * 0.02; bad += not ok
        print(f"{'ok   ' if ok else 'FAIL '} {name}, room {room} dB: {secs:.0f} s in {pieces} pieces, {len(w)} wrong of {n}  {' '.join(w[:16])}")
print(f"\n{len(cases) - bad} right, {bad} wrong"); sys.exit(bad > 0)
