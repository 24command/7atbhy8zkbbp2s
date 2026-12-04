"""Copy only the stock 4.0.4 chart-offset widgets into the dormant Level pause bar.

Packager: install(app / 'Data') once before zipping. Requires stock level10,
level12, globalgamemanagers.assets, sharedassets0.assets and the stock Unity
default resources file. Only level12 is
atomically replaced. CLI takes Data and an optional *new* --output file.
No UnityPy, network, IPA writer, or runtime hook is required.
"""
import argparse
import hashlib
import os
import struct
from pathlib import Path
from tempfile import NamedTemporaryFile

from native_os_donors import SerializedFile, ptr, string

ROOT = 'PhiModChartOffset'
SETTING = 'e6f89a726449e9a0bb139c624f9fd37427a8cddeebef4009850b67f8fc5acd8f'
LEVEL = '2f8d7a0b9b4773437a6a7d189d2e41516798c28dfbdc1869e637e42bb66c8420'
RESOURCES = {
    'unity default resources': 'ba56d706e7078e7603f3149c1335d29122ef59591ccf4b8bf363514d8f6a2b4f',
    'globalgamemanagers.assets': '1fe0c09c9ea0a7e18207d1ee6fc8f3409357294f6c692b402f3018737b5e1eff',
    'sharedassets0.assets': 'd0bd188d1365a363bee5e99b0a499e86d1490dd01c8606267e53cb6630f8da3e',
}
# Hash pinning is deliberate: component payloads have stripped type trees.
ROOT_GO, ROOT_RECT, HOST_RECT = 116, 511, 133
OMIT = {754, 487, 440}  # SettingItem on root; the two instructions/tips
MONOS = {362: 'LeanPolygon', 530: 'Button', 658: 'Text', 709: 'Slider',
         1449: 'MultiLanguageText', 1609: 'Image'}
U32 = struct.Struct('<I')
REF = struct.Struct('<iq')


def checked(raw, digest, name):
    if hashlib.sha256(raw).hexdigest() != digest:
        raise ValueError(f'{name}: requires unmodified stock iOS 4.0.4 input')
    return raw


def refs(buf, count_offset):
    n, = U32.unpack_from(buf, count_offset)
    start = count_offset + 4
    entries = list(REF.iter_unpack(buf[start:start + n * REF.size]))
    if any(file or not oid for file, oid in entries):
        raise ValueError('Nonlocal or null hierarchy reference')
    return [oid for _, oid in entries], buf[start + n * REF.size:]


def array(ids):
    return U32.pack(len(ids)) + b''.join(map(ptr, ids))


def records(sf):
    """Split only v22 stripped serialized type records and the script ID list.

    Keep externals, reference types and user information byte-for-byte. All
    existing indices stay stable: new script entries and types are appended.
    """
    p = sf.prefix.index(0, 48) + 6  # version string, platform, type-tree flag
    head = sf.prefix[:p]
    p += 4
    types = []
    for cls in sf.types:
        end = p + (39 if cls == 114 else 23)
        types.append(sf.prefix[p:end])
        p = end
    n, = U32.unpack_from(sf.tail)
    end = 4 + n * REF.size
    return head, types, list(REF.iter_unpack(sf.tail[4:end])), sf.tail[end:]


def build(setting, level):
    src = SerializedFile(checked(setting, SETTING, 'level10'))
    dst = SerializedFile(checked(level, LEVEL, 'level12'))
    _, source_types, source_scripts, _ = records(src)
    head, types, scripts, remainder = records(dst)
    # Stock fileID 1 is globalgamemanagers.assets in both scenes. Font #50
    # is sharedassets0.assets, fileID 5 in Setting and fileID 4 in Level.
    mapping = {}
    first = max(dst.objects) + 1

    def collect(rect):
        data = src.objects[rect][1]
        _, owner = REF.unpack_from(data)
        parts, _ = refs(src.objects[owner][1], 0)
        for oid in [owner] + parts:
            if oid not in OMIT:
                if oid in mapping:
                    raise ValueError('Duplicate donor object')
                mapping[oid] = first + len(mapping)
        children, _ = refs(data, 52)
        for child in children:
            if child not in OMIT:
                collect(child)

    collect(ROOT_RECT)

    def type_index(index):
        entry = source_types[index]
        if src.types[index] == 114:
            (i,) = struct.unpack_from('<h', entry, 5)
            script = source_scripts[i]
            if script[0] != 1 or script[1] not in MONOS:
                raise ValueError(f'Unexpected script type {script}')
            if script not in scripts:
                scripts.append(script)
            entry = entry[:5] + struct.pack('<h', scripts.index(script)) + entry[7:]
        if entry not in types:
            types.append(entry)
        return types.index(entry)

    for old, new in mapping.items():
        index, original = src.objects[old]
        cls = src.types[index]
        b = bytearray(original)

        def local(pos):
            file, oid = REF.unpack_from(b, pos)
            if file or (oid and oid not in mapping):
                raise ValueError(f'Unexpected donor reference {old}:{pos} -> {file}:{oid}')
            REF.pack_into(b, pos, 0, mapping[oid] if oid else 0)

        if cls == 1:  # GameObject
            parts, tail = refs(b, 0)
            if old == ROOT_GO:
                # Preserve stock UI layer and tag, no SettingItem, inactive.
                tail = tail[:4] + string(ROOT) + tail[-3:-1] + b'\0'
            b = array([mapping[c] for c in parts if c not in OMIT]) + tail
        elif cls == 224:  # RectTransform
            local(0)
            children, tail = refs(b, 52)
            if old == ROOT_RECT:
                # anchorMin/Max, anchoredPosition, sizeDelta, pivot. PauseCanvas
                # is scaled to the stock 1920x1080 reference; leaves stay stock.
                tail = ptr(HOST_RECT) + struct.pack('<10f', 1, 0, 1, 0, -48, 36, 600, 144, 1, 0)
            else:
                tail = ptr(mapping[REF.unpack_from(tail)[1]]) + tail[12:]
            b = b[:52] + array([mapping[c] for c in children if c not in OMIT]) + tail
        elif cls == 222:  # CanvasRenderer
            local(0)
        elif cls == 114:
            local(0)
            script = REF.unpack_from(b, 16)
            i, = struct.unpack_from('<h', source_types[index], 5)
            if script != source_scripts[i]:
                raise ValueError('m_Script and serialized type disagree')
            kind = MONOS[script[1]]
            if kind in ('Button', 'Slider'):
                # Navigation and SpriteState PPtrs must all be null in this
                # donor (not links to another selectable or external sprites).
                for pos in (40, 52, 64, 76, 180, 192, 204, 216):
                    if b[pos:pos+12] != ptr(0):
                        raise ValueError('Unexpected selectable state reference')
                slider = kind == 'Slider'
                for pos in ((300, 312, 324) if slider else (296,)):
                    local(pos)  # targetGraphic, fillRect, handleRect
                event = 356 if slider else 308
                if (U32.unpack_from(b, event)[0] != 1 or b[event+4:event+16] != ptr(817)
                        or string('ChangeOffset') not in b[event:]):
                    raise ValueError('Unexpected persistent call payload')
                # Replace the entire serialized event (count, target, method,
                # object argument and call state), not just its method string.
                b = b[:event] + U32.pack(0)
            else:
                # Graphic.m_Material, MaskableGraphic.m_OnCullStateChanged.
                if b[32:44] != ptr(0) or U32.unpack_from(b, 84)[0]:
                    raise ValueError('Unexpected graphic dependency or cull listener')
                if kind in ('Text', 'MultiLanguageText'):
                    if REF.unpack_from(b, 88) != (5, 50):
                        raise ValueError('Unexpected donor font')
                    REF.pack_into(b, 88, 4, 50)
                elif kind == 'Image' and b[88:100] != ptr(0):
                    raise ValueError('Unexpected donor sprite')
        else:
            raise ValueError(f'Unsupported component class {cls}')
        dst.objects[new] = type_index(index), bytes(b)

    host_index, host = dst.objects[HOST_RECT]
    children, tail = refs(host, 52)
    dst.objects[HOST_RECT] = host_index, host[:52] + array(children + [mapping[ROOT_RECT]]) + tail
    dst.prefix = head + U32.pack(len(types)) + b''.join(types)
    dst.tail = U32.pack(len(scripts)) + b''.join(REF.pack(*s) for s in scripts) + remainder
    return bytes(dst.encode())


def generate(data_dir):
    data = Path(data_dir)
    for name, digest in RESOURCES.items():
        checked((data / name).read_bytes(), digest, name)
    return build((data / 'level10').read_bytes(), (data / 'level12').read_bytes())


def install(data_dir):
    dest = Path(data_dir) / 'level12'
    result = generate(data_dir)
    with NamedTemporaryFile(dir=dest.parent, prefix='level12.', delete=False) as f:
        tmp = Path(f.name)
    try:
        tmp.write_bytes(result)
        tmp.chmod(dest.stat().st_mode)
        os.replace(tmp, dest)
    finally:
        tmp.unlink(missing_ok=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('data_dir', type=Path)
    parser.add_argument('--output', type=Path, help='write a separate new scene instead of replacing level12')
    args = parser.parse_args()
    if args.output:
        raw = generate(args.data_dir)
        with args.output.open('xb') as f:
            f.write(raw)
    else:
        install(args.data_dir)
