"""Private, offline Kokoro renderer. One UTF-8 reply in, one PCM WAV out."""
from pathlib import Path
import io
import re
import sys
import wave

ROOT = Path(__file__).resolve().parent
LEXICON = ROOT / "hinglish.tsv"
if not LEXICON.exists():
    LEXICON = ROOT.parents[1] / "app/src/main/assets/hinglish.tsv"
WORDS = dict(row.split() for row in LEXICON.read_text(encoding="utf8").splitlines() if row)
WEAK = set("ab mat han sun kar ho hai hu tha thi mere hum ham ka ki ke ko se par pe sham din ek bas band sab ye woh".split())
HINDI = re.compile(r"[\u0900-\u0963]")
TOKEN = re.compile(r"[A-Za-z]+")
COMMON = dict(zip("plan meeting focus time schedule task tasks work study start call ready deadline break today project notes".split(),
                  "प्लान मीटिंग फोकस टाइम शेड्यूल टास्क टास्क्स वर्क स्टडी स्टार्ट कॉल रेडी डेडलाइन ब्रेक टुडे प्रोजेक्ट नोट्स".split()))


def segments(text):
    for part in re.split(r"(?<=[.!?।;])\s+|\n+|(?<=,)\s+(?=\S)", text.strip()):
        if not part.strip():
            continue
        tokens = TOKEN.findall(part.lower())
        hits = [w for w in tokens if w in WORDS]
        hindi = bool(HINDI.search(part)) or len(hits) >= 2 or any(w not in WEAK for w in hits)
        if not hindi:
            yield "af_heart", part
            continue
        def replace(m):
            word = m[0].lower()
            return WORDS.get(word, COMMON.get(word, m[0]))
        rendered = TOKEN.sub(replace, part)
        rendered = re.sub(r"\bdo\b", "दो", rendered) if re.search(r"(कर|बता|खोल|बना|रख) do\b", rendered) else rendered
        for sub in re.split(r"((?:[A-Za-z]+[ \t]+){2,}[A-Za-z]+)", rendered):
            if sub.strip() and re.search(r"\w", sub):
                yield ("hf_beta" if HINDI.search(sub) else "af_heart"), sub.strip()


def render(text):
    import numpy as np
    from kokoro_onnx import Kokoro
    model = Kokoro(str(ROOT / "model.onnx"), str(ROOT / "voices.bin"))
    stream = io.BytesIO()
    with wave.open(stream, "wb") as wav:
        wav.setparams((1, 2, 24000, 0, "NONE", ""))
        for voice, line in segments(text):
            samples, rate = model.create(line, voice, lang="hi" if voice == "hf_beta" else "en-us", speed=.98)
            if rate != 24000 or not np.isfinite(samples).all() or len(samples) == 0:
                raise ValueError("Invalid audio")
            wav.writeframes((np.clip(samples, -1, 1) * 32767).astype("<i2").tobytes())
            wav.writeframes(bytes(4800))
    return stream.getvalue()


if __name__ == "__main__":
    text = sys.stdin.buffer.read(12001).decode("utf8")
    wake = ROOT / "wake.wav"
    sys.stdout.buffer.write(wake.read_bytes() if text == "Hmm?" and wake.exists() else render(text))
