"""Run against a local NoiseField directory or chart zip; no download or publication.
Windows: run in an MSVC developer shell, supply --libs <release cmake build>.
Any host: --exe <already built PMNoiseGraphTest>. Temp files stay in the checkout.
macOS: add --feed-exe <pmnoise-frame-feed> with the local ConneC ZIP to also
exercise loadInstalled/FrameFeed with chart.json staged as source.rpe.json.
"""
import argparse
import json
import hashlib
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZipFile

here = Path(__file__).resolve().parent
mod = here.parents[1] / 'PhiMod'
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('fixture', type=Path, nargs='+')
group = parser.add_mutually_exclusive_group(required=True)
group.add_argument('--libs', type=Path)
group.add_argument('--exe', type=Path)
parser.add_argument('--feed-exe', type=Path, help='optional macOS installed ConneC ZIP probe')
args = parser.parse_args()
if args.feed_exe and not all(f.is_file() for f in args.fixture):
    parser.error('--feed-exe requires a local ConneC ZIP')
with TemporaryDirectory(prefix='pmnoise-', dir=here) as folder:
    tmp = Path(folder)
    if args.libs:
        names = {'pmshadercompiler', 'spirv-cross-glsl', 'spirv-cross-core', 'spirv-cross-msl', 'glslang', 'glslang-default-resource-limits'}
        libs = [p for p in args.libs.resolve().rglob('*.lib') if p.stem in names]
        assert {p.stem for p in libs} == names
        exe = tmp / 'probe.exe'
        core = mod / 'NoiseGraph'
        subprocess.run(['cl', '/nologo', '/std:c++17', '/EHsc', '/MD', '/utf-8', '/UNDEBUG',
                        '/I'+str(core), '/I'+str(mod/'Vendor/glslang-src'), '/I'+str(mod/'Vendor/spirv-cross-src'),
                        core/'PMNoiseGraph.cpp', core/'PMNoiseFragment.cpp', core/'PMNoiseImage.cpp', mod/'Vendor/PMZipVendor.cpp', here/'PMNoiseGraphTest.cpp', *libs,
                        '/Fe:'+str(exe)], check=True, cwd=tmp, env={**os.environ, 'TMP': folder, 'TEMP': folder})
    else:
        exe = args.exe.resolve()
    for i, fixture in enumerate(args.fixture):
        work = tmp / str(i)
        work.mkdir()
        if fixture.is_file():
            with ZipFile(fixture) as z:
                roots = [p[:-len('config.json')] for p in z.namelist() if p.endswith('shader/NoiseField/config.json')]
                root, = roots
                if args.feed_exe:
                    song = work / 'song'
                    work = song / 'shader' / 'NoiseField'
                    work.mkdir(parents=True)
                    chart = root[:-len('shader/NoiseField/')] + 'chart.json'
                    (song/'source.rpe.json').write_bytes(z.read(chart))
                for name in z.namelist():
                    if name.startswith(root) and not name.endswith('/'):
                        path = (work / name[len(root):]).resolve()
                        assert path.is_relative_to(work)
                        path.parent.mkdir(parents=True, exist_ok=True)
                        path.write_bytes(z.read(name))
        else:
            import shutil
            shutil.copytree(fixture, work, dirs_exist_ok=True)
        config = json.loads((work/'config.json').read_bytes())
        mask = config.get('blockMask', {})
        lines = [f"mask {mask.get('scaleX', 1)} {mask.get('scaleY', 1)}"]
        for k,t in config['targets'].items():
            lines.append(f"target {k} {t['scaleX']} {t['scaleY']} {t['format']} {int(t.get('filter')=='linear')}")
        for p in config['passes']:
            lines.append(f"pass {p['shader']} {p['output']}")
            lines.extend(f'in {k} {v}' for k,v in p.get('inputs',{}).items())
            lines.extend(f'constant {k} {v}' for k,v in p.get('constants',{}).items())
        if args.feed_exe:
            subprocess.run([args.feed_exe.resolve(), '--connec', song], check=True)
        (work/'graph.spec').write_text('\n'.join(lines),'ascii')
        subprocess.run([exe],cwd=work,check=True)
        # Independently decoded (System.Drawing), in reference upload row order.
        expected = {'BlockNoise1': '5886207863915bfe5145f3388b7f724c4a5d3478b325e565c20b72db1f829a64',
                    'FD_Noise': '3939de4286e150fde167704de223c5c287f8e90ee3135419dad2d8b0e06ba133',
                    'PointNoise': 'ef7394de7d57d0a756a1aee23ba51b28e511bfc1acc159b3e33660b28fa968b7'}
        for name, digest in expected.items():
            assert hashlib.sha256((work/'tex'/f'{name}.png.rgba').read_bytes()).hexdigest() == digest, name
        print('PASS: decoded texture bytes match independent reference hashes', flush=True)
