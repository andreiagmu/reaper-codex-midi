"""Local analysis for the REAPER panel. Only musical measurements leave this module."""
from pathlib import Path
import shutil
import struct
import subprocess
import threading

import numpy as np

RATE = 12000
HOP = 120  # 10 ms
NAMES = "C C# D D# E F F# G G# A A# B".split()
FORMATS = ".wav .wave .mp3 .flac .m4a .ogg .aif .aiff .opus .aac .wma .wv".split()


def ffmpeg_input(path, start):
    if path.suffix.lower() not in FORMATS:
        raise ValueError("Choose an audio file such as WAV, MP3, FLAC or M4A.")
    if not path.is_absolute() or not path.is_file():
        raise ValueError("Reference unavailable. Choose the file again.")
    ffmpeg = shutil.which("ffmpeg.exe")
    if not ffmpeg:
        ffmpeg = next(Path("C:/Programas/FFmpeg").glob("*/bin/ffmpeg.exe"), None)
    if not ffmpeg:
        raise ValueError("Install FFmpeg or add it to PATH to read audio.")
    return [str(ffmpeg), "-nostdin", "-v", "error", "-protocol_whitelist", "file,pipe",
            "-ss", str(start), "-i", str(path), "-map", "0:a:0"]


def waveform(path, cancel):
    """Stream both channels into at most 8192 pairs of negative/positive peaks."""
    args = ffmpeg_input(path, 0) + ["-ac", "2", "-ar", str(RATE), "-f", "s16le", "pipe:1"]
    peaks = np.empty((0, 2), dtype=np.int32)
    frames, stride = 0, 8
    with subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          creationflags=subprocess.CREATE_NO_WINDOW) as proc:
        timeout = threading.Timer(28, proc.kill)
        timeout.start()
        try:
            while raw := proc.stdout.read(65536 * 4):
                if cancel.exists():
                    raise ValueError("Waveform cancelled.")
                block = np.frombuffer(raw, dtype="<i2").astype(np.int32)
                frames += len(block)//2
                # Completed blocks are aligned to every stride up to 65536.
                # Only the final partial bin needs padding.
                pad = -len(block) % (2*stride)
                if pad:
                    block = np.pad(block, (0, pad))
                bins = block.reshape(-1, 2*stride)
                pair = np.stack((-bins.min(axis=1), bins.max(axis=1)), axis=1)
                peaks = np.concatenate((peaks, pair))
                while len(peaks) > 8192:
                    if len(peaks) % 2:
                        peaks = np.pad(peaks, ((0,1),(0,0)))
                    peaks = peaks.reshape(-1, 2, 2).max(axis=1)
                    stride *= 2
                if stride > 65536:
                    raise ValueError("Use a shorter file to display the waveform.")
            if proc.wait() or not frames:
                raise ValueError("Waveform unavailable. Try a shorter WAV file.")
        finally:
            timeout.cancel()
            if proc.poll() is None:
                proc.kill()
    peaks = np.maximum(peaks, 0)
    scaled = np.rint(peaks * (255 / max(1, peaks.max()))).astype(np.uint8)
    return f"OK\n{frames} {RATE} {stride}\n{scaled.tobytes().hex()}\n"


def decode(path, start, seconds, rate=RATE):
    args = ffmpeg_input(path, start) + ["-t", str(seconds), "-ac", "1", "-ar", str(rate),
                                        "-f", "f32le", "pipe:1"]
    try:
        process = subprocess.run(args, capture_output=True, timeout=18,
                                 creationflags=subprocess.CREATE_NO_WINDOW)
    except subprocess.TimeoutExpired:
        raise ValueError("Decoding timed out. Try a local WAV excerpt.") from None
    if process.returncode:
        raise ValueError("Couldn't decode this file. Try exporting a WAV excerpt.")
    y = np.frombuffer(process.stdout, dtype="<f4").astype(float)
    if len(y) < rate * .25:
        raise ValueError("Too little audio here. Move Start earlier or choose a longer clip.")
    y -= y.mean()
    peak = np.max(np.abs(y))
    if not np.isfinite(peak) or peak < 1e-5:
        raise ValueError("This section is silent. Try another start time.")
    return y / peak


def melody(y):
    # YIN difference function on a fixed window. Batch to bound memory on long clips.
    frames = np.lib.stride_tricks.sliding_window_view(y, 720)[::HOP]
    power = np.mean(frames**2, axis=1)
    gate = max(1e-7, np.percentile(power, 95) * .003)
    pitches = np.full(len(frames), -1.)
    lags = np.arange(1, 181)
    for i in range(0, len(frames), 256):
        f = frames[i:i+256]
        energy = np.cumsum(f*f, axis=1)
        first = np.fft.rfft(f[:, :540], n=1024)
        corr = np.fft.irfft(first.conj() * np.fft.rfft(f, n=1024))[:, 1:181]
        diff = energy[:, 539:540] + energy[:, 540:] - energy[:, :180] - 2*corr
        norm = diff * lags / np.maximum(np.cumsum(diff, axis=1), 1e-10)
        for k, row in enumerate(norm, i):
            if power[k] < gate:
                continue
            minima = np.flatnonzero((row[1:-1] <= row[:-2]) & (row[1:-1] < row[2:])
                                     & (row[1:-1] < .23)) + 1
            valid = minima[minima >= 10]
            if valid.size:
                j = valid[0]
                a, b, c = row[j-1:j+2]
                lag = j+1 + .5*(a-c)/max(a+c-2*b, 1e-12)
                pitches[k] = 69 + 12*np.log2(RATE/lag/440)
    smooth = np.median(np.lib.stride_tricks.sliding_window_view(np.pad(pitches, 3, mode="edge"), 7), axis=1)
    notes = []
    i = 0
    while i < len(smooth):
        if smooth[i] < 0:
            i += 1
            continue
        j = i+1
        while j < len(smooth) and abs(smooth[j]-np.median(smooth[max(i, j-25):j])) < .85:
            j += 1
        if j-i >= 7:
            pitch = int(round(np.median(smooth[i:j])))
            if notes and notes[-1][2] == pitch and i-notes[-1][1] < 6:
                notes[-1][1] = j
            else:
                notes.append([i, j, pitch])
        i = j
    if not notes or sum(b-a for a,b,_ in notes) < len(frames)*.045:
        raise ValueError("No clear melody. Try solo humming, a shorter excerpt or Mix.")
    def name(p):
        return NAMES[p%12] + str(p//12-1)
    preview = " ".join(name(p) for _,_,p in notes[:7]) + (" ..." if len(notes)>7 else "")
    rows = [f"{(a+3)/100:.2f} {(b-a)/100:.2f} {p}" for a,b,p in notes[:160]]
    return preview, ("Solo melody estimate. Adapt the contour, intervals and phrasing to the "
                     "target key, register, tempo and length as directed. Ignore pitch glitches.\n"
                     "Excerpt start seconds, duration seconds, MIDI pitch (first 160 events max):\n"
                     + "\n".join(rows))


def rhythm(flux):
    flux = np.maximum(flux-np.median(flux), 0)
    flux = np.convolve(flux, [.25, .5, .25], mode="same")
    peaks = np.flatnonzero((flux[1:-1] > flux[:-2]) & (flux[1:-1] >= flux[2:])
                           & (flux[1:-1] > np.percentile(flux, 95)*.5)) + 1
    hits = []
    for p in peaks:
        if not hits or p-hits[-1] >= 8:
            hits.append(p)
        elif flux[p] > flux[hits[-1]]:
            hits[-1] = p
    tempo = "pulse unclear"
    if len(flux) >= 350 and len(hits) >= 5:
        z = flux - flux.mean()
        ac = np.correlate(z,z,"full")[len(z)-1:] / max(z@z, 1e-10)
        bpm = np.arange(56, 201)
        periods = 6000/bpm
        def at(multiple):
            return np.interp(periods*multiple, np.arange(len(ac)), ac)
        scores = at(1) + .45*at(2) + .25*at(3) + .2*at(4)
        # Prefer a moderate beat over busy eighth notes when both fit.
        scores *= np.exp(-.7*np.log(bpm/108)**2)
        best = np.argmax(scores)
        if at(1)[best] > .16:
            tempo = f"~{bpm[best]} BPM"
    return tempo, hits


def mix(y):
    frames = np.lib.stride_tricks.sliding_window_view(y, 1200)[::HOP]
    window = np.hanning(1200)
    freq = np.fft.rfftfreq(2048, 1/RATE)
    # Weight local spectral peaks to limit the influence of unpitched noise.
    bins = np.flatnonzero((freq >= 60) & (freq <= 1600))
    chroma = np.zeros((len(frames), 12))
    bands = []
    envelope = []
    for i in range(0, len(frames), 128):
        mag = np.abs(np.fft.rfft(frames[i:i+128]*window, n=2048))
        bands.append(np.stack([np.sum(mag[:, (freq>=a)&(freq<b)]**2, axis=1)
                               for a,b in [(0,200),(200,2000),(2000,6001)]], axis=1))
        envelope.append(np.log1p(mag[:, ::3]))
        row, idx = np.where((mag[:,bins]>mag[:,bins-1]) & (mag[:,bins]>=mag[:,bins+1])
                            & (mag[:,bins] > .10*mag.max(axis=1, keepdims=True)))
        k = bins[idx]
        a,b,c = mag[row,k-1],mag[row,k],mag[row,k+1]
        hz = (k+.5*(c-a)/np.maximum(2*b-a-c, 1e-9))*RATE/2048
        pc = np.rint(69+12*np.log2(hz/440)).astype(int)%12
        np.add.at(chroma, (row+i,pc), b)
    bands = np.concatenate(bands)
    level = 10*np.log10(bands.sum(axis=1)+1e-9)
    active = level[level>level.max()-42]
    dynamics = np.percentile(active,90)-np.percentile(active,10)
    low,mid,high = 100*bands.sum(axis=0)/bands.sum()
    flux = np.maximum(0,np.diff(np.concatenate(envelope),axis=0)).sum(axis=1)
    tempo, hits = rhythm(flux)
    def strongest(block, count):
        weights = block.sum(axis=0)
        return " ".join(NAMES[k] for k in weights.argsort()[::-1][:count]
                        if weights[k] > .23*weights.max()) or "-"
    profile = strongest(chroma,5)
    progression = " | ".join(strongest(chroma[i:i+100],3) for i in range(0,len(chroma),100))
    attacks = " ".join(f"{(p+5)/100:.2f}" for p in hits[:40])
    return f"{tempo}  /  {profile}", (
        "Full mix estimates. Use the feel, rhythm and harmonic color to write original material. "
        "Fit the target harmony and meter. Pulse may be half or double time.\n"
        f"Prominent pitch classes per second, strongest first (may include overtones): {progression}\n"
        f"Strong attacks per second {len(hits)*RATE/len(y):.1f}. First attacks in excerpt seconds: {attacks}\n"
        f"Energy low/mid/high (<200, 200-2000, 2000-6000 Hz) {low:.1f}/{mid:.1f}/{high:.1f}%. "
        f"Typical loudness range {dynamics:.1f} dB.")


def recorded_events(path, start, duration):
    """Read only the bounded numeric extension on recorder-generated PCM WAVs."""
    if path.suffix.lower() != ".wav" or not path.is_absolute() or not path.is_file():
        return None
    with path.open("rb") as f:
        header = f.read(44)
        if (len(header) != 44 or header[:4] != b"RIFF" or header[8:16] != b"WAVEfmt "
                or header[36:40] != b"data"):
            return None
        size, = struct.unpack_from("<I", header, 40)
        if size > 60*24000*2:
            return None
        f.seek(44 + size)
        if f.read(4) != b"cmN1":
            return None
        chunk = f.read(4)
        if len(chunk) != 4:
            return None
        length, = struct.unpack("<I", chunk)
        if not length or length % 6 or length > 2048*6:
            return None
        raw = f.read(length)
        if len(raw) != length:
            return None
    left, right = round(start*1000), round((start+duration)*1000)
    events = []
    for a,b,k,v in struct.iter_unpack("<HHBB", raw):
        if not (0 <= a < b <= 60000 and k <= 127 and 0 < v <= 127):
            return None
        a,b = max(left,a), min(right,b)
        if a < b:
            events.append((a-left,b-left,k,v))
    return events


def recorded_notes(path, start, duration):
    events = recorded_events(path, start, duration)
    if events is None:
        return None
    rows, pitches = [], []
    for a,b,k,v in events:
        rows.append(f"{a} {b-a} {k} {v}")
        pitches.append(NAMES[k%12] + str(k//12-1))
    if not rows:
        raise ValueError("No recorded MIDI notes here. Select part of the performance.")
    preview = " ".join(pitches[:7]) + (" ..." if len(rows)>7 else "")
    summary = f"MIDI  /  {len(rows)} notes  /  {preview}"
    detail = ("Recorded MIDI performance. Preserve intentional timing, dynamics and chords as directed. "
              "Rows are excerpt start ms, duration ms, MIDI pitch, velocity (first 160 notes).\n"
              + "\n".join(rows[:160]))
    return f"OK\n{summary}\n{detail}\n"


def analyze(data):
    mode, start, duration, path = data.split("\n", 3)
    start, duration = float(start), float(duration)
    if mode not in ("mix", "melody") or not 0 <= start <= 86400 or not .25 <= duration <= 60:
        raise ValueError("Invalid reference settings.")
    if mode == "melody":
        exact = recorded_notes(Path(path), start, duration)
        if exact is not None:
            return exact
    y = decode(Path(path), start, duration)
    preview, detail = (melody if mode=="melody" else mix)(y)
    return f"OK\n{len(y)/RATE:.2f}s  /  {preview}\n{detail}\n"
