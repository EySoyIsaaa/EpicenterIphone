"""Generate an original, unencrypted HLS positive control for Fusion Lab."""
import json
import math
from pathlib import Path
import shutil
import struct
import subprocess
import wave

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / ".dev-build" / "pcm-hls"
RATE = 48000


def main():
    ffmpeg = shutil.which("ffmpeg")
    ffprobe = shutil.which("ffprobe")
    if not ffmpeg or not ffprobe:
        raise SystemExit("Install ffmpeg and ffprobe to generate the HLS fixture.")
    OUT.mkdir(parents=True, exist_ok=True)
    signal = bytearray()
    for i in range(2 * RATE):
        angle = 2 * math.pi * i / RATE
        tone = 0.15 * math.sin(84 * angle) + 0.035 * math.sin(168 * angle)
        reference = 0.025 * math.sin(660 * angle)
        signal += struct.pack("<hh", round(32767 * (tone + reference)), round(32767 * (tone - reference)))
    with wave.open(str(OUT / "control.wav"), "wb") as f:
        f.setparams((2, 2, RATE, 0, "NONE", "not compressed"))
        f.writeframes(signal * 15)
    subprocess.run([ffmpeg, "-hide_banner", "-loglevel", "error", "-y", "-i", "control.wav",
                    "-c:a", "aac", "-b:a", "192k", "-f", "hls", "-hls_time", "2",
                    "-hls_playlist_type", "vod", "-hls_segment_type", "fmp4", "control.m3u8"],
                   cwd=OUT, check=True)
    playlist = (OUT / "control.m3u8").read_text(encoding="utf8")
    if "#EXT-X-KEY" in playlist or "#EXT-X-SESSION-KEY" in playlist:
        raise SystemExit("Unexpected encryption in the positive control")
    result = subprocess.check_output([ffprobe, "-v", "error", "-show_entries",
                                      "stream=codec_name,sample_rate,channels:format=duration",
                                      "-of", "json", "control.m3u8"], cwd=OUT, text=True)
    audio = json.loads(result)["streams"][0]
    assert (audio["codec_name"], audio["sample_rate"], audio["channels"]) == ("aac", "48000", 2)
    subprocess.run([ffmpeg, "-hide_banner", "-v", "error", "-xerror", "-i", "control.m3u8",
                    "-map", "0:a:0", "-f", "null", "-"], cwd=OUT, check=True)
    print(result)
    print(OUT / "control.m3u8")


if __name__ == "__main__":
    main()
