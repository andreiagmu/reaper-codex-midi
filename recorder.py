"""Local one-shot recorder for Codex MIDI. No connection to the generation worker."""
import ctypes as c
import math
from pathlib import Path
import re
import struct
import sys
import time
import wave
from contextlib import contextmanager

ROOT = Path(__file__).resolve().parent
LIMIT = 60
UINT, WORD, HANDLE = c.c_uint32, c.c_uint16, c.c_void_p
win = c.WinDLL("winmm", use_last_error=True)


class Caps(c.Structure):
    _fields_ = [("vendor", WORD), ("product", WORD), ("version", UINT),
                ("name", c.c_wchar * 32), ("formats", UINT), ("channels", WORD), ("reserved", WORD)]


class Format(c.Structure):
    _pack_ = 1
    _fields_ = [("tag", WORD), ("channels", WORD), ("rate", UINT), ("bytes", UINT),
                ("align", WORD), ("bits", WORD), ("extra", WORD)]


class Header(c.Structure):
    _fields_ = [("data", HANDLE), ("size", UINT), ("used", UINT), ("user", c.c_size_t),
                ("flags", UINT), ("loops", UINT), ("next", HANDLE), ("reserved", c.c_size_t)]


win.waveInOpen.argtypes = [c.POINTER(HANDLE), UINT, c.POINTER(Format), c.c_size_t, c.c_size_t, UINT]
win.waveInGetDevCapsW.argtypes = [c.c_size_t, c.POINTER(Caps), UINT]
for fn in (win.waveInPrepareHeader, win.waveInUnprepareHeader, win.waveInAddBuffer):
    fn.argtypes = [HANDLE, c.POINTER(Header), UINT]
for fn in (win.waveInStart, win.waveInReset, win.waveInClose):
    fn.argtypes = [HANDLE]


def devices():
    result = {}
    for i in range(win.waveInGetNumDevs()):
        caps = Caps()
        if not win.waveInGetDevCapsW(i, c.byref(caps), c.sizeof(caps)):
            result[i] = " ".join(caps.name.split())
    return result


def checked(code):
    if code:
        raise ValueError("Audio input stopped responding. Check the device or choose another input.")


@contextmanager
def microphone(index):
    """Poll a ring of 40 ms PCM buffers. Reset returns every buffer before freeing it."""
    h = HANDLE()
    if index < -1 or (index != -1 and index not in devices()):
        raise ValueError("That input is no longer connected. Reopen Record to refresh devices.")
    for rate in (48000, 44100, 16000):
        fmt = Format(1, 1, rate, rate*2, 2, 16, 0)
        if not win.waveInOpen(c.byref(h), index, c.byref(fmt), 0, 0, 0):
            break
    else:
        raise ValueError("Can't open input. Check Windows microphone access, close exclusive audio apps or try another device.")
    buffers = []
    try:
        for _ in range(16):
            raw = c.create_string_buffer(rate//25*2)
            header = Header(c.addressof(raw), c.sizeof(raw))
            checked(win.waveInPrepareHeader(h, c.byref(header), c.sizeof(header)))
            buffers.append((raw, header))
            checked(win.waveInAddBuffer(h, c.byref(header), c.sizeof(header)))
        cursor = 0

        def read(final=False):
            nonlocal cursor
            if final:
                checked(win.waveInReset(h))
            parts = []
            for _ in buffers:
                raw, hdr = buffers[cursor]
                if not hdr.flags & 1:  # WHDR_DONE
                    break
                parts.append(raw.raw[:hdr.used])
                if not final:
                    hdr.used = 0
                    checked(win.waveInAddBuffer(h, c.byref(hdr), c.sizeof(hdr)))
                cursor = (cursor+1) % len(buffers)
            return b"".join(parts)

        checked(win.waveInStart(h))
        yield rate, read
    finally:
        win.waveInReset(h)
        for _, header in buffers:
            win.waveInUnprepareHeader(h, c.byref(header), c.sizeof(header))
        win.waveInClose(h)


def publish(path, text):
    tmp = path.with_suffix(".tmp")
    tmp.write_text(text, encoding="utf-8")
    for retry in range(10):
        try:
            tmp.replace(path)
            return
        except PermissionError:
            time.sleep(.005)
    raise ValueError("Could not update recorder status.")


def active(job):
    return (not (job/"cancel").exists() and (job/"live").exists()
            and time.time() - (job/"live").stat().st_mtime < 3)


def record(job, index):
    import numpy as np
    data = bytearray()
    if not active(job):
        return
    with microphone(index) as (rate, read):
        last = started = time.monotonic()
        publish(job/"meter", "0 0")
        maximum = 2 * rate * LIMIT
        while active(job):
            now = time.monotonic()
            done = (job/"stop").exists() or now-started >= LIMIT or len(data) >= maximum
            part = read(done)
            if part:
                data.extend(part[:maximum-len(data)])
                last = now
                peak = np.max(np.abs(np.frombuffer(part, "<i2").astype(np.int32))) / 32768
                publish(job/"meter", f"{len(data)*500//rate} {round(peak*10000)}")
            if done:
                break
            if now-last > 3:
                raise ValueError("No audio buffers received. Try another input.")
            time.sleep(.012)
        else:
            return
    if len(data) < rate//2:
        raise ValueError("Record at least a quarter of a second.")
    if np.abs(np.frombuffer(data, "<i2").astype(np.int32)).max() < 2:
        raise ValueError("The input was silent. Check the microphone or choose another device.")
    # Pad the tail to a whole hundredth, matching the panel's selection precision.
    data.extend(bytes((-len(data)) % (rate//50)))
    save(job, rate, data)


def save(job, rate, data, events=b""):
    path = job/"clip.wav"
    with wave.open(str(path), "wb") as wav:
        wav.setparams((1, 2, rate, 0, "NONE", ""))
        wav.writeframes(data)
    if events:
        # A private RIFF chunk keeps the exact notes with their portable audio preview.
        with path.open("r+b") as f:
            f.seek(0, 2)
            f.write(struct.pack("<4sI", b"cmN1", len(events)) + events)
            length = f.tell()
            f.seek(4)
            f.write(struct.pack("<I", length-8))


def render(job, rows):
    import numpy as np
    notes = [tuple(map(int, row.split())) for row in rows]
    if not 1 <= len(notes) <= 2048:
        raise ValueError("Play between 1 and 2048 notes.")
    rate = 24000
    end = max(row[1] for row in notes)
    if not 0 < end <= LIMIT*1000:
        raise ValueError("Invalid recording length.")
    seconds = min(LIMIT, max(.25, math.ceil((end+120)/10)/100))
    signal = np.zeros(round(seconds*rate))
    events = bytearray()
    for a, b, pitch, velocity in notes:
        if not (0 <= a < b <= end and 0 <= pitch <= 127 and 1 <= velocity <= 127):
            raise ValueError("Invalid MIDI note.")
        if (job/"cancel").exists():
            return
        events.extend(struct.pack("<HHBB", a, b, pitch, velocity))
        start, stop = a*24, min(len(signal), (b+105)*24)
        t = np.arange(stop-start)/rate
        hz = 440*2**((pitch-69)/12)
        angle = 2*np.pi*hz*t
        tone = np.sin(angle)
        if hz*2 < rate/2:
            tone += .26*np.exp(-3*t)*np.sin(2*angle)
        if hz*3 < rate/2:
            tone += .10*np.exp(-5*t)*np.sin(3*angle)
        envelope = np.minimum(1, t/.005)*(.36+.64*np.exp(-2*t))
        release = np.exp(-46*np.maximum(0, t-(b-a)/1000))
        signal[start:stop] += (velocity/127)**.8 * tone * envelope * release
    signal[-240:] *= np.linspace(1, 0, 240)
    signal *= 23500/max(.3, np.max(abs(signal)))
    save(job, rate, signal.astype("<i2").tobytes(), events)


def run(job):
    rows = (job/"command").read_text(encoding="utf-8").splitlines()
    if rows[0] == "list":
        return "LIST\n" + "".join(f"{i} {name}\n" for i, name in devices().items())
    if rows[0] == "mic":
        record(job, int(rows[1]))
    elif rows[0] == "midi":
        render(job, rows[1:])
    else:
        raise ValueError("Unknown recording mode.")
    if not (job/"clip.wav").exists():
        raise ValueError("Recording stopped because the panel closed or stopped responding.")
    return "OK"


def main(job):
    try:
        result = run(job)
    except ValueError as exc:
        result = "ERROR\n" + str(exc)
    except Exception as exc:
        result = f"ERROR\nRecorder failed ({type(exc).__name__}). Check the device and available disk space."
    if (job/"cancel").exists():
        for name in ("meter", "command", "live", "cancel", "clip.wav", "stop", "meter.tmp"):
            (job/name).unlink(missing_ok=True)
        try:
            job.rmdir()
        except OSError:
            pass
    else:
        publish(job/"result", result)


if __name__ == "__main__":
    token = sys.argv[1]
    if not re.fullmatch("[a-fA-F0-9]{32}", token):
        sys.exit(2)
    main(ROOT/"jobs"/token)
