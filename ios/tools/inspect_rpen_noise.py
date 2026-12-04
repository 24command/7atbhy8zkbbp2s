"""Inventory a packaged RPEN noise layer. Not a GLSL compiler or a renderer.

Only chart.json (or --chart), referenced skins, and their archive entries are
inspected. A resource absent from the zip may be bundled by PhiraPro; this
inspector never silently substitutes a bundled resource or a fullscreen pass.
"""
import argparse
from collections import Counter
import json
from pathlib import PurePosixPath
import re
from zipfile import BadZipFile, ZipFile


IMAGE = re.compile(r'uniform\s+sampler2D\s+(\w+)\s*;\s*//\s*@texture\s+(\S+)([^\r\n]*)')


def inspect(archive, chart='chart.json'):
    entries = Counter(archive.namelist())
    base = PurePosixPath(chart).parent
    cache = {}
    budget = 64 << 20

    def text(name, limit):
        nonlocal budget
        if entries[name] != 1:
            raise ValueError(f'{name}: expected one entry, found {entries[name]}')
        if name not in cache:
            info = archive.getinfo(name)
            if info.file_size > min(limit, budget):
                raise ValueError(f'{name}: inspection size limit')
            budget -= info.file_size
            cache[name] = archive.read(info).decode('utf-8-sig')
        return cache[name]

    data = json.loads(text(chart, 32 << 20))
    counts, inverse, intervals = Counter(), Counter(), Counter()
    for i, area in enumerate(data.get('blockAreaList', [])):
        next_area = 'bottomLeft' in area or 'topRight' in area
        native = 'bottomLeftPercentage' in area or 'topRightPercentage' in area
        if next_area == native:
            raise ValueError(f'blockAreaList[{i}]: ambiguous or unknown block schema')
        if next_area:
            owner = area.get('layerId', 'default')
            counts[owner] += 1
            inverse[owner] += bool(area.get('isInvert'))
            intervals[owner] += len(area.get('activeIntervals', []))

    layers = data.get('noiseAreaLayers', [])
    ids = [layer['id'] for layer in layers]
    if 'noiseAreaLayers' in data:
        if not 1 <= len(ids) <= 32 or not all(isinstance(x, str) for x in ids) or len(set(ids)) != len(ids):
            raise ValueError('noiseAreaLayers: expected 1..32 unique string IDs')
        if counts.keys() - set(ids):
            raise ValueError(f'unknown noise layer IDs: {sorted(counts.keys() - set(ids))}')
    result = {'nextAreaCounts': dict(counts), 'layers': []}
    for layer in layers:
        owner, skin = layer['id'], layer.get('skin')
        item = {'id': owner, 'areas': counts[owner], 'inverted': inverse[owner],
                'activeIntervalCount': intervals[owner], 'skin': skin}
        result['layers'].append(item)
        if not skin:
            continue
        if not re.fullmatch(r'shader/[^/:\\?#\x00]+', skin) or skin.split('/')[1] in ('.', '..'):
            raise ValueError(f'invalid skin root: {skin}')
        root = str(base / skin) + '/'
        cfg = root + 'config.json'
        # Built-in skins can fill individual missing files, even config.json.
        # Do not claim the single-pass default when the bundled config is unknown.
        if not entries[cfg] and skin in ('shader/NoiseField', 'shader/Ocean'):
            item['configSource'] = 'absent from archive; inspect bundled fallback'
            continue
        spec = (json.loads(text(cfg, 1 << 20)) if entries[cfg] else
                {'version': 1, 'passes': [{'shader': 'main.glsl', 'output': '$screen'}]})
        if spec['version'] != 1:
            raise ValueError(f'{cfg}: unsupported skin version')
        item['configSource'] = 'archive' if entries[cfg] else 'single-pass default'
        if layer.get('channel') == 'low' and spec.get('lowPerformance') is not None:
            spec = spec['lowPerformance']
        passes = spec['passes']
        if not 1 <= len(passes) <= 64:
            raise ValueError(f'{cfg}: expected 1..64 passes')
        item.update(blockMask=spec.get('blockMask'), targets=spec.get('targets', {}), passes=passes)
        assets, absent = {}, set()
        for path in dict.fromkeys(['main.glsl'] + [p['shader'] for p in passes]):
            if not entries[root + path]:
                absent.add(path)
                continue
            for sampler, image, flags in IMAGE.findall(text(root + path, 1 << 20)):
                img = str(PurePosixPath(path).parent / image)
                assets.setdefault(path, {})[sampler] = {'path': img, 'options': flags.split()}
                if not entries[root + img]:
                    absent.add(img)
                elif entries[root + img] != 1:
                    raise ValueError(f'{root + img}: duplicate image')
        item.update(imageBindings=assets, absentFromArchive=sorted(absent))
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('zip')
    parser.add_argument('--chart', default='chart.json', help='exact chart member path')
    args = parser.parse_args()
    try:
        with ZipFile(args.zip) as archive:
            print(json.dumps(inspect(archive, args.chart), indent=2))
    except (OSError, BadZipFile, ValueError, KeyError, TypeError, AttributeError, RuntimeError) as exc:
        parser.exit(1, f'Cannot inspect RPEN archive: {exc}\n')
