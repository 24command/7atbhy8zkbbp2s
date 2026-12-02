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
        self.assertIn('hasAuthoredCut(p) && wantsOSHome(p,key)',body)
        self.assertNotIn('stageFromMenu(',body)
        self.assertIn('MenuHop::Loading,p,tapRevision,false,0};stock()',body)
        start=definition(MENU,'static void startMenuMedia(')
        self.assertLess(start.index('PMPresentTransitionMedia('),start.index('loaded=stageFromMenu('))
        self.assertIn('video=p.entrySequencePath ? nil : p.transitionPath',start)
        self.assertLess(start.index('if(!valid(true))return;'),start.index('loaded=stageFromMenu('))
        self.assertIn('id!=menuMediaID',start)
        route=definition(CUT,'void beginRouteCut(')
        for term in ('bridge.menuAuthored','resumeAuthoredLoad && menuMediaPlan==p','bridge.handle!=activeCutScene(r)',
                     'mediaOnly?nullptr:r.get<P>(owner,"cutOut")', 'authored && !mediaOnly'):
            self.assertIn(term,route)
        gate=definition((SRC/'PMNativeOSTransition.mm').read_text('utf8'),'Ticket begin(')
        self.assertLess(gate.index('if(!mediaOnly){'),gate.index('clone(r,prefab)'))
        content=(SRC/'PMContentRuntime.mm').read_text('utf-8-sig')
        self.assertIn('collect && resolveSiblings && pmnativecoordinator::ownsMenuSelector(r,selector)',content)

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
