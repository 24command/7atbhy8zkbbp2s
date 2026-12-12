"""Chinese desktop frontend for phimod_pack.package."""

import argparse
from phimod_pack import read_bundle_id, validate_bundle_id
from pathlib import Path
from queue import Empty, Queue
from threading import Thread
import tkinter as tk
from tkinter import filedialog, messagebox, ttk


def _worker(events, args):
    def progress(percent, message):
        events.put(('progress', max(0, min(100, float(percent))), str(message)))

    try:
        from phimod_pack import package
        package(*args[:-1], progress, bundle_id=args[-1])
    except (Exception, SystemExit) as exc:
        events.put(('error', 0, str(exc) or type(exc).__name__))
    else:
        events.put(('done', 100, str(args[2])))


class PackWindow:
    def __init__(self, root):
        self.root = root
        root.title('PhiMod · iOS 打包工具')
        root.protocol('WM_DELETE_WINDOW', self.close)
        panel = ttk.Frame(root, padding=20)
        panel.pack(fill='both', expand=True)
        panel.columnconfigure(1, weight=1)
        self.running = False
        self.events = Queue()
        self.fields = {}
        self.controls = []
        rows = [('ipa', '原始 IPA', ['选择文件']), ('framework', 'Framework', ['选择 ZIP', '选择目录']),
                ('output', '输出 IPA', ['另存为']), ('name', '应用名称', []),
                ('bundle', '应用包名 (Bundle ID)', []),
                ('icon', '应用图标', ['选择图片', '旧图标目录'])]
        for row, (key, title, actions) in enumerate(rows):
            ttk.Label(panel, text=title).grid(row=row, column=0, sticky='w', padx=(0, 12))
            self.fields[key] = tk.StringVar(root)
            entry = ttk.Entry(panel, textvariable=self.fields[key], width=50)
            entry.grid(row=row, column=1, sticky='ew', pady=6)
            self.controls.append(entry)
            for index, action in enumerate(actions):
                button = ttk.Button(panel, text=action,
                                    command=lambda k=key, i=index: self.choose(k, i))
                button.grid(row=row, column=2 + index, padx=(6, 0), sticky='ew')
                self.controls.append(button)
        ttk.Label(panel, text='包名、名称或图标留空时保留原设置。更改包名后请用匹配的标识签名。').grid(
            row=6, column=1, columnspan=3, sticky='w')
        self.share = tk.BooleanVar(root, False)
        check = ttk.Checkbutton(panel, text='在“文件”App 中显示应用的 Documents 文件夹', variable=self.share)
        check.grid(row=7, column=1, columnspan=3, sticky='w', pady=14)
        self.controls.append(check)
        self.bar = ttk.Progressbar(panel, maximum=100)
        self.bar.grid(row=8, column=0, columnspan=4, sticky='ew')
        self.status = tk.StringVar(root, '准备就绪')
        ttk.Label(panel, textvariable=self.status, wraplength=460).grid(
            row=9, column=0, columnspan=2, sticky='w', pady=(12, 0))
        start = ttk.Button(panel, text='开始打包', command=self.start)
        start.grid(row=9, column=2, columnspan=2, sticky='ew', pady=(12, 0), padx=(6, 0))
        self.controls.append(start)

        self.fields['ipa'].trace_add('write', self.load_bundle)

    def load_bundle(self, *_):
        self.fields['bundle'].set('')
        path = Path(self.fields['ipa'].get().strip())
        if path.suffix.lower() != '.ipa' or not path.is_file():
            self.status.set('请选择原始 IPA 文件。')
            return
        try:
            self.fields['bundle'].set(read_bundle_id(path))
            self.status.set('已读取原包名，可直接编辑。')
        except Exception as exc:
            self.status.set(f'读取包名失败，{exc or type(exc).__name__}')

    def choose(self, key, directory):
        if directory:
            path = filedialog.askdirectory(parent=self.root, mustexist=True)
        elif key == 'output':
            path = filedialog.asksaveasfilename(parent=self.root, defaultextension='.ipa',
                                                filetypes=[('IPA', '*.ipa')], confirmoverwrite=False)
        else:
            types = {'ipa': ('IPA', '*.ipa'), 'framework': ('ZIP', '*.zip'),
                     'icon': ('图片', '*.png *.jpg *.jpeg *.webp *.ico')}
            path = filedialog.askopenfilename(parent=self.root, filetypes=[types[key], ('所有文件', '*')])
        if path:
            self.fields[key].set(path)
            if key == 'ipa' and not self.fields['output'].get():
                source = Path(path)
                self.fields['output'].set(str(source.with_name(source.stem + '-PhiMod.ipa')))

    def arguments(self):
        values = {key: var.get().strip() for key, var in self.fields.items()}
        ipa, framework, output = (Path(values[key]) for key in ('ipa', 'framework', 'output'))
        icon = Path(values['icon']) if values['icon'] else None
        if not ipa.is_file() or ipa.suffix.lower() != '.ipa':
            raise ValueError('请选择原始 IPA 文件。')
        if not values['framework'] or not (framework.is_dir() or
                (framework.is_file() and framework.suffix.lower() == '.zip')):
            raise ValueError('请选择 Framework ZIP 文件或目录。')
        if output.suffix.lower() != '.ipa' or output.is_dir() or not output.parent.is_dir():
            raise ValueError('请在已有目录中指定输出 .ipa 文件。')
        if icon and not (icon.is_file() or icon.is_dir()):
            raise ValueError('找不到指定的图标图片或目录。')
        if output.exists() and any(output.samefile(p) for p in (ipa, framework, icon) if p):
            raise ValueError('输出文件不能覆盖输入文件。')
        validate_bundle_id(values['bundle'])
        return ipa, framework, output, values['name'] or None, icon, self.share.get(), values['bundle'] or None

    def busy(self, running):
        self.running = running
        for control in self.controls:
            control.state(['disabled' if running else '!disabled'])

    def start(self):
        if self.running:
            return
        try:
            args = self.arguments()
        except (ValueError, OSError) as exc:
            messagebox.showerror('输入错误', str(exc), parent=self.root)
            return
        if args[2].exists() and not messagebox.askyesno('确认覆盖', f'覆盖已有文件？\n{args[2]}', parent=self.root):
            return
        self.busy(True)
        self.bar['value'] = 0
        self.status.set('正在启动…')
        Thread(target=_worker, args=(self.events, args)).start()
        self.root.after(50, self.poll)

    def poll(self):
        try:
            for _ in range(200):
                kind, percent, message = self.events.get_nowait()
                self.bar['value'] = percent
                if kind == 'progress':
                    self.status.set(f'{percent:.0f}%  {message}')
                    continue
                self.busy(False)
                if kind == 'error':
                    self.status.set('打包失败，请检查后重试。')
                    messagebox.showerror('打包失败', message, parent=self.root)
                else:
                    self.status.set('100%  打包完成，安装前请重新签名')
                    messagebox.showinfo('打包完成', f'已输出未签名 IPA，安装前请重新签名。\n{message}', parent=self.root)
                return
        except Empty:
            pass
        self.root.after(50, self.poll)

    def close(self):
        if self.running:
            messagebox.showwarning('正在打包', '请等待打包结束后再关闭窗口。', parent=self.root)
        else:
            self.root.destroy()


def smoke_test(root):
    import sys
    import tempfile
    import time
    from threading import current_thread, main_thread
    from types import SimpleNamespace
    from unittest.mock import patch

    root.withdraw()
    ui = PackWindow(root)
    calls = []
    statuses = []
    ui.status.trace_add('write', lambda *_: statuses.append(ui.status.get()))

    def fake(*args, bundle_id):
        assert current_thread() != main_thread()
        calls.append((*args[:-1], bundle_id))
        args[-1](42, '正在处理')
        if len(calls) == 1:
            raise RuntimeError('模拟失败')

    with tempfile.TemporaryDirectory() as directory, patch.dict(sys.modules, {
            'phimod_pack': SimpleNamespace(package=fake)}), patch.object(
            messagebox, 'showerror') as error, patch.object(messagebox, 'showinfo') as done:
        base = Path(directory)
        ipa, framework, output = base / '原始.ipa', base / '库.zip', base / '输出.ipa'
        import plistlib
        from zipfile import ZipFile
        with ZipFile(ipa, 'w') as z:
            z.writestr('Payload/Test.app/Info.plist', plistlib.dumps(
                {'CFBundleIdentifier':'games.Pigeon.Phigros'}, fmt=plistlib.FMT_BINARY))
        ui.fields['bundle'].set('previous.app')

        framework.touch()
        for key, path in [('ipa', ipa), ('framework', framework), ('output', output)]:
            ui.fields[key].set(str(path))
        assert ui.fields['bundle'].get() == 'games.Pigeon.Phigros'
        for attempt in range(2):
            if attempt:
                ui.fields['bundle'].set('games.Pigeon.Phimods')
                ui.fields['name'].set('测试')
                ui.fields['icon'].set(str(base))
                ui.fields['framework'].set(str(base))
                ui.share.set(True)
            ui.start()
            deadline = time.monotonic() + 5
            while ui.running and time.monotonic() < deadline:
                root.update()
                time.sleep(.01)
            assert not ui.running and not ui.controls[-1].instate(['disabled'])
        assert calls == [(ipa, framework, output, None, None, False, 'games.Pigeon.Phigros'),
                         (ipa, base, output, '测试', base, True, 'games.Pigeon.Phimods')]
        error.assert_called_once_with('打包失败', '模拟失败', parent=root)
        assert statuses.count('42%  正在处理') == 2
        done.assert_called_once()
        assert ui.bar['value'] == 100
    root.destroy()
    print('GUI smoke test passed')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--smoke-test', action='store_true')
    options = parser.parse_args()
    window = tk.Tk()
    if options.smoke_test:
        smoke_test(window)
    else:
        PackWindow(window)
        window.mainloop()
