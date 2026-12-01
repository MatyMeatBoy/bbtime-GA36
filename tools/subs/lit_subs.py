#!/usr/bin/env python3
"""Spanish (or other language) subtitles for LiT's speech clips, made locally from the player's own install.

The game has no subtitles (its speech is only audio: Speeches/speech0N.xa, 64 clips; clip k + 2 starts at the sum of
the lengths before it, lit_world.cpp kSpeechClip). This decodes each clip as the engine plays it (XA ADPCM, state reset
at the clip start, codec.cpp XaStream::clip), transcribes it with faster-whisper and writes
    <id> TAB <start ms> TAB <end ms> TAB <text>
lines (UTF-8) that bbtime shows under the picture while that clip plays (Settings::subtitles). The output is derived
from the player's copy: keep it next to their game data, do not ship it.

    python lit_subs.py DATAS_DIR OUT.txt [--lang 3] [--model large-v3] [--device cuda]

Game-voice settings: one clip at a time with condition_on_previous_text off (clips are unrelated lines, no
hallucinated carry-over), Silero VAD to skip music / effects tails, beam 5, an initial prompt with the cast's Spanish
names and the game's words so they are spelled right, temperature fallback for shouted / sung lines, and segments
capped to ~2 lines of the game font.
"""
import argparse
import os
import re
import sys
import wave

import numpy as np

STEP = [7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60,
        66, 73, 80, 88, 97, 107, 118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371,
        408, 449, 494, 544, 598, 658, 724, 796, 876, 963, 1060, 1166, 1282, 1411, 1552, 1707, 1878,
        2066, 2272, 2499, 2749, 3024, 3327, 3660, 4026, 4428, 4871, 5358, 5894, 6484, 7132, 7845,
        8630, 9493, 10442, 11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623, 27086,
        29794, 32767]
ADJ = [-1, -1, -1, -1, 2, 4, 6, 8] * 2

# lit_world.cpp kSpeechClip: clip lengths in bytes (= stereo frames at 44100 Hz) per language file speech0N.xa.
CLIPS = {
    3: [77177, 90407, 88202, 805166, 1102502, 1716648, 971506, 1878373, 1240976, 383501, 753510, 1006069, 447489,
        1232039, 353492, 1130107, 884945, 581247, 1421654, 936905, 606247, 453214, 230666, 346805, 318227, 247096,
        189014, 199908, 191087, 187869, 272583, 1502372, 4183086, 623401, 1076877, 92744, 99227, 286475, 204493,
        298560, 187560, 196015, 197146, 432272, 339442, 212751, 126888, 186526, 112501, 275452, 196248, 369126,
        325770, 318450, 664283, 237613, 389932, 354745, 378823, 390359, 411235, 431786, 346057, 310422],
    0: [77197, 90406, 88204, 805166, 1102502, 1716648, 971506, 1878373, 1240976, 383501, 753510, 1006069, 447489,
        1232039, 353492, 1130107, 884945, 581247, 1421654, 936905, 606247, 453214, 230665, 346839, 318239, 247099,
        189021, 199949, 191106, 187893, 272622, 1502372, 4183086, 623438, 1076876, 92746, 99267, 286484, 204502,
        298573, 187581, 196015, 197146, 430963, 339479, 212750, 126887, 186525, 112542, 275479, 196248, 369126,
        325794, 318488, 664293, 237626, 389965, 354743, 378819, 390353, 411233, 431813, 346088, 310430],
}
LANG = {0: "en", 3: "es"}
PROMPT = {
    "es": "Bugs Bunny, Merlín, Elmer, el Pato Lucas, Sam Bigotes, Taz, Marvin el Marciano, Rocky y Mugsy. "
          "¿Qué hay de nuevo, viejo? Zanahorias doradas, relojes, la máquina del tiempo, Albuquerque.",
    "en": "Bugs Bunny, Merlin, Elmer Fudd, Daffy Duck, Yosemite Sam, Taz, Marvin the Martian, Rocky and Mugsy. "
          "What's up, Doc? Golden carrots, clocks, the time machine, Albuquerque.",
}


def decode_left(data: bytes) -> np.ndarray:
    """Left channel (low nibbles) of a clip, ADPCM state reset at its start."""
    out = np.empty(len(data), np.int16)
    s, st = 0, 0
    step_t, adj = STEP, ADJ
    for i, b in enumerate(data):
        n = b & 15
        step = step_t[st]
        st += adj[n]
        st = 0 if st < 0 else 88 if st > 88 else st
        d = step >> 3
        if n & 4: d += step
        if n & 2: d += step >> 1
        if n & 1: d += step >> 2
        s = s - d if n & 8 else s + d
        s = -32768 if s < -32768 else 32767 if s > 32767 else s
        out[i] = s
    return out


def to16k(x: np.ndarray) -> np.ndarray:
    """44100 -> 16000 Hz float32 (linear interpolation after a crude box low-pass)."""
    f = x.astype(np.float32) / 32768.0
    k = 3
    f = np.convolve(f, np.ones(k, np.float32) / k, mode="same")
    t = np.arange(0, len(f) / 44100.0, 1 / 16000.0)
    return np.interp(t, np.arange(len(f)) / 44100.0, f).astype(np.float32)


def split_long(text: str, start: float, end: float, limit: int = 70):
    """Splits a long segment at sentence / comma boundaries into pieces of <= limit chars, times by length."""
    if len(text) <= limit:
        return [(start, end, text)]
    parts, cur = [], ""
    for w in re.split(r"(?<=[.!?¡¿,;:])\s+|\s+", text):
        if cur and len(cur) + 1 + len(w) > limit:
            parts.append(cur)
            cur = w
        else:
            cur = f"{cur} {w}".strip()
    if cur:
        parts.append(cur)
    total = sum(len(p) for p in parts)
    out, t = [], start
    for p in parts:
        d = (end - start) * len(p) / total
        out.append((t, t + d, p))
        t += d
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("datas")
    ap.add_argument("out")
    ap.add_argument("--lang", type=int, default=3)
    ap.add_argument("--model", default="large-v3")
    ap.add_argument("--device", default="cuda")
    ap.add_argument("--wavdir", default="")
    a = ap.parse_args()
    lang = LANG[a.lang]
    sp = None
    for d in os.listdir(a.datas):
        if d.lower() == "speeches":
            for f in os.listdir(os.path.join(a.datas, d)):
                if f.lower() == f"speech0{a.lang}.xa":
                    sp = os.path.join(a.datas, d, f)
    if not sp:
        sys.exit("speech file not found")
    raw = open(sp, "rb").read()
    from faster_whisper import WhisperModel
    model = WhisperModel(a.model, device=a.device, compute_type="float16" if a.device == "cuda" else "int8")
    lines, at = [], 0
    for k, size in enumerate(CLIPS[a.lang]):
        cid = k + 2
        pcm = decode_left(raw[at:at + size])
        at += size
        if a.wavdir:
            os.makedirs(a.wavdir, exist_ok=True)
            with wave.open(os.path.join(a.wavdir, f"clip{cid:02}.wav"), "wb") as w:
                w.setnchannels(1), w.setsampwidth(2), w.setframerate(44100), w.writeframes(pcm.tobytes())
        segs, _ = model.transcribe(to16k(pcm), language=lang, beam_size=5, best_of=5,
                                   condition_on_previous_text=False, initial_prompt=PROMPT[lang],
                                   vad_filter=True, vad_parameters={"min_silence_duration_ms": 350},
                                   temperature=[0.0, 0.2, 0.4, 0.6], no_speech_threshold=0.5)
        n = 0
        for sg in segs:
            text = " ".join(sg.text.split())
            if not text or sg.no_speech_prob > 0.8:
                continue
            for s0, s1, t in split_long(text, sg.start, sg.end):
                lines.append(f"{cid}\t{int(s0 * 1000)}\t{int(s1 * 1000)}\t{t}")
                n += 1
        print(f"clip {cid:2}: {size / 44100:6.1f} s, {n} lines", flush=True)
    with open(a.out, "w", encoding="utf-8", newline="\n") as f:
        f.write(f"# bbtime LiT subtitles, speech0{a.lang}.xa ({lang}), faster-whisper {a.model}\n")
        f.write("\n".join(lines) + "\n")
    print(a.out, len(lines), "lines")


if __name__ == "__main__":
    main()
