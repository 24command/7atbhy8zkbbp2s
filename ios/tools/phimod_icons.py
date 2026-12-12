"""Build loose iOS primary icons without rewriting the shared asset catalog."""

from io import BytesIO
from pathlib import Path


# Point size, supported scales. Separate stems prevent catalog name collisions.
_PHONE = ((60, (2, 3)), (40, (2, 3)), (29, (2, 3)), (20, (2, 3)))
_PAD = ((76, (1, 2)), (83.5, (2,)), (40, (1, 2)), (29, (1, 2)), (20, (1, 2)))


def _sources(path, Image):
    if not path.is_dir():
        return {0: path}
    sizes = {}
    for file in sorted(path.rglob('*')):
        if file.suffix.lower() not in {'.png', '.jpg', '.jpeg', '.webp', '.ico'}:
            continue
        try:
            with Image.open(file) as image:
                size = min(image.size)
                rank = ('icon' in file.stem.lower(), image.width == image.height)
        except OSError:
            continue
        if size not in sizes or rank > sizes[size][0]:
            sizes[size] = (rank, file)
    if not sizes:
        raise ValueError('图标目录中没有可读取的图片，请选择普通 PNG 或 JPG 图片。')
    return {size: item[1] for size, item in sizes.items()}


def icon_updates(ipa_zip, app_prefix, info, icon_path):
    """Return ZIP additions/replacements. The caller serializes info after this call."""
    if not icon_path:
        return {}
    try:
        from PIL import Image, ImageOps
    except ImportError as exc:
        raise RuntimeError('自定义图标需要 Pillow，请运行 python -m pip install Pillow') from exc

    prefix = str(app_prefix).replace('\\', '/').rstrip('/') + '/'
    sources = _sources(Path(icon_path), Image)
    master = sources[max(sources)]
    encoded = {}
    updates = {}
    groups = {}
    for suffix, layout in (('', _PHONE), ('~ipad', _PAD)):
        stems = []
        for points, scales in layout:
            stem = f'PhiModIcon{points}x{points}'
            stems.append(stem)
            for scale in scales:
                pixels = int(points * scale)
                if pixels not in encoded:
                    with Image.open(sources.get(pixels, master)) as source:
                        image = ImageOps.exif_transpose(source).convert('RGBA')
                        tile = ImageOps.fit(image, (pixels, pixels), Image.Resampling.LANCZOS)
                    opaque = Image.new('RGB', tile.size, 'white')
                    opaque.paste(tile, mask=tile.getchannel('A'))
                    data = BytesIO()
                    opaque.save(data, 'PNG')
                    encoded[pixels] = data.getvalue()
                factor = '' if scale == 1 else f'@{scale}x'
                updates[f'{prefix}{stem}{factor}{suffix}.png'] = encoded[pixels]
        groups[suffix] = stems

    # Only change metadata once all conversions succeed. Preserve alternate icons.
    for suffix in ('', '~ipad', '~iphone'):
        for key in ('CFBundleIconName', 'CFBundleIconFile', 'CFBundleIconFiles'):
            info.pop(key + suffix, None)
        key = 'CFBundleIcons' + suffix
        if suffix == '~iphone' and key not in info:
            continue
        icons = info.setdefault(key, {})
        icons.pop('CFBundleIconName', None)
        icons['CFBundlePrimaryIcon'] = {'CFBundleIconFiles': groups.get(suffix, groups[''])}
    info['CFBundleIconFiles'] = groups['']
    info['CFBundleIconFiles~ipad'] = groups['~ipad']
    return updates


if __name__ == '__main__':
    import argparse
    import tempfile
    from zipfile import ZipFile

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--smoke-test', action='store_true', required=True)
    parser.parse_args()
    from PIL import Image

    with tempfile.TemporaryDirectory() as directory, ZipFile(BytesIO(), 'w') as ipa:
        prefix = 'Payload/Test.app/'
        ipa.writestr(prefix + 'Assets.car', b'stock')
        info = {'CFBundleIconName': 'AppIcon', 'CFBundleIcons': {
            'CFBundlePrimaryIcon': {'CFBundleIconName': 'AppIcon'},
            'CFBundleAlternateIcons': {'Other': {}}}}
        assert icon_updates(ipa, prefix, info, None) == {} and 'CFBundleIconName' in info
        file = Path(directory) / '图标.png'
        Image.new('RGBA', (256, 300), 'red').save(file)
        result = icon_updates(ipa, prefix[:-1], info, file)
        assert 'CFBundleIconName' not in repr(info)
        assert 'Other' in info['CFBundleIcons']['CFBundleAlternateIcons']
        assert len(result) == 17 and all(k.startswith(prefix) and k.endswith('.png') for k in result)
        Image.new('RGB', (120, 120), 'blue').save(Path(directory) / 'Icon.png')
        result = icon_updates(ipa, prefix, info, directory)
        for suffix, pixels in [('60x60@2x', 120), ('83.5x83.5@2x~ipad', 167)]:
            with Image.open(BytesIO(result[prefix + 'PhiModIcon' + suffix + '.png'])) as icon:
                assert icon.mode == 'RGB' and icon.size == (pixels, pixels)
                assert icon.getpixel((0, 0)) == ((0, 0, 255) if pixels == 120 else (255, 0, 0))
    print('Icon smoke test passed')
