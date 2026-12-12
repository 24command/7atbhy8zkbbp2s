"""Run with python verify_marker_pez.py <DEINOS.pez> <PMNoiseGeometryTest executable>."""
import argparse
import json
from pathlib import Path
import struct
import subprocess
import tempfile
import zipfile


def verify(archive, executable):
    with zipfile.ZipFile(archive) as package:
        for kind in (0, 1):
            image = package.read(f'isSubtract{kind}.png')
            if image[:8] != b'\x89PNG\r\n\x1a\n' or struct.unpack('>II', image[16:24]) != (900, 900):
                raise ValueError('Expected the 900 x 900 DEINOS marker guides')
        chart = package.read('9070040199476266.json')
        lines = json.loads(chart)['judgeLineList']
        textures = [line.get('Texture') for line in lines]
        if [textures.count(name) for name in ('line.png', 'isSubtract0.png', 'isSubtract1.png')] != [60, 4, 2]:
            raise ValueError('Unexpected DEINOS texture counts')
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / 'source.rpe.json'
        path.write_bytes(chart)
        subprocess.run([executable.resolve(), '--markers', path], check=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('archive', type=Path)
    parser.add_argument('executable', type=Path)
    args = parser.parse_args()
    verify(args.archive, args.executable)
