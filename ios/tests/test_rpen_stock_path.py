"""4.0.4 ARM64 stock noise path. Run with python test_rpen_stock_path.py <UnityFramework> <PMNoiseGeometryTest-executable>.

Emulates the shipped CheckBlocks, ProcessBlockedTouches, SetLowPassFilter and
LerpLowPassFilter.MoveNext. Unity APIs, managed containers, scheduler and the
hook dispatch are test doubles. The host executable decodes and samples the RPEN fixture.
"""
import subprocess
import struct
import sys
from pathlib import Path

from unicorn import Uc, UC_ARCH_ARM64, UC_MODE_ARM, UC_HOOK_CODE
from unicorn import arm64_const as reg


def verify(path, geometry):
    image = Path(path).read_bytes()
    u = Uc(UC_ARCH_ARM64, UC_MODE_ARM)
    pages = set()

    def page(addr):
        base = addr & ~4095
        if base not in pages:
            u.mem_map(base, 4096)
            pages.add(base)

    def load(a, b):
        for base in range(a & ~4095, b, 4096):
            page(base)
        u.mem_write(a, image[a:b])

    def branch(at, target):
        assert struct.unpack_from('<I', image, at)[0] == 0x94000000 | (((target-at)//4) & 0x3ffffff), hex(at)

    for at, target in [(0x15850c4,0x15822cc),(0x1585800,0x14d8ae0),(0x158581c,0x14d8a00),
                       (0x157cb90,0x157ce0c),(0x157e2e8,0x3929ce4),(0x157e334,0x157e444),
                       (0x157e694,0x14ce27c),(0x157e3f8,0x1594184),(0x15948b4,0x391ec60)]:
        branch(at, target)
    load(0x157ce0c,0x157cf44)
    load(0x157e138,0x157e8e0)
    load(0x157e8fc,0x157e9fc)
    load(0x14ce27c,0x14ce2a8)
    load(0x1594184,0x15942c0)
    load(0x15947f8,0x159498c)
    for a in [0x48bb000,0x48c1000,0x48c3000,0x48c9000,0x48d3000,0x48d5000,0x48d7000,0x4bbc000]:
        page(a)
    heap = 0x7000000
    u.mem_map(heap, 0x40000)
    stop = heap + 0x3f000
    X = lambda n: getattr(reg,'UC_ARM64_REG_X'+str(n))
    S = lambda n: getattr(reg,'UC_ARM64_REG_S'+str(n))
    x = lambda n: u.reg_read(X(n))
    def w(addr,fmt,value): u.mem_write(addr,struct.pack('<'+fmt,value))
    def read(addr,fmt): return struct.unpack('<'+fmt,u.mem_read(addr,struct.calcsize(fmt)))[0]
    def putfloat(n,value): u.reg_write(S(n),struct.unpack('<I',struct.pack('<f',value))[0])
    def getfloat(n): return struct.unpack('<f',struct.pack('<I',u.reg_read(S(n))))[0]
    def call(addr, obj):
        u.reg_write(X(0),obj)
        u.reg_write(reg.UC_ARM64_REG_SP,heap+0x30000)
        u.reg_write(reg.UC_ARM64_REG_LR,stop)
        u.emu_start(addr,stop,count=20000)
        assert u.reg_read(reg.UC_ARM64_REG_PC)==stop
        return x(0)

    (judge,preview,render,slots,fm,fingers,ids,points,backing,touches,audio,flt,
     klass,co,camera,control,area) = [heap+0x1000*i for i in range(17)]
    for addr,value in [(judge+0x98,preview),(preview+0x60,render),(render+0x118,slots),
                       (judge+0x38,fm),(fm+0x20,fingers),(fm+0x40,ids),(judge+0xa8,points),
                       (points+0x10,backing),(judge+0x40,audio),(audio+0xc0,flt),
                       (0x48c3068,klass),(0x48c9098,klass),(judge+0xa0,camera),(control+0x38,area)]:
        w(addr,'Q',value)
    w(klass+0xe0,'I',1)
    w(backing+0x18,'I',16)
    w(audio+0xc8,'f',.1)
    w(area+0x24,'f',-3)
    w(area+0x28,'f',-2)
    putfloat(0,1)
    assert call(0x14ce27c,control)==0
    held, judged = set(), []
    w(judge+0x48,'f',1.5)
    decisions, switches, cutoffs, coroutines = [], [], [], []
    frequency = [1500.]  # serialized preset supplied by the fixture

    def position():
        putfloat(0,read(x(0)+4,'f'))
        putfloat(1,read(x(0)+8,'f'))

    def screen_to_world():
        assert x(0)==camera and getfloat(2)==0
        putfloat(0,getfloat(0)/100.)
        putfloat(1,getfloat(1)/100.)

    pending = []
    visits = []
    def predicate(world_x,world_y,out):
        geometry.stdin.write(f"{read(judge+0x48,'f')} {world_x} {world_y}\n")
        geometry.stdin.flush()
        answer = geometry.stdout.readline().strip()
        assert answer in ('0','1')
        hit = answer == '1'
        decisions.append(hit)
        w(out,'Q',control if hit else 0)
        return hit

    def remove():
        judged.pop(x(1))
        w(fingers+0x18,'I',len(judged))

    def coroutine():
        assert x(0)==audio and x(1)==co
        coroutines.append(read(co+0x20,'B'))
        return co

    def set_enabled():
        assert x(0)==flt
        switches.append(x(1))

    def set_cutoff():
        assert x(0)==flt
        frequency[0]=getfloat(0)
        cutoffs.append(frequency[0])

    # Four managed interface calls made by the real TryGetBlockingBlock iterator.
    interfaces = [0x48bb2c0,0x48c12f0,0x48bb588,0x48c1258]
    iterator = heap+0x19000
    iterator_count = [0]
    w(preview+0x58,'Q',heap+0x18000)
    w(heap+0x18000,'Q',klass); w(iterator,'Q',klass)
    tables = {}
    for i,addr in enumerate(interfaces):
        method = heap+0x1a000+i*32
        w(addr,'Q',method); w(method,'Q',heap+0x1b000+i*4)
        tables[method]=method
    def enumerate_blocks():
        iterator_count[0]=0
        return iterator
    def advance():
        iterator_count[0]+=1
        return iterator_count[0]==1
    stubs={heap+0x1b000:enumerate_blocks,heap+0x1b004:advance,
           heap+0x1b008:lambda:control,heap+0x1b00c:lambda:None,
           0x13fc878:lambda:tables[x(1)],0x13cad58:lambda:None,0x14afaac:lambda:touches,
           0x3c2e820:lambda:u.mem_write(x(0),bytes(u.mem_read(x(1),x(2)))),
           0x39f0928:lambda:read(x(0)+0x20,'I'),0x39f08e8:position,
           0x39f08e0:lambda:read(x(0),'I'),0x3929ce4:screen_to_world,
           0x26e1ca8:lambda:x(1) in held,0x26e28d0:lambda:held.add(x(1)),
           0x393699c:lambda:100,0x157a024:lambda:None,
           0x28f2710:lambda:heap+0x20000+64*judged[x(1)],0x28f4760:remove,
           0x397a614:lambda:0,0x391ec10:lambda:putfloat(0,frequency[0]),
           0x13cafc0:lambda:co,0x30816e0:lambda:None,0x397ae94:coroutine,
           0x3974628:set_enabled,0x391ec60:set_cutoff,0x3983e18:lambda:putfloat(0,.05)}
    for addr in stubs:
        if not heap <= addr < heap+0x40000: page(addr)
        u.mem_write(addr,bytes.fromhex('c0035fd6'))  # ret to real caller
    def intercept(_,addr,size,data):
        if addr==0x157e444:
            assert x(0)==judge and x(1)!=0
            pending.append((getfloat(0),getfloat(1),x(1)))
        elif addr==0x157e694:
            assert x(0)==control
            visits.append(getfloat(0))
        elif addr==0x157e698:
            assert x(0)==0  # actual PreviewBlockControl.IsActive returned false
        elif addr==0x157e8dc:
            assert x(0)==0 and read(pending[-1][2],'Q')==0  # original rejected expired carrier
            u.reg_write(X(0),int(predicate(*pending.pop())))
        if addr in stubs:
            result=stubs[addr]()
            if result is not None: u.reg_write(X(0),int(result))
    u.hook_add(UC_HOOK_CODE,intercept)

    def frame(inputs):
        judged[:]=[finger for finger,_,phase in inputs if phase<3]
        for idx,(finger,pos,phase) in enumerate(inputs):
            addr=touches+0x20+68*idx
            w(addr,'I',finger); w(addr+4,'f',pos); w(addr+8,'f',50.)
            w(addr+0x20,'I',phase)
            w(heap+0x20000+64*finger+0x10,'I',finger)
        w(fingers+0x18,'I',len(judged)); w(touches+0x18,'I',len(inputs))
        count=len(coroutines)
        call(0x157ce0c,judge)
        if len(coroutines)>count:
            for _ in range(5):
                if not call(0x15947f8,co): break
            else: raise AssertionError('stock filter coroutine failed to finish')
        return list(judged)

    assert frame([(2,75,0)])==[2]
    assert frame([(1,50,0),(2,75,1)])==[2]
    assert frame([(1,75,1),(2,75,1)])==[2]  # sticky ID bypasses predicate
    assert frame([(1,75,3),(2,75,1)])==[2]
    assert visits==[1.5]*5 and not pending, (visits,pending,decisions)
    assert decisions==[False,True,False,False,False]
    assert coroutines==[1,0] and switches==[1,0] and cutoffs[-1]==22000.
    assert 1500. in cutoffs and any(1500.<f<22000. for f in cutoffs)
    print('Stock CheckBlocks: surviving fingers [2] x 4; filter edges', coroutines, 'cutoffs',cutoffs)

if __name__=='__main__':
    with subprocess.Popen([sys.argv[2],'--stock-fixture'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as geometry:
        try:
            verify(sys.argv[1],geometry)
        finally:
            geometry.stdin.close()
