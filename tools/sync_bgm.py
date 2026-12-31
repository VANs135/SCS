#!/usr/bin/env python3
"""把「E:\\Project_SCS\\音频\\歌单」同步成游戏内 BGM 资源。

歌单按阵营分文件夹，代码侧只认 `assets/audio/bgm/<pool>/` 这套目录：

    歌单/菜单      -> assets/audio/bgm/menu/
    歌单/德军      -> assets/audio/bgm/axis/
    歌单/盟军      -> assets/audio/bgm/allied/
    歌单/苏军      -> assets/audio/bgm/soviet/
    歌单/FJ德军    -> assets/audio/bgm/fj_axis/
    歌单/INS盟军   -> assets/audio/bgm/ins_allied/

Godot 只认 ogg/mp3/wav，源文件是 m4a(AAC)，所以统一转成 Ogg Vorbis（q5）。
文件名保持中文原名，玩家看歌单文件夹和游戏里的曲目一一对应。
源文件比目标新时才重转；`--force` 强制全量重转。
"""

from __future__ import annotations

import argparse
import subprocess
import sys
from pathlib import Path

SOURCE = Path(r"E:\Project_SCS\音频\歌单")
TARGET = Path(__file__).resolve().parent.parent / "assets" / "audio" / "bgm"
POOLS = {
    "菜单": "menu",
    "德军": "axis",
    "盟军": "allied",
    "苏军": "soviet",
    "FJ德军": "fj_axis",
    "INS盟军": "ins_allied",
}
AUDIO_EXTS = {".m4a", ".mp3", ".ogg", ".wav", ".flac", ".aac", ".wma"}


def ffmpeg_exe() -> str:
    try:
        import imageio_ffmpeg

        return imageio_ffmpeg.get_ffmpeg_exe()
    except Exception:  # 没装 imageio-ffmpeg 就走 PATH
        return "ffmpeg"


def convert(src: Path, dst: Path, force: bool) -> str:
    if dst.exists() and not force and dst.stat().st_mtime >= src.stat().st_mtime:
        return "skip"
    dst.parent.mkdir(parents=True, exist_ok=True)
    tmp = dst.with_suffix(".ogg.tmp")
    cmd = [
        ffmpeg_exe(), "-hide_banner", "-loglevel", "error", "-y",
        "-i", str(src),
        "-vn", "-c:a", "libvorbis", "-q:a", "5", "-f", "ogg",
        str(tmp),
    ]
    res = subprocess.run(cmd, capture_output=True, text=True)
    if res.returncode != 0:
        raise SystemExit("ffmpeg 失败：%s\n%s" % (src.name, res.stderr.strip()))
    tmp.replace(dst)
    return "converted"


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--force", action="store_true", help="全部重转")
    ap.add_argument("--source", default=str(SOURCE))
    ap.add_argument("--target", default=str(TARGET))
    args = ap.parse_args()
    source = Path(args.source)
    target = Path(args.target)
    if not source.is_dir():
        raise SystemExit("歌单目录不存在：%s" % source)
    total = {"converted": 0, "skip": 0}
    for cn_name, pool in POOLS.items():
        src_dir = source / cn_name
        if not src_dir.is_dir():
            print("跳过（歌单里没有这个文件夹）：%s" % cn_name)
            continue
        files = sorted(p for p in src_dir.iterdir()
                       if p.is_file() and p.suffix.lower() in AUDIO_EXTS)
        if not files:
            print("跳过（文件夹里没有音频）：%s" % cn_name)
            continue
        for src in files:
            dst = target / pool / (src.stem + ".ogg")
            state = convert(src, dst, args.force)
            total[state] += 1
            print("%-9s %-14s %s" % (state, pool, dst.name))
    print("完成：转换 %(converted)d 个，跳过 %(skip)d 个" % total)
    return 0


if __name__ == "__main__":
    sys.exit(main())
