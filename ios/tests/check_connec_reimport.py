"""Check the private Con::neC ZIP, optionally against an installed song or a simulator reimport.

python3 check_connec_reimport.py <zip> [--song <copied installed song folder>]
On macOS with a booted iOS Simulator: add --simulator booted to exercise the real store.
"""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import platform
import struct
import subprocess
import sys
from tempfile import TemporaryDirectory
from zipfile import ZipFile

HERE = Path(__file__).resolve().parent
MOD = HERE.parent / 'PhiMod'
sys.path.insert(0, str(HERE.parent / 'tools'))
from inspect_rpen_noise import inspect


def require(ok, message):
    if not ok:
        raise ValueError(message)


def check_zip(z):
    require(z.testzip() is None, 'ZIP checksum failure')
    meta = dict(line.split(': ', 1) for line in z.read('info.txt').decode('utf-8-sig').splitlines() if ': ' in line)
    chart = json.loads(z.read(meta['Chart']))
    require(meta['Name'] == 'Con::neC' and chart['META']['song'] == meta['Song'], 'wrong song')
    require(chart['META']['background'] == meta['Picture'], 'picture binding')
    picture = z.read(meta['Picture'])
    require(picture[:8] == b'\x89PNG\r\n\x1a\n' and struct.unpack('>II', picture[16:24]) == (1920, 1080), 'picture PNG')
    require(z.getinfo(meta['Song']).file_size > 0, 'empty music')
    layer, = inspect(z, meta['Chart'])['layers']
    require((layer['skin'], layer['areas'], len(layer['passes']), layer['absentFromArchive']) ==
            ('shader/NoiseField', 1108, 14, []), 'incomplete NoiseField graph')
    extra = json.loads(z.read('extra.json'))
    shaders = {x['shader'].removeprefix('/') for x in extra['effects']}
    require(len(extra['effects']) == 27 and shaders == {'shaders/builtin/two_tone.glsl'}, 'unexpected effects')
    return chart, meta['Picture'], shaders


def check_song(folder, z, chart, picture, shaders):
    def read(name):
        return (folder / name).read_bytes()
    require(json.loads(read('source.rpe.json')) == chart, f'{folder}: original RPE geometry changed')
    flags = json.loads(read('conversion.json'))
    require(flags.get('rpenNoiseSkin') is True, f'{folder}: conversion disables NoiseField')
    require((flags['realNotes'], flags['fakeNotes']) == (824, 141), 'converted note counts')
    require(json.loads(read('chart.json')).get('pmHasNoiseSkin') is True, 'missing visual chart flag')
    native = json.loads(read('chart-native.json'))['judgeLineList']
    require(len(native) == 60 and sum(len(l[k]) for l in native for k in ('notesAbove', 'notesBelow')) == 824,
            'native scoring chart changed')
    for name in (picture, *(n for n in z.namelist() if n.startswith('shader/') and not n.endswith('/'))):
        require(read(name) == z.read(name), f'{folder}: wrong asset {name}')
    for name in {'extra.json'} | shaders:
        require(read('extensions/' + name) == z.read(name), f'{folder}: wrong extension {name}')
    rows = [r.split() for r in read('effects.tsv').decode().splitlines() if r.startswith('F ')]
    require(len(rows) == 27 and all(bytes.fromhex(r[-1]).decode() == '/shaders/builtin/two_tone.glsl' for r in rows),
            'global effect lookup changed')
    require(read('image.png')[:8] == b'\x89PNG\r\n\x1a\n', 'missing installed cover')
    print('PASS installed:', folder)


def simulator(device, fixture, z, expected):
    with TemporaryDirectory(prefix='connec-') as work:
        tmp = Path(work).resolve()
        exe, root = tmp / 'probe', tmp / 'store'
        src = MOD / 'Sources'
        sources = ['PMContentStore', 'PMChartConvert', 'PMArchive', 'PMContentIO', 'PMCoverImage',
                   'PMExtensionTracks', 'PMRPENSkinResource']
        target = f'{platform.machine()}-apple-ios15.0-simulator'
        frameworks = ['UIKit', 'Foundation', 'CoreGraphics', 'CoreImage', 'CoreMedia', 'ImageIO', 'AVFoundation']
        subprocess.run(['xcrun', '--sdk', 'iphonesimulator', 'clang++', '-target', target, '-std=c++17', '-fobjc-arc',
                        HERE/'PMConnecReimportTest.mm', *(src/(s+'.mm') for s in sources),
                        MOD/'Vendor/PMZipVendor.cpp', MOD/'Vendor/PMVorbisVendor.cpp',
                        *(arg for fw in frameworks for arg in ('-framework', fw)), '-o', exe], check=True)
        subprocess.run(['xcrun', 'simctl', 'spawn', device, exe, fixture, root], check=True)
        songs = json.loads((root/'library.json').read_bytes())['songs']
        require(len(songs) == len({s['id'] for s in songs}) == 3, 'reimport overwrote a previous song')
        for song in songs:
            require(song['resourceRoot'] == '' and song['sourceChart'] == 'source.rpe.json', 'song binding')
            check_song(root/'assets'/'songs'/song['id'], z, *expected)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('zip', type=Path)
    parser.add_argument('--song', type=Path, help='read-only check of the installed song directory')
    parser.add_argument('--simulator', metavar='UDID', help='booted simulator ID or booted')
    args = parser.parse_args()
    with ZipFile(args.zip) as archive:
        expected = check_zip(archive)
        print('PASS archive inventory:', sha256(args.zip.read_bytes()).hexdigest(), flush=True)
        if args.song:
            check_song(args.song, archive, *expected)
        if args.simulator:
            simulator(args.simulator, args.zip.resolve(), archive, expected)
