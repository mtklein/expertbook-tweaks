import sys
import numpy as np
import wave


def load(p):
    w = wave.open(p)
    a = np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16).astype(np.float64) / 32768
    return a.reshape(-1, w.getnchannels())


def removable(ref, mic, n=4096):
    m = 1 << int(np.floor(np.log2(len(ref))))
    c = np.fft.irfft(np.fft.rfft(mic[:m]) * np.conj(np.fft.rfft(ref[:m])))
    lag = int(np.argmax(np.abs(c)))
    lag = lag - m if lag > m // 2 else lag
    if lag > 0:
        ref, mic = ref[:len(ref) - lag], mic[lag:]
    elif lag < 0:
        ref, mic = ref[-lag:], mic[:len(mic) + lag]
    window = np.hanning(n)
    sxx = syy = 0
    sxy = 0
    for start in range(0, len(ref) - n, n // 8):
        x = np.fft.rfft(ref[start:start + n] * window)
        y = np.fft.rfft(mic[start:start + n] * window)
        sxx, syy, sxy = sxx + np.abs(x) ** 2, syy + np.abs(y) ** 2, sxy + np.conj(x) * y
    f = np.fft.rfftfreq(n, 1 / 48000)
    band = (f > 200) & (f < 6000)
    left = (syy - np.abs(sxy) ** 2 / (sxx + 1e-30))[band].sum()
    return 10 * np.log10(syy[band].sum() / left), lag / 48


def report(label, ref, mic, span):
    step = int(48000 * span)
    got = [removable(ref[i:i + step], mic[i:i + step]) for i in range(96000, min(len(ref), len(mic)) - step, step)]
    print("%-46s %4.1f dB removable (spans of %g s; lag %.1f to %.1f ms)" % (label, np.mean([g[0] for g in got]), span, min(g[1] for g in got), max(g[1] for g in got)))
