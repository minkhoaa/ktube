import argparse
import json
import struct
import subprocess
from itertools import pairwise
from pathlib import Path

from watch_stress import score

MARKER = b'#VV1NSC0PET1ME2#'
WIDTH, HEIGHT = 180, 400


def timestamps(mp4):
    marker = mp4.find(MARKER)
    if marker < 0:
        raise ValueError('no Winscope timestamp block')
    start = marker + len(MARKER)
    if len(mp4) < start + 16:
        raise ValueError('truncated Winscope header')
    version, _, count = struct.unpack_from('<IqI', mp4, start)
    if version != 2 or not 0 < count <= 2000 or len(mp4) < start + 16 + count * 8:
        raise ValueError('unsupported or truncated Winscope timestamps')
    ns = struct.unpack_from(f'<{count}q', mp4, start + 16)
    if ns[0] < 0 or any(a > b for a, b in pairwise(ns)):
        raise ValueError('timestamps not monotonic')
    return [t / 1_000_000 for t in ns]


def render_selection_contact_sheets(folder):
    from PIL import Image, ImageDraw

    path = folder / 'screen.mp4'
    times = timestamps(path.read_bytes())
    trial = json.loads((folder / 'trial.json').read_text())
    rows = score(trial, (folder / 'events.log').read_text().splitlines())['taps']
    frames = subprocess.check_output([
        'ffmpeg', '-v', 'fatal', '-threads', '2', '-i', str(path), '-an',
        '-vf', f'scale={WIDTH}:{HEIGHT},setpts=N', '-pix_fmt', 'rgb24',
        '-fps_mode', 'passthrough', '-f', 'rawvideo', '-',
    ])
    stride = WIDTH * HEIGHT * 3
    if len(frames) != len(times) * stride:
        raise ValueError(f'{folder}: decoded frame and timestamp counts differ')
    print(folder.name, len(times), 'frames')
    for index, (row, (left, right)) in enumerate(zip(rows, trial['windows']), 1):
        tap = row.get('tap')
        anchor = tap if tap is not None else (left + right) / 2
        label = 'T1' if tap is not None else 'INPUT~'
        if not times[0] <= anchor <= times[-1]:
            print(' ', index, 'outside recording')
            continue
        samples = [(i, t - anchor) for i, t in enumerate(times) if -300 <= t - anchor <= 1500]
        if not samples:
            print(' ', index, 'no samples near selection')
            continue
        if samples[0][0] and samples[0][1] > 0:
            previous = samples[0][0] - 1
            samples.insert(0, (previous, times[previous] - anchor))
        columns = min(6, len(samples))
        height = HEIGHT + 20
        sheet = Image.new('RGB', (WIDTH * columns, height * ((len(samples) + columns - 1) // columns)))
        draw = ImageDraw.Draw(sheet)
        for j, (i, dt) in enumerate(samples):
            frame = Image.frombytes('RGB', (WIDTH, HEIGHT), frames[i * stride:(i + 1) * stride])
            x, y = j % columns * WIDTH, j // columns * height
            sheet.paste(frame, (x, y + 20))
            later = row.get('next_tap')
            context = later is not None and times[i] >= later
            marker = 'NEXT' if context else label
            draw.text((x + 3, y + 2), f'#{i}  {marker} {dt:+.1f} ms', fill='orange' if context else 'white')
        sheet.save(folder / f'step-{index}.jpg', quality=92)
        print(' ', index, row.get('video'), row['result'], label, anchor, len(samples), 'samples')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path, help='folder of a --record-final run')
    args = parser.parse_args()
    recordings = sorted(args.output.glob('*/screen.mp4'))
    if not recordings:
        parser.error('no screen.mp4 files')
    for path in recordings:
        render_selection_contact_sheets(path.parent)


if __name__ == '__main__':
    main()
