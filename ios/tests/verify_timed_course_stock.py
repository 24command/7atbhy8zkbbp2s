"""Execute the course sampling pass on an explicitly supplied stock 4.0.4 image.

python verify_timed_course_stock.py /path/to/UnityFramework
The only emulated game API is Unity Time.deltaTime. Unexpected calls fault.
"""
from pathlib import Path
import hashlib
import struct
import sys
from unicorn import Uc, UC_ARCH_ARM64, UC_MODE_ARM
from unicorn import arm64_const as reg


def run(path):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
    from patch_judge_windows import parse
    raw = path.read_bytes()
    parse(raw)  # verifies exact supported UUID
    print('UnityFramework SHA256', hashlib.sha256(raw).hexdigest())
    u = Uc(UC_ARCH_ARM64, UC_MODE_ARM)
    pc, info, history, klass, statics, stack, stop = range(0x6000000, 0x6007000, 0x1000)
    u.mem_map(pc, 0x7000)
    for addr in (0x1593000, 0x3e2f000):
        u.mem_map(addr, 0x1000)
        u.mem_write(addr, raw[addr:addr+0x1000])
    for addr in (0x48c1000, 0x4bbc000, 0x3983000):
        u.mem_map(addr, 0x1000)
    def put(addr, fmt, *vals):
        u.mem_write(addr, struct.pack('<'+fmt, *vals))
    put(0x4bbceb5, 'B', 1)  # method initialized
    put(0x48c1fe8, 'Q', klass)
    put(klass+0xe0, 'I', 1)
    put(klass+0xb8, 'Q', statics)
    put(pc+0x20, 'Q', info)
    put(pc+0xa6, 'B', 1)
    put(pc+0xa8, 'Q', history)
    put(history+0x18, 'Q', 10)
    # Time.get_deltaTime stub: ldr s0,[pc,#8]; ret; <test delta>.
    put(0x3983e18, 'II', 0x1c000040, 0xd65f03c0)
    frame_times = [1/60]*11 + [1/120]*5 + [1/24]*5
    for i, dt in enumerate(frame_times):
        put(0x3983e20, 'f', dt)
        u.reg_write(reg.UC_ARM64_REG_X0, pc)
        u.reg_write(reg.UC_ARM64_REG_SP, stack+0xff0)
        u.reg_write(reg.UC_ARM64_REG_LR, stop)
        u.emu_start(0x1593484, stop, count=900)
        assert u.reg_read(reg.UC_ARM64_REG_PC) == stop
        mode, p, g, b = struct.unpack('<B3xfff', u.mem_read(statics,16))
        recent = frame_times[max(0,i-9):i+1]
        correction = sum(recent) / (2*len(recent))
        assert mode == 1 and all(abs(x-(base+correction))<1e-7 for x,base in zip((p,g,b),(.04,.09,.14)))
        if i in (0,10,15,20): print('frame', i+1, 'stock P/G/B (seconds)', p, g, b)
    print('21 stock ARM64 frames returned with chart and audio inactive')

if __name__ == '__main__':
    run(Path(sys.argv[1]))
