"""Stream a verified Phigros IPA into a new, unsigned PhiMod IPA."""
import argparse
import copy
import hashlib
import io
import os
import plistlib
import re
import shutil
import struct
import tempfile
from pathlib import Path
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED

import inject_load_dylib
import native_os_donors as scenes
import patch_gameplay_hooks as gameplay
import patch_judge_windows as judge
import pause_offset_donor as pause
from phimod_icons import icon_updates

DEPENDENCY = '@loader_path/../PhiMod.framework/PhiMod'
# Pin the original game image and serialized scene set, independent of user-facing filenames.
BUILDS = {
 '0a2a70d8b533536dcde2103dad052b9708939c3339196165fc090299d680d68c': ('ios404', scenes.MANAGERS_HASH),
 '5348644ab06582015cfcacf95f562dcfc74c406e020141c651a3b9a3a576b587': ('ios405', scenes.MANAGERS_HASH_405),
}

def check(ok, reason):
    if not ok:
        raise ValueError(reason)


def main_app(z):
    names=z.namelist();apps=[n[:-10] for n in names if re.fullmatch(r'Payload/[^/]+\.app/Info\.plist',n)]
    check(len(apps)==1 and len(names)==len(set(names)),'IPA 必须包含唯一的应用且文件名不重复')
    return apps[0]


def read_bundle_id(ipa):
    with ZipFile(ipa) as z:
        entry=z.getinfo(main_app(z)+'Info.plist')
        check(entry.file_size <= 16 << 20, '主应用 Info.plist 大小异常')
        info=plistlib.loads(z.read(entry))
        value=info.get('CFBundleIdentifier')
        check(isinstance(value,str) and value,'主应用缺少包名')
        return value


def validate_bundle_id(value):
    if value:
        check(re.fullmatch(r'[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*', value),
              '包名只能使用英文字母、数字和连字符，各段用英文句点分隔。例如 games.Pigeon.Phimods')


def read_framework(path):
    def from_zip(z, nested=True):
        check(sum(i.file_size for i in z.infolist()) < 256 << 20, '框架压缩包过大')
        if nested and z.namelist() == ['PhiMod.framework.zip']:
            with ZipFile(io.BytesIO(z.read('PhiMod.framework.zip'))) as child:
                return from_zip(child, False)
        check(len(z.namelist()) == len(set(z.namelist())), '框架文件重复')
        heads = [n[:-6] for n in z.namelist() if n.endswith('PhiMod.framework/PhiMod') and not n.startswith('__MACOSX/')]
        check(len(heads) == 1, 'ZIP 中应包含一个 PhiMod.framework')
        head = heads[0]
        return {n[len(head):]: z.read(n) for n in z.namelist() if n.startswith(head) and not n.endswith('/') and '_CodeSignature' not in n.split('/')}
    if path.is_dir():
        if (path/'PhiMod.framework').is_dir():
            path = path/'PhiMod.framework'
        files = {p.relative_to(path).as_posix():p.read_bytes() for p in path.rglob('*')
                 if p.is_file() and '_CodeSignature' not in p.parts and p.resolve().is_relative_to(path.resolve())} if (path/'PhiMod').is_file() else {}
    else:
        with ZipFile(path) as z:
            files = from_zip(z)
    check('Info.plist' in files and 'PhiMod' in files, '未找到 PhiMod 可执行文件或框架 Info.plist')
    for n in files:
        check('\\' not in n and ':' not in n and all(x not in ('','.','..') for x in n.split('/')), '框架路径无效')
    check(plistlib.loads(files['Info.plist']).get('CFBundleExecutable') == 'PhiMod', '框架可执行文件名不正确')
    b = files['PhiMod']
    check(b[:8] == bytes.fromhex('cffaedfe0c000001') and b'PMJudgeHook-v1' in b and b'PMGameplay-v2' in b,'请选择兼容的 arm64 PhiMod 框架')
    return files


def prepare(z, app, fw, display_name, icon, share, work, progress):
    unity = app+'Frameworks/UnityFramework.framework/UnityFramework'
    data = app+'Data/'
    check(z.getinfo(unity).file_size < 256 << 20, 'UnityFramework 大小异常')
    raw = z.read(unity)
    version = BUILDS.get(hashlib.sha256(raw).hexdigest())
    check(version, '不支持此游戏构建或 IPA 已被修改。请选择已适配的原始 IPA，更新游戏时请先更新适配文件。')
    tag, managers_hash = version
    check(('PMGameplay-contract-v2-91-'+tag).encode() in fw['PhiMod'],'所选框架与游戏版本不匹配，请更换框架。')
    check(not any(n.startswith(app+'Frameworks/PhiMod.framework/') for n in z.namelist()),'请选择未安装 PhiMod 的原始 IPA。')
    info = plistlib.loads(z.read(app+'Info.plist'))
    check(info.get('CFBundleExecutable')=='Phigros','无法识别游戏主程序。')
    check(hashlib.sha256(z.read(data+'globalgamemanagers')).hexdigest()==managers_hash,'场景清单与游戏版本不匹配')
    progress(6,'正在处理游戏框架')
    binary=work/'UnityFramework'
    binary.write_bytes(raw)
    del raw
    inject_load_dylib.inject(binary,DEPENDENCY,False)
    judged,_=judge.patch_binary(binary.read_bytes())
    patched,report=gameplay.patch_binary(judged)
    check(len(report['hooks'])==91,'入口数量不匹配')
    updates={unity:patched}
    updates.update({app+'Frameworks/PhiMod.framework/'+n:b for n,b in fw.items()})
    progress(11,'正在处理 OS 和暂停场景')
    for name in ['globalgamemanagers','level10','level12',*pause.RESOURCES,*('level'+str(i) for i,_,_ in scenes.DONORS)]:
        (work/name).write_bytes(z.read(data+name))
    scenes.install(work)
    updates[data+'level12']=pause.generate(work)
    updates[data+'globalgamemanagers']=(work/'globalgamemanagers').read_bytes()
    for i in range(38,38+len(scenes.DONORS)):
        name='level'+str(i)
        check(data+name not in z.namelist(), '原包已占用额外场景编号')
        updates[data+name]=(work/name).read_bytes()
    if display_name:
        title=display_name.strip()
        check(title and all(ord(c)>=32 for c in title),'应用名称不合法')
        info['CFBundleDisplayName']=info['CFBundleName']=title
        for n in z.namelist():
            if re.fullmatch(re.escape(app)+r'[^/]+\.lproj/InfoPlist\.strings',n):
                lang=plistlib.loads(z.read(n))
                for k in ('CFBundleDisplayName','CFBundleName'):
                    if k in lang: lang[k]=title
                updates[n]=plistlib.dumps(lang,fmt=plistlib.FMT_BINARY)
    info['UIFileSharingEnabled']=info['LSSupportsOpeningDocumentsInPlace']=bool(share)
    info['CADisableMinimumFrameDurationOnPhone']=True
    if icon and icon.is_dir() and all((icon/n).is_file() for n in ('Info.plist','Assets.car','AppIcon60x60@2x.png','AppIcon76x76@2x~ipad.png')):
        # Restore a previous matching icon set byte for byte, not an old game plist.
        old=plistlib.loads((icon/'Info.plist').read_bytes())
        keys=('CFBundleIcon','CFBundlePrimaryIcon','UIPrerenderedIcon')
        for k in list(info):
            if k.startswith(keys):info.pop(k)
        info.update({k:v for k,v in old.items() if k.startswith(keys)})
        for file in icon.iterdir():
            if file.is_file() and (file.name=='Assets.car' or (file.name.lower().startswith(('appicon','displayicon','icon')) and file.suffix.lower()=='.png')):
                updates[app+file.name]=file.read_bytes()
    else:
        updates.update(icon_updates(z,app,info,icon))
    updates[app+'Info.plist']=plistlib.dumps(info,fmt=plistlib.FMT_BINARY,sort_keys=False)
    return updates


def package(ipa,framework,output,display_name=None,icon=None,share_documents=False,progress=lambda n,s:None,*,bundle_id=None):
    validate_bundle_id(bundle_id)
    ipa,framework,output=map(Path,(ipa,framework,output));icon=Path(icon) if icon else None
    check(output.suffix.lower()=='.ipa' and output.parent.is_dir(),'请指定有效的 .ipa 输出文件')
    for src in (ipa,framework,icon):
        if src:check(src.resolve()!=output.resolve() and not (output.exists() and output.samefile(src)),'不能覆盖输入文件')
    check(shutil.disk_usage(output.parent).free>ipa.stat().st_size+(150<<20),'输出磁盘空间不足，建议预留原包大小加 150 MiB。')
    progress(1,'正在检查原包和框架')
    fw=read_framework(framework)
    with tempfile.TemporaryDirectory(dir=output.parent,prefix='.phimod-') as temp,ZipFile(ipa) as z:
        work=Path(temp);tmp=work/'out.ipa'
        app=main_app(z)
        updates=prepare(z,app,fw,display_name,icon,share_documents,work,progress)
        if bundle_id:
            key=app+'Info.plist'
            info=plistlib.loads(updates[key])
            info['CFBundleIdentifier']=bundle_id
            updates[key]=plistlib.dumps(info,fmt=plistlib.FMT_BINARY,sort_keys=False)
        entries=sorted(z.infolist(),key=lambda e:e.header_offset);size=ipa.stat().st_size
        kept=set();last=0
        # Keep the original compressed streams for unmodified game assets.
        with ipa.open('rb') as src,ZipFile(tmp,'x',allowZip64=True) as dest:
            for i,e in enumerate(entries):
                n=e.filename
                if n in updates or '_CodeSignature' in n.split('/') or n.endswith('/embedded.mobileprovision') or n.startswith('__MACOSX/'):continue
                check(not (e.flag_bits&1) and not n.startswith('/') and '..' not in n.split('/') and '\\' not in n,'原包包含无效文件名或加密条目')
                end=entries[i+1].header_offset if i+1<len(entries) else z.start_dir
                left=end-e.header_offset
                check(0<left<=size and left>=e.compress_size,'ZIP 文件索引无效')
                c=copy.copy(e); c.header_offset=dest.fp.tell();src.seek(e.header_offset)
                while left:
                    block=src.read(min(left,4<<20));check(block,'IPA 数据被截断');dest.fp.write(block);left-=len(block)
                    now=15+int(src.tell()*77/size)
                    if now>last:progress(now,'正在复制游戏资源');last=now
                dest.filelist.append(c);dest.NameToInfo[n]=c;dest.start_dir=dest.fp.tell();dest._didModify=True;kept.add(n)
            progress(93,'正在写入新文件')
            for n,b in updates.items():
                e=ZipInfo(n);e.create_system=3;e.external_attr=(0o100755 if n.endswith(('/UnityFramework','/PhiMod')) else 0o100644)<<16
                dest.writestr(e,b,compress_type=ZIP_DEFLATED,compresslevel=4)
        progress(98,'正在校验输出')
        with ZipFile(tmp) as out:
            check(set(out.namelist())==kept|set(updates) and len(out.filelist)==len(kept)+len(updates),'输出文件清单不正确')
            for n,b in updates.items():check(out.read(n)==b,'写入校验失败 '+n)
            for n in kept:
                x,y=z.getinfo(n),out.getinfo(n);check((x.CRC,x.file_size,x.compress_size)==(y.CRC,y.file_size,y.compress_size),'资源校验失败 '+n)
        os.replace(tmp,output)
    progress(100,'打包完成，安装前请重新签名')
    return output


if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('ipa');p.add_argument('framework');p.add_argument('output');p.add_argument('--name');p.add_argument('--bundle-id');p.add_argument('--icon');p.add_argument('--share-documents',action='store_true');a=p.parse_args()
    package(a.ipa,a.framework,a.output,a.name,a.icon,a.share_documents,lambda n,s:print(f'{n}% {s}',flush=True),bundle_id=a.bundle_id)
