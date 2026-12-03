"""Active Back only: exercise the production return gate and check the host bindings."""
from pathlib import Path
import tempfile
import unittest
from test_native_os_transition_support import compile_cpp, run_cpp

SRC = Path(__file__).resolve().parents[1] / 'PhiMod/Sources'


class ChapterExit(unittest.TestCase):
    def test_rendered_menu_once_after_exact_trip(self):
        code = '#include "' + (SRC / 'PMNativeOSChapterExit.hpp').as_posix() + '"\n' + r'''
#include <cassert>
using namespace pmchapterexit;
int main(){
    Gate g; assert(!g.claimLoad());
    g.phase=Phase::Playing; assert(g.claimLoad() && !g.claimLoad());
    assert(!g.single(false,true,16)); // Chapter without our Loading
    assert(g.single(true,false,15)); assert(!g.rendered(true,1));
    assert(!g.single(false,false,17)); // intervening selector/game
    assert(g.single(false,true,16) && g.handle==16);
    assert(!g.rendered(false,45) && !g.rendered(true,46) && !g.rendered(true,46));
    assert(!g.rendered(false,47)); // background, locked, or card hidden
    assert(!g.rendered(true,48) && g.rendered(true,49));
    assert(!g.rendered(true,50) && !g.claimLoad() && !g.single(false,true,26));
}
'''
        with tempfile.TemporaryDirectory() as d:
            run_cpp(self, compile_cpp(code, d, 'chapter-exit'))

    def test_marker_and_fallback_drive_the_stock_route_at_most_once(self):
        # Compile the production marker / completion blocks with an in-memory
        # presenter. Translate Objective-C message and block syntax only.
        from test_native_os_boundary import definition
        host = (SRC / 'PMNativeOSChapterExit.inc').read_text('utf8')
        funcs = '\n'.join(definition(host, key) for key in (
            'static bool exitSource(', 'static void endChapterExit(',
            'static void prepareExitOnForeground('))
        for objc, cpp in [('[chapterExit.decode cancel];', 'if(chapterExit.decode)++cancels;'),
                          ('UIApplication.sharedApplication.applicationState==UIApplicationStateActive','foreground'),
                          ('[timeline sample:t]', 'timeline->sample(t)'), ('timeline.view', 'timeline->view'),
                          ('[resume copy]', 'resume'), ('^(void (^resume)(BOOL))', '[=](Resume resume)'),
                          ('^(double t)', '[=](double t)'), ('^(BOOL ok)', '[=](bool ok)'), ('^{', '[=](){')]:
            funcs = funcs.replace(objc, cpp)
        code = '#include "' + (SRC / 'PMNativeOSChapterExit.hpp').as_posix() + '"\n' + r'''
#include <cassert>
#include <cstdint>
#include <functional>
#define nil nullptr
#define NO false
#define BOOL bool
using Resume=std::function<void(bool)>;
using ExitPhase=pmchapterexit::Phase;
struct { pmchapterexit::Gate gate; uint64_t serial=0,source=0; void *decode=nullptr;bool ownsMedia=false;Resume resume; } chapterExit;
struct Runtime{} r,*game=&r;
enum class Mode {map,returning};Mode mode=Mode::map;
uint64_t visit=9;bool busy,foreground=true,available=true,accepted=true;int calls=0,cancels=0;
int revision=1;struct{struct{int revision=1;}shared;} PMContentStore;
struct PMNativeOSEntryTimeline{void *view;void sample(double){}} clip;
struct Page{struct{int load=1;double at=.75,duration=2;}entryTransition;} page;
struct {Page *page;}program{&page};const int PMOSEntryLoadEnd=0;
namespace scene{bool activeRoot(Runtime&){return true;}}
bool leave(Runtime&,bool back){assert(back);++calls;if(accepted)mode=Mode::returning;return accepted;}
std::function<void(Resume)> marker; Resume done;std::function<void()> timer;
#define dispatch_after(t,q,block) timer=block
bool PMPresentTransitionMedia(void*,void*,double d,double at,std::function<void(double)>,std::function<void(Resume)> load,Resume end){
 assert(d==2 && at==.75);if(!available)return false;marker=load;done=end;return true;
}
void PMCancelUnlockMedia(){assert(done);done(false);} void PMDiagnosticsWrite(const char*){}
''' + funcs + r'''
void start(){chapterExit.gate.phase=ExitPhase::Preparing;chapterExit.source=visit;mode=Mode::map;busy=true;}
int main(){
 start();auto old=chapterExit.serial;prepareExitOnForeground(&r,old,nullptr,true,0);
 assert(calls==1 && !busy); // failed decode -> stock Back once
 prepareExitOnForeground(&r,old,&clip,true,0);assert(calls==1 && !marker);
 start();available=false;prepareExitOnForeground(&r,chapterExit.serial,&clip,true,0);assert(calls==2);
 start();available=true;foreground=false;prepareExitOnForeground(&r,chapterExit.serial,&clip,true,0);
 assert(timer && !marker && calls==2);foreground=true;auto wake=timer;wake();assert(marker && calls==2);
 auto stale=marker;accepted=false;marker([](bool){});assert(calls==3 && !busy && mode==Mode::map);
 bool cancelled=false;stale([&](bool ok){cancelled=!ok;});assert(cancelled && calls==3);
 start();accepted=true;prepareExitOnForeground(&r,chapterExit.serial,&clip,true,0);
 marker([](bool){});marker([](bool){assert(false);});assert(calls==4 && mode==Mode::returning);
 done(false);assert(calls==4 && chapterExit.gate.phase==ExitPhase::Idle); // post-submit timeout: no replay
 start();prepareExitOnForeground(&r,chapterExit.serial,&clip,true,0);done(false);assert(calls==5);
 start();prepareExitOnForeground(&r,chapterExit.serial,nullptr,false,0);assert(calls==6);
}
'''
        with tempfile.TemporaryDirectory() as d:
            run_cpp(self, compile_cpp(code, d, 'exit-callbacks'))


    def test_authored_exit_is_not_shared_with_other_routes(self):
        coord = (SRC / 'PMNativeOSCoordinator.mm').read_text('utf-8-sig')
        before, controls = coord.split('void dispatchOwned(', 1)
        self.assertNotIn('beginChapterExit(r)', before)
        self.assertIn('case chrome::Intent::Back:if(mode==Mode::detail)closePanel(r);else if(mode==Mode::map && !beginChapterExit(r))leave(r,true)', controls)
        self.assertIn('case chrome::Intent::List:if(mode==Mode::map && !gated)beginManualCut', controls)
        host = (SRC / 'PMNativeOSChapterExit.inc').read_text('utf8')
        for part in ['PMPresentTransitionMedia(nil,timeline.view', 'if(!chapterExit.gate.claimLoad())return;',
                     'menu.handle==gate.handle', '"lockTouch"', '"get_activeInHierarchy"', '"get_frameCount"',
                     'if(gate.rendered(visible,frame))', 'chapterExit.resume=nil;', 'id!=chapterExit.serial']:
            self.assertIn(part,host)
        self.assertNotIn('resumeAuthoredLoad',host)
        self.assertNotIn('menuMediaID',host)


if __name__ == '__main__':
    unittest.main()
