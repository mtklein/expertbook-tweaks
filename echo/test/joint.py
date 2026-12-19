import sys
import numpy as np
import wave


def load(p):
    w = wave.open(p)
    return np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16).astype(np.float64) / 32768


def parts(far, near, y, n=16384):
    window = np.hanning(n)
    s11 = s22 = 0
    s12 = s1y = s2y = 0
    for start in range(0, min(len(far), len(near), len(y)) - n, n // 4):
        a = np.fft.rfft(far[start:start + n] * window)
        b = np.fft.rfft(near[start:start + n] * window)
        c = np.fft.rfft(y[start:start + n] * window)
        s11 = s11 + np.abs(a) ** 2
        s22 = s22 + np.abs(b) ** 2
        s12 = s12 + np.conj(a) * b
        s1y = s1y + np.conj(a) * c
        s2y = s2y + np.conj(b) * c
    det = s11 * s22 - np.abs(s12) ** 2 + 1e-30
    h1 = (s22 * s1y - s12 * s2y) / det
    h2 = (s11 * s2y - np.conj(s12) * s1y) / det
    f = np.fft.rfftfreq(n, 1 / 48000)
    band = (f > 150) & (f < 7000)
    return 10 * np.log10((np.abs(h1) ** 2 * s11)[band].sum() + 1e-30), 10 * np.log10((np.abs(h2) ** 2 * s22)[band].sum() + 1e-30)


def lag(x, y, most=48000):
    n = min(len(x), len(y))
    c = np.fft.irfft(np.conj(np.fft.rfft(x[:n], 2 * n)) * np.fft.rfft(y[:n], 2 * n))
    return int(np.argmax(np.abs(np.concatenate([c[-most:], c[:most]])))) - most


def late(x, by):
    return np.concatenate([np.zeros(by), x]) if by >= 0 else x[-by:]


far, near, raw, proc = (load(p)[96000:] for p in sys.argv[1:5])
video_lag, voice_lag = lag(far, raw), lag(near, raw)
chain = lag(near, proc) - voice_lag
video_raw, voice_raw = parts(late(far, video_lag), late(near, voice_lag), raw)
video_proc, voice_proc = parts(late(far, video_lag + chain), late(near, voice_lag + chain), proc)
print("delay to the microphone: video %.0f ms, voice %.0f ms; through the chain %+.0f ms" % (video_lag / 48, voice_lag / 48, chain / 48))
print("raw microphone: voice %+.0f dB against the video" % (voice_raw - video_raw))
print("processed: voice %+.0f dB against the video; video down %.0f dB, voice changed %+.0f dB" % (
    voice_proc - video_proc, video_raw - video_proc, voice_proc - voice_raw))
