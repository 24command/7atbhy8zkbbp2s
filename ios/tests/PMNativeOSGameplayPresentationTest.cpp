#include "../PhiMod/Sources/PMNativeOSGameplayPresentation.hpp"
#include <cassert>
#include <iostream>
#include <limits>
using namespace pmnativegameplay;
struct Label {
    std::string text="native";
    int reads=0,writes=0;
    float alpha=.4f,scale=2;
    int score=987654,difficulty=3;
};
// Model the runtime's text-only final-writer contract, including reassertion
// between redraws. Runtime wiring/order is checked separately against source.
void tail(Text &policy,Label &label,double now) {
    if(!policy.ownsText())return;
    policy.render(now);
    if(!policy.animation.started)return;
    ++label.reads;
    if(label.text!=policy.animation.shown){label.text=policy.animation.shown;++label.writes;}
}
int main(){
    Text normal;Label label;
    assert(!normal.ownsText()&&!normal.render(0)&&!normal.animation.started);
    for(int i=0;i<100;++i){label.text="storyboard/shader";tail(normal,label,i);}
    assert(label.text=="storyboard/shader"&&!label.reads&&!label.writes);
    for(auto mode:{Mode::hidden,Mode::question}){
        Text policy;policy.mode=mode;label=Label{};tail(policy,label,0);
        const std::string expected=mode==Mode::hidden?"":"?";
        assert(label.text==expected&&label.writes==1);
        tail(policy,label,.01);assert(label.writes==1);
        label.text="storyboard";tail(policy,label,.02);assert(label.text==expected&&label.writes==2);
        assert(label.alpha==.4f&&label.scale==2&&label.score==987654&&label.difficulty==3);
    }
    Text scramble;scramble.mode=Mode::scramble;
    auto &a=scramble.animation;a.characters={"A","β","👩‍💻","é"};a.length=15;a.random=52;
    label=Label{};tail(scramble,label,0);auto first=label.text;
    assert(first.size()>=15&&a.started);
    label.text="shader";tail(scramble,label,.079);assert(label.text==first&&a.last==0);
    tail(scramble,label,.08);assert(a.last==.08&&label.text!=first);
    auto second=label.text;label.text="attachUI";tail(scramble,label,.08);assert(label.text==second);
    assert(label.alpha==.4f&&label.scale==2&&label.score==987654&&label.difficulty==3);
    assert(!scramble.render(-1)&&!scramble.render(std::numeric_limits<double>::quiet_NaN()));
    assert(scramble.render(10000)&&!scramble.render(10000));
    Text copy=scramble;assert(scramble.render(10001)&&copy.render(10001));assert(copy.animation.shown==a.shown);
    Text unicode;unicode.mode=Mode::scramble;unicode.animation.characters={"👩‍💻"};unicode.animation.length=2;
    assert(unicode.render(0)&&unicode.animation.shown=="👩‍💻👩‍💻");
    // Field independence and clearing/retry start with no prior override/clock.
    Text title;Text difficulty;difficulty.mode=Mode::question;Label left,right;
    tail(title,left,0);tail(difficulty,right,0);assert(!left.reads&&right.text=="?");
    difficulty=Text{};right.text="next chart";tail(difficulty,right,1);assert(right.text=="next chart");
    pmnativedetail::presentation::Clock clock;double elapsed;
    assert(clock.advance(10,elapsed)&&elapsed==0);assert(clock.advance(11,elapsed)&&elapsed==1);
    clock={};assert(clock.advance(20,elapsed)&&elapsed==0);
    assert(pmnativedetail::presentation::originalInterval==.08);
    assert(pmnativedetail::presentation::originalSourceLength==15);
    assert(pmnativedetail::presentation::originalByteCounts[0]==20&&pmnativedetail::presentation::originalByteCounts[1]==15);
    std::cout<<"GameplayPresentation: normal zero-read/write, modes, final-writer reassertion, cadence, Unicode, independent fields and reset passed\n";
}
