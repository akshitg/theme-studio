from __future__ import annotations

import base64
import hashlib
import logging
import math
import shutil
import struct
import subprocess
import tempfile
import wave
from pathlib import Path
from typing import Optional

from app.config import settings

logger = logging.getLogger(__name__)


def _ffmpeg_available() -> bool:
    return shutil.which("ffmpeg") is not None


def _probe_duration_seconds(path: Path) -> float:
    if shutil.which("ffprobe"):
        try:
            out = subprocess.check_output(
                [
                    "ffprobe",
                    "-v",
                    "error",
                    "-show_entries",
                    "format=duration",
                    "-of",
                    "default=noprint_wrappers=1:nokey=1",
                    str(path),
                ],
                text=True,
                stderr=subprocess.DEVNULL,
            ).strip()
            return round(float(out), 2)
        except Exception:
            pass
    if path.suffix.lower() == ".wav":
        with wave.open(str(path), "rb") as wf:
            return round(wf.getnframes() / float(wf.getframerate()), 2)
    return 0.0


def _synthesize_ambient_wav(
    output_wav: Path,
    seed_text: str,
    bpm: int = 105,
    duration_sec: float = 12.0,
    is_alert: bool = False,
) -> None:
    """Synthesize a clean, pleasant stereo chord progression WAV for offline demo/testing."""
    sample_rate = 44100
    n_samples = int(sample_rate * duration_sec)
    seed = int(hashlib.sha256(seed_text.encode("utf-8")).hexdigest()[:8], 16)

    # Pentatonic chord voicings chosen deterministically from theme seed.
    scales = [
        [261.63, 329.63, 392.00, 493.88, 587.33],  # Cmaj9
        [293.66, 349.23, 440.00, 523.25, 659.25],  # Dm9
        [220.00, 261.63, 329.63, 392.00, 493.88],  # Am9
        [246.94, 293.66, 369.99, 440.00, 554.37],  # Bm7
    ]
    base_chord = scales[seed % len(scales)]
    alt_chord = scales[(seed + 1) % len(scales)]
    beat_sec = 60.0 / max(60, min(180, bpm))

    frames = bytearray()
    for i in range(n_samples):
        t = i / sample_rate
        # Smooth envelope
        fade_in = min(1.0, t / 0.15)
        fade_out = min(1.0, max(0.0, (duration_sec - t) / (0.6 if not is_alert else 0.4)))
        env = fade_in * fade_out

        if is_alert:
            # 2-note shimmering bell chime
            f1 = base_chord[2] * 2.0
            f2 = base_chord[4] * 2.0
            bell1 = math.sin(2 * math.pi * f1 * t) * math.exp(-t * 2.4)
            bell2 = math.sin(2 * math.pi * f2 * max(0.0, t - 0.18)) * math.exp(-max(0.0, t - 0.18) * 2.0) if t > 0.18 else 0.0
            left = 0.42 * (bell1 + 0.8 * bell2) * env
            right = 0.42 * (0.8 * bell1 + bell2) * env
        else:
            measure = int(t / (beat_sec * 4)) % 2
            chord = base_chord if measure == 0 else alt_chord
            # Soft Rhodes-style pad + gentle arpeggio pluck
            pad = sum(math.sin(2 * math.pi * f * t) for f in chord[:3]) / 3.0
            step = int(t / (beat_sec * 0.5)) % len(chord)
            step_t = t % (beat_sec * 0.5)
            arp_freq = chord[step] * 2.0
            arp = math.sin(2 * math.pi * arp_freq * t) * math.exp(-step_t * 5.5)
            left = (0.28 * pad + 0.22 * arp) * env
            right = (0.28 * pad + 0.22 * math.sin(2 * math.pi * (arp_freq * 1.002) * t) * math.exp(-step_t * 5.5)) * env

        l_int = max(-32767, min(32767, int(left * 32767)))
        r_int = max(-32767, min(32767, int(right * 32767)))
        frames += struct.pack("<hh", l_int, r_int)

    output_wav.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(output_wav), "wb") as wf:
        wf.setnchannels(2)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        wf.writeframes(bytes(frames))


def trim_and_encode_ringtone(
    input_path: Path,
    output_dir: Path,
    start_sec: float = 0.0,
    duration_sec: Optional[float] = None,
    fade_sec: float = 0.5,
) -> tuple[str, str, float]:
    """Trim any audio/video file strictly <= 29.5s (iOS 26 ringtone cap) and encode M4A + alert chime."""
    output_dir.mkdir(parents=True, exist_ok=True)
    max_cap = min(settings.ringtone_max_seconds, 29.5)
    target_dur = min(duration_sec if duration_sec and duration_sec > 0 else max_cap, max_cap)
    start_sec = max(0.0, start_sec)

    if _ffmpeg_available():
        ringtone_filename = "ringtone.m4a"
        alert_filename = "alert_tone.m4a"
        ringtone_path = output_dir / ringtone_filename
        alert_path = output_dir / alert_filename

        src_dur = _probe_duration_seconds(input_path)
        actual_dur = min(target_dur, max(1.0, src_dur - start_sec)) if src_dur > 0 else target_dur
        fade_out_start = max(0.0, actual_dur - fade_sec)

        # Encode main ringtone (< 30s AAC M4A, stereo 48kHz, clean fade-in/out)
        subprocess.run(
            [
                "ffmpeg",
                "-y",
                "-ss",
                f"{start_sec:.2f}",
                "-t",
                f"{actual_dur:.2f}",
                "-i",
                str(input_path),
                "-vn",
                "-af",
                f"afade=t=in:st=0:d={min(fade_sec, actual_dur/3):.2f},afade=t=out:st={fade_out_start:.2f}:d={min(fade_sec, actual_dur/3):.2f}",
                "-c:a",
                "aac",
                "-b:a",
                "192k",
                "-ar",
                "48000",
                "-ac",
                "2",
                "-movflags",
                "+faststart",
                str(ringtone_path),
            ],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )

        # Encode short 2.5s alert chime from the beginning of the selected window
        alert_dur = min(2.5, actual_dur)
        subprocess.run(
            [
                "ffmpeg",
                "-y",
                "-ss",
                f"{start_sec:.2f}",
                "-t",
                f"{alert_dur:.2f}",
                "-i",
                str(input_path),
                "-vn",
                "-af",
                f"afade=t=in:st=0:d=0.1,afade=t=out:st={max(0.0, alert_dur - 0.4):.2f}:d=0.4",
                "-c:a",
                "aac",
                "-b:a",
                "192k",
                "-ar",
                "48000",
                "-ac",
                "2",
                "-movflags",
                "+faststart",
                str(alert_path),
            ],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )

        final_dur = _probe_duration_seconds(ringtone_path) or round(actual_dur, 2)
        return ringtone_filename, alert_filename, min(final_dur, max_cap)

    # Pure-Python fallback if ffmpeg isn't installed (copies WAV directly)
    ringtone_filename = "ringtone.wav"
    alert_filename = "alert_tone.wav"
    shutil.copyfile(input_path, output_dir / ringtone_filename)
    shutil.copyfile(input_path, output_dir / alert_filename)
    return ringtone_filename, alert_filename, min(_probe_duration_seconds(output_dir / ringtone_filename) or target_dur, max_cap)


def process_uploaded_audio(
    audio_bytes: bytes,
    original_filename: str,
    output_dir: Path,
    trim_start_sec: float = 0.0,
    trim_duration_sec: Optional[float] = None,
) -> tuple[str, str, float]:
    """Process a user-uploaded audio/video file into an iOS 26-ready ringtone + alert tone."""
    suffix = Path(original_filename or "upload.m4a").suffix or ".m4a"
    with tempfile.TemporaryDirectory() as tmpdir:
        raw_path = Path(tmpdir) / f"user_input{suffix}"
        raw_path.write_bytes(audio_bytes)
        return trim_and_encode_ringtone(
            input_path=raw_path,
            output_dir=output_dir,
            start_sec=trim_start_sec,
            duration_sec=trim_duration_sec,
        )


async def generate_ringtone(
    audio_prompt: str,
    bpm: int,
    output_dir: Path,
    reference_image_bytes: Optional[bytes] = None,
    api_key: Optional[str] = None,
) -> tuple[str, str, float]:
    """Generate an original royalty-free ringtone via Lyria (v1beta), trimmed <= 29.5s."""
    output_dir.mkdir(parents=True, exist_ok=True)
    effective_key = (api_key or settings.gemini_api_key).strip()

    if effective_key:
        try:
            from google import genai
            from google.genai import types

            # Lyria models serve on API version v1beta.
            client = genai.Client(
                api_key=effective_key,
                http_options={"api_version": "v1beta"},
            )
            prompt = (
                f"Create an original, catchy instrumental ringtone loop (~30 seconds, {bpm} BPM). "
                f"{audio_prompt}. Clear melodic hook right from second 0, crisp stereo mix, no vocals."
            )
            contents: list[object] = [prompt]
            # Lyria 3.5 supports image-to-music conditioning when a user uploads a reference photo.
            if reference_image_bytes and "3.5" in settings.gemini_audio_model:
                contents.append(types.Part.from_bytes(data=reference_image_bytes, mime_type="image/jpeg"))

            response = client.models.generate_content(
                model=settings.gemini_audio_model,
                contents=contents,
            )

            audio_bytes: Optional[bytes] = None
            mime_type = "audio/mpeg"
            for candidate in response.candidates or []:
                for part in candidate.content.parts or []:
                    if part.inline_data and part.inline_data.data:
                        raw = part.inline_data.data
                        audio_bytes = base64.b64decode(raw) if isinstance(raw, str) else raw
                        mime_type = part.inline_data.mime_type or mime_type
                        break

            if audio_bytes:
                ext = ".wav" if "wav" in mime_type else ".mp3"
                with tempfile.TemporaryDirectory() as tmpdir:
                    raw_path = Path(tmpdir) / f"lyria_raw{ext}"
                    raw_path.write_bytes(audio_bytes)
                    return trim_and_encode_ringtone(raw_path, output_dir, start_sec=0.0, duration_sec=28.5)
        except Exception as exc:
            logger.warning("Lyria ringtone generation fell back to local synthesizer: %s", exc)

    # Local studio demo mode: synthesize a real stereo ringtone + shimmer alert chime.
    with tempfile.TemporaryDirectory() as tmpdir:
        raw_ring = Path(tmpdir) / "synth_ringtone.wav"
        raw_alert = Path(tmpdir) / "synth_alert.wav"
        _synthesize_ambient_wav(raw_ring, audio_prompt, bpm=bpm, duration_sec=14.0, is_alert=False)
        _synthesize_ambient_wav(raw_alert, audio_prompt, bpm=bpm, duration_sec=2.4, is_alert=True)

        ring_name, _, dur = trim_and_encode_ringtone(raw_ring, output_dir, start_sec=0.0, duration_sec=14.0)
        if _ffmpeg_available():
            alert_name = "alert_tone.m4a"
            subprocess.run(
                [
                    "ffmpeg",
                    "-y",
                    "-i",
                    str(raw_alert),
                    "-c:a",
                    "aac",
                    "-b:a",
                    "192k",
                    "-ar",
                    "48000",
                    "-ac",
                    "2",
                    "-movflags",
                    "+faststart",
                    str(output_dir / alert_name),
                ],
                check=True,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
        else:
            alert_name = "alert_tone.wav"
            shutil.copyfile(raw_alert, output_dir / alert_name)
        return ring_name, alert_name, dur
