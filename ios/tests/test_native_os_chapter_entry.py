"""Chapter-card -> authored marker -> exact Single arrival, independent of visit memory."""
import os
from pathlib import Path
import tempfile
import unittest
from test_native_os_boundary import definition
from test_native_os_transition_support import compile_cpp, run_cpp

SRC = Path(__file__).resolve().parents[1] / 'PhiMod' / 'Sources'
MENU = (SRC / 'PMNativeOSChapterEntry.inc').read_text('utf8')
COORD = (SRC / 'PMNativeOSCoordinator.mm').read_text('utf-8-sig')
CUT = (SRC / 'PMNativeOSManualTransition.inc').read_text('utf8')


class MenuEntry(unittest.TestCase):
    def test_actual_itinerary_is_single_use(self):
        # Run the production hop matcher. Loading is expected only for stock;
        # another scene cannot donate provenance to a later gameplay return.
        observe = definition(COORD, 'void chapterSingle(').replace('@"','"')
        claim = definition(MENU, 'static PMNativeOSProgram *takeMenuPlan(').replace(
            '![arrival.plan.chapter isEqual:key]', '(!arrival.plan || arrival.plan->chapter!=key)')
        code = r'''
#include <cassert>
#include <cstdint>
#define nil nullptr
using NSString=int;using NSUInteger=unsigned;
struct Runtime{} r;using P=void*;
struct PMNativeOSProgram{NSString *chapter;};
struct{void *owner=nullptr;}menu;
int stopped=0,cutTicket=0;P menuMediaPlan=nullptr;void stopMenuMedia(){++stopped;}
void closeMenu(Runtime&){menu.owner=nullptr;}
template<class F>bool cutChecked(F f){f();return true;}
bool stockScene(Runtime&,int h,int i,const char*){return h==50&&i==5;}
namespace scene{bool isSongSelector(Runtime&,int h){return h==70;}}
struct {struct {unsigned revision=4;}shared;}PMContentStore;
''' + MENU[MENU.index('enum class MenuHop'):MENU.index('static bool stockScene')] + observe + claim + r'''
int main(){NSString key=1,wrong=2;PMNativeOSProgram p{&key};bool auth=false;
 auto start=[&](bool direct){trip={direct?MenuHop::Selector:MenuHop::Loading,&p,4,direct,0};};
 auto take=[&](int h,NSString*k){return takeMenuPlan(r,h,k,auth);};
 start(true);chapterSingle(r,70);assert(take(70,&key)==&p&&auth);assert(!take(70,&key)&&!auth);
 start(false);chapterSingle(r,50);chapterSingle(r,70);assert(take(70,&key)==&p&&!auth);
 for(int unrelated:{50,6,12,13}){start(true);chapterSingle(r,unrelated);chapterSingle(r,70);assert(!take(70,&key)&&!auth);}
 start(false);chapterSingle(r,70);assert(!take(70,&key));
 start(true);chapterSingle(r,70);assert(!take(71,&key));
 start(true);chapterSingle(r,70);assert(!take(70,&wrong));
 start(true);chapterSingle(r,70);++PMContentStore.shared.revision;assert(!take(70,&key));}
'''
        with tempfile.TemporaryDirectory() as d:
            run_cpp(self, compile_cpp('#include <initializer_list>\n'+code, d, 'menu-hop'))

    def test_exact_button_and_early_media_ownership(self):
        hook=(SRC/'PMHookBackend.mm').read_text('utf-8-sig')
        self.assertIn('chapterMenu(R(),prepared && !chapterAutoRouted?self:nullptr)', hook)
        key=definition(MENU,'static NSString *menuKey(')
        for identity in ('menu.handle!=activeCutScene(r)', '"_chapterInfos"', '"_nowChapterIndex"',
                         'r.get<P>(card,"play")!=button', '"IsActive"', '"IsInteractable"','"leave"'):
            self.assertIn(identity,key)
        body=definition(MENU,'static bool prepareMenuPress(')
        self.assertIn('tapRevision=PMContentStore.shared.revision',body)
        self.assertLess(body.index('!hasAuthoredCut(p)'),body.index('!wantsOSHome(p,key)'))
        self.assertNotIn('stageFromMenu(',body)
        self.assertIn('replayMenuStock(serial,p,tapRevision)',body)
        self.assertIn('menu.stock=[stock copy]',body)
        self.assertIn('gchandle_new(button,true)',body)
        self.assertNotIn('hasChapterScript',key)
        self.assertIn('if(loadClaimed)return;',MENU)
        self.assertNotIn('event',definition(hook,'void onPointerClick(').split('chapterPointer(R(),self,event,^{',1)[1].split('}',1)[0])
        start=definition(MENU,'static void startMenuMedia(')
        self.assertLess(start.index('PMPresentTransitionMedia('),start.index('loaded=stageFromMenu('))
        self.assertIn('video=p.entrySequencePath ? nil : p.transitionPath',start)
        self.assertLess(start.index('if(!valid(true))return;'),start.index('loaded=stageFromMenu('))
        self.assertIn('id!=menuMediaID',start)
        # An escaping ObjC block made inside a reference-capturing C++ lambda
        # borrows that capture slot even when the presenter copies the block.
        self.assertLess(start.index('auto show=^{'),start.index('BOOL shown=PMPresentTransitionMedia('))
        self.assertIn('if(!cutChecked([&]{show();}))',start)
        self.assertIn('selector NOT submitted',start)
        self.assertIn('selector Single submitted',start)
        route=definition(CUT,'void beginRouteCut(')
        for term in ('bridge.menuAuthored','resumeAuthoredLoad && menuMediaPlan==p','bridge.handle!=activeCutScene(r)',
                     'mediaOnly?nullptr:r.get<P>(owner,"cutOut")', 'authored && !mediaOnly'):
            self.assertIn(term,route)
        gate=definition((SRC/'PMNativeOSTransition.mm').read_text('utf8'),'Ticket begin(')
        self.assertLess(gate.index('if(!mediaOnly){'),gate.index('clone(r,prefab)'))
        content=(SRC/'PMContentRuntime.mm').read_text('utf-8-sig')
        self.assertIn('collect && resolveSiblings && pmnativecoordinator::ownsMenuSelector(r,selector)',content)

    def test_deferred_press_callbacks_and_reentry(self):
        # Drive the real ownership / replay branches with a fake GC and queues.
        # Only translate ObjC messages, block syntax and the queue primitives.
        body = '\n'.join(definition(MENU, sig) for sig in (
            'static void clearMenuTap(', 'static P tapButton(',
            'static void replayMenuStock(', 'static bool prepareMenuPress('))
        for old,new in (
            ('void (^stock)(void)','Stock stock'), ('void (^invoke)(void)','Stock invoke'),
            ('^(PMNativeOSProgram *p,NSError *error)','[=](PMNativeOSProgram *p,NSError *error)'),
            ('^{','[=]{'),
            ('error.localizedDescription.UTF8String?:', ''), ('p.transitionError.UTF8String?:', ''),
            ('dispatch_after(dispatch_time(DISPATCH_TIME_NOW,8*NSEC_PER_SEC),dispatch_get_main_queue(),','timer('),
            ('[PMNativeOSProgram loadChapter:key completion:finish]', 'load(finish)'),
            ('[stock copy]', 'stock'), ('[key isEqual:menu.key]', '(key && key==menu.key)'),
            ('[p.chapter isEqual:key]', '(p && p->chapter==key)'),
            ('[menuKey(r,button) isEqual:menu.key]', '(menuKey(r,button)==menu.key)'),
            ('[menuKey(*rt,tapButton(serial)) isEqual:key]', '(menuKey(*rt,tapButton(serial))==key)'),
            ('[PMContentStore.shared hasChapterScript:key]', 'script')):
            body = body.replace(old,new)
        menu = MENU[MENU.index('enum class TapPhase'):MENU.index('static bool stockScene')].replace('void (^stock)(void)','Stock stock')
        code=r'''
#include <cassert>
#include <cstdint>
#include <functional>
#include <algorithm>
#include <string>
#include <vector>
#define nil nullptr
using Stock=std::function<void()>;using P=void*;using NSString=int;using NSError=int;using NSUInteger=unsigned;
NSString a,b,*current=&a;int play,other,owner;bool leaving=false,script=true,authoredPlaying=false,failLoad=false,failCheck=false;
struct PMNativeOSProgram{NSString *chapter;} plan{&a}; PMNativeOSProgram *menuMediaPlan=nullptr;
struct Runtime{int roots=0;void gchandle_free(unsigned h){assert(h==2 && roots--==1);}
 unsigned gchandle_new(P p,bool pinned){assert(p==&play && pinned && roots++==0);return 2;}
 P gchandle_get_target(unsigned h){return h==1?&owner:h==2?&play:nullptr;}
 bool alive(P p){return p!=nullptr;} template<class T>T get(P,const char*){return leaving;}} r;
using Fn=std::function<void(PMNativeOSProgram*,NSError*)>;std::vector<Fn> loads;std::vector<Stock> timers;
void timer(Stock fn){timers.push_back(fn);} void load(Fn fn){if(failLoad)throw 1;loads.push_back(fn);}
int activeCutScene(Runtime&){return 6;} NSString *menuKey(Runtime&,P p,bool=false){return !leaving&&p==&play?current:nullptr;}
bool PMUnlockMediaBusy(){return false;}bool hasAuthoredCut(PMNativeOSProgram*){if(failCheck)throw 1;return false;}
bool wantsOSHome(PMNativeOSProgram*,NSString*){return false;}int menuDestination(PMNativeOSProgram*){return 0;}
namespace scene{bool canStageChapterSelector(Runtime&,int){return false;}}
std::vector<std::string> events;void menuTrace(uint64_t,NSString*,const char*s){events.emplace_back(s);} void stopMenuMedia(){menuMediaPlan=nil;}void startMenuMedia(Runtime*,uint64_t,NSString*,PMNativeOSProgram*,NSUInteger){assert(false);}
struct{struct{NSUInteger revision=1;}shared;}PMContentStore;
template<class F>bool cutChecked(F f){try{f();return true;}catch(...){return false;}}
''' + menu + body + r'''
int main(){menu.runtime=&r;menu.owner=1;menu.handle=6;int called=0;
 Stock hit=[&]{++called;};auto tap=[&](Stock fn){return prepareMenuPress(r,&play,fn);};
 assert(tap(hit)&&tap(hit)&&loads.size()==1); ++PMContentStore.shared.revision;script=false;
 loads[0](&plan,nil);timers[0]();assert(std::count(events.begin(),events.end(),"preflight: content revision changed")==1);
 assert(std::count(events.begin(),events.end(),"dispatching original button listener")==1);assert(called==1 && !r.roots && !trip.plan);assert(!tap(hit));
 script=true;assert(tap(hit));current=&b;assert(tap(hit));loads[1](&plan,nil);assert(called==1&&r.roots==1);
 timers[2]();loads[2](&plan,nil);assert(called==2&&!r.roots);
 current=&a;assert(tap(hit));assert(!prepareMenuPress(r,&other,hit));loads[3](&plan,nil);assert(called==2&&!r.roots);
 assert(tap(hit));current=nil;loads[4](&plan,nil);assert(called==2&&!r.roots);current=&a;
 failCheck=true;assert(tap([&]{++called;assert(tap(hit));leaving=true;}));loads[5](&plan,nil);
 assert(tap(hit)&&!prepareMenuPress(r,&other,hit));timers[5]();assert(loads.size()==6&&called==3&&r.roots==1);
 leaving=false;failLoad=true;assert(tap(hit));assert(called==4&&!r.roots);timers.back()();assert(called==4);
 failLoad=false;assert(tap(hit));clearMenuTap();loads.back()(&plan,nil);timers.back()();assert(called==4&&!r.roots);
}
'''
        with tempfile.TemporaryDirectory() as d:
            run_cpp(self, compile_cpp(code,d,'deferred-play'))

    def test_covered_submission_is_single_and_reentrant_safe(self):
        # Exercise the production hold/completion handlers; the fake presenter
        # retains callbacks for this fixture's lifetime, not past its stack.
        start=definition(MENU,'static void startMenuMedia(')
        handlers=start[start.index('__block bool loadClaimed'):start.index('            if(!shown)')]
        handlers=handlers.replace('__block ','').replace('auto ended=^{','auto ended=[&]{').replace(
            'BOOL shown=PMPresentTransitionMedia(video,timeline.view,cfg.duration,marker,sample,','present(').replace(
            '^(void (^resume)(BOOL)){','[&](Resume resume){').replace('^(BOOL){','[&](bool){').replace(
            '[resume copy]','resume').replace('p.page->entryTransition.reveal!=PMOSEntryRevealNone','true')
        code=r'''
#include <cassert>
#include <functional>
using BOOL=bool;const bool NO=false;using Resume=std::function<void(bool)>;using End=std::function<void(bool)>;
using Hold=std::function<void(Resume)>;Hold hold;End endedNow;std::function<void()> delayed;
void present(Hold h,End e){hold=h;endedNow=e;}int dispatch_get_main_queue(){return 0;}
void dispatch_async(int,std::function<void()> f){delayed=f;}
int menuMediaID,id,rev,serial,key,*rt=&key,p,cutTicket=1;bool authoredPlaying,targetPrepared=true,mapUnderMedia=true;
enum class TapPhase{Dispatching,Leaving};enum class MenuHop{Selector};struct{void*stock;int serial;TapPhase phase;}menu;
struct{MenuHop hop;int plan,rev;bool owned;int handle;}trip;Resume resumeAuthoredLoad;const auto nil=nullptr;
int staged,ready,failed,logs,watches;bool eligible,accepted,reenter;
bool valid(bool owned){return owned&&eligible;}template<class F>void cutChecked(F f){f();}
bool stageFromMenu(int&,int,int){++staged;if(reenter)endedNow(true);return accepted;}
void fallback(const char*){++failed;++menuMediaID;}void menuTrace(int,int,const char*){++logs;}
void continueEntrance(int&,bool){++ready;}void cancelRouteCut(){assert(false);}void stopMenuMedia(){assert(false);}
void watchMenuStaging(int,int,int,int){++watches;}
void run(int mode){staged=ready=failed=logs=watches=0;id=++menuMediaID;accepted=mode!=1;eligible=mode!=2;reenter=mode==3;
''' + handlers + r'''
 if(mode==4)++menuMediaID;
 Resume resume=[](bool b){assert(!b);};hold(resume);hold(resume);
 if(delayed){auto f=delayed;delayed=nullptr;f();}else endedNow(true);
 assert(staged==(mode==2||mode==4?0:1));assert(failed==(mode==1||mode==2));
 assert(ready==(mode==0||mode==3));assert(logs==ready&&watches==ready);
 hold=nullptr;endedNow=nullptr;}
int main(){for(int mode=0;mode<5;++mode)run(mode);}
'''
        with tempfile.TemporaryDirectory() as d:
            run_cpp(self, compile_cpp(code,d,'covered-play'))

    @unittest.skipUnless(os.getenv('PHIGROS_404_ANALYSIS'), 'needs retail dump.cs and matching player')
    def test_dump_and_retail_card_dispatch(self):
        base=Path(os.environ['PHIGROS_404_ANALYSIS'])
        dump=(base/'dump.cs').read_text('utf-8-sig')
        fields=dump.split('public class ChapterInfo :',1)[1].split('// Methods',1)[0]
        self.assertIn('public Button play; // 0x60',fields)
        self.assertIn('public Button open; // 0xB8',fields)
        self.assertIn('public void LoadSongSelector(string chapterCode)',dump)
        self.assertIn('public static string nowChapterCode; // 0x28',dump)
        with (base/'UnityFramework').open('rb') as f:
            for pc,word in {0x3a48e14:'284841b9',0x3a48e98:'5a2dfd17',0x3a48f30:'342dfd97', # left-only pointer and submit call Invoke, not Press
                 0x155fbc0:'010c40f9',0x155fbc8:'84fcff17', # closure key -> LoadSongSelector
                 0x155eea8:'6a620239',0x155eeb4:'141500f9', # leave, nowChapterCode
                 0x155f004:'1c000094',0x155f008:'733640f9',0x155f034:'7eb90a94', # StartNextScene + cutOut clone
                 0x155f05c:'01008052',0x155f0d4:'141100f9'}.items(): # Play(0), nextScene
                f.seek(pc);self.assertEqual(f.read(4).hex(),word,hex(pc))

    def test_production_tick_without_visual_and_deferred_native_reveal(self):
        trans=(SRC/'PMNativeOSTransition.mm').read_text('utf8')
        code = '#include "'+(SRC/'PMNativeOSTransition.hpp').as_posix()+'"\n'+r'''
#include <cassert>
#include <memory>
#include <stdexcept>
using namespace pmnativeostran;using Ticket=int;using P=void*;
struct Runtime{int queries=0;bool alive(P obj){++queries;return obj!=nullptr;}P type(const char*,const char*){return this;}
P stat(P,const char*){return this;}template<class T>T unbox(P){return 1;}};
struct Cut{Runtime r;int id=1;Gate gate{true,true};double previous=0;int coveredFrame=-1;
 bool suspended=false,mediaOnly=true,revealOnly=false;P visual=nullptr,opening=nullptr,closing=nullptr;
 void sample(P,double){} };
std::shared_ptr<Cut> live;double clockTime=0;double CACurrentMediaTime(){return clockTime;}
struct{struct{int applicationState=0;}sharedApplication;}UIApplication;const int UIApplicationStateActive=0;
int done=0,enabled=0;void finish(std::shared_ptr<Cut>,bool ok){done=ok?1:-1;live.reset();}
void flag(Runtime&,P,const char*,bool b){if(b)++enabled;}
void request(int){assert(false);}void PMDiagnosticsWrite(const char*){}
void require(bool ok,const char*m){if(!ok)throw std::runtime_error(m);}template<class F>bool checked(F f){try{f();return true;}catch(...){return false;}}
''' + definition(trans,'void tick(') + definition(trans,'bool reveal(') + r'''
int main(){
 auto c=live=std::make_shared<Cut>();assert(c->gate.request());++clockTime;tick(c);
 assert(live==c && !done && !c->r.queries);assert(c->gate.ready());assert(reveal(1,false));assert(done==1&&!enabled);
 c=live=std::make_shared<Cut>();c->mediaOnly=false;c->revealOnly=true;c->visual=&c;c->opening=&c;
 assert(c->gate.request());tick(c);assert(c->r.queries==1 && !enabled);assert(c->gate.ready());assert(reveal(1,true));
 assert(live==c && enabled==1);++clockTime;tick(c);assert(!live && done==1);
 c=live=std::make_shared<Cut>();c->mediaOnly=false;tick(c);assert(!live && done==-1);
}
'''
        with tempfile.TemporaryDirectory() as d:
            run_cpp(self,compile_cpp(code,d,'menu-clock'))
