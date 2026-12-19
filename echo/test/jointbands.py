import sys
import numpy as np
import wave


def load(p):
    w = wave.open(p)
    return np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16).astype(np.float64) / 32768


def parts(far, near, y, n=16384):
    window = np.hanning(n)
    s11 = s22 = syy = 0
    s12 = s1y = s2y = 0
    for start in range(0, min(len(far), len(near), len(y)) - n, n // 4):
        a = np.fft.rfft(far[start:start + n] * window)
        b = np.fft.rfft(near[start:start + n] * window)
        c = np.fft.rfft(y[start:start + n] * window)
        s11, s22, syy = s11 + np.abs(a) ** 2, s22 + np.abs(b) ** 2, syy + np.abs(c) ** 2
        s12, s1y, s2y = s12 + np.conj(a) * b, s1y + np.conj(a) * c, s2y + np.conj(b) * c
    det = s11 * s22 - np.abs(s12) ** 2 + 1e-30
    h1 = (s22 * s1y - s12 * s2y) / det
    h2 = (s11 * s2y - np.conj(s12) * s1y) / det
    video, voice = np.abs(h1) ** 2 * s11, np.abs(h2) ** 2 * s22
    return video, voice, np.maximum(syy - video - voice, 1e-30)


def lag(x, y, most=48000):
    n = min(len(x), len(y))
    c = np.fft.irfft(np.conj(np.fft.rfft(x[:n], 2 * n)) * np.fft.rfft(y[:n], 2 * n))
    return int(np.argmax(np.abs(np.concatenate([c[-most:], c[:most]])))) - most


def late(x, by):
    return np.concatenate([np.zeros(by), x]) if by >= 0 else x[-by:]


far, near, raw, proc = (load(p)[96000:] for p in sys.argv[1:5])
video_lag, voice_lag = lag(far, raw), lag(near, raw)
chain = lag(near, proc) - voice_lag
f = np.fft.rfftfreq(16384, 1 / 48000)
r = parts(late(far, video_lag), late(near, voice_lag), raw)
p = parts(late(far, video_lag + chain), late(near, voice_lag + chain), proc)
db = lambda x: 10 * np.log10(x + 1e-30)
print("band          raw: voice-video  voice-rest | processed: voice-video  voice-rest | video removed")
for lo, hi in ((80, 150), (150, 300), (300, 1000), (1000, 3000), (3000, 7000), (150, 7000)):
    b = (f >= lo) & (f < hi)
    rv, rn, rr = r[0][b].sum(), r[1][b].sum(), r[2][b].sum()
    pv, pn, pr = p[0][b].sum(), p[1][b].sum(), p[2][b].sum()
    print("%5d-%-5d Hz        %+5.0f        %+5.0f |             %+5.0f        %+5.0f |   %5.0f" % (lo, hi, db(rn) - db(rv), db(rn) - db(rr), db(pn) - db(pv), db(pn) - db(pr), (db(rv) - db(rn)) - (db(pv) - db(pn))))
