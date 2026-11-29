#include "../PhiMod/Sources/PMNativeOSDetailPresentation.hpp"
#include <cassert>
#include <iostream>
#include <limits>
using namespace pmnativedetail::presentation;
int main(){
    const double nan=std::numeric_limits<double>::quiet_NaN();
    const double inf=std::numeric_limits<double>::infinity();
    Clock clock;double elapsed=-1;
    assert(!clock.advance(nan,elapsed));assert(!clock.advance(inf,elapsed));
    assert(!clock.advance(-1,elapsed));assert(!clock.started);
    assert(clock.advance(100,elapsed)&&elapsed==0);
    assert(clock.advance(100.25,elapsed)&&elapsed==.25);
    assert(!clock.advance(100.1,elapsed)&&clock.last==100.25);
    assert(clock.advance(100.25,elapsed)&&elapsed==.25);
    Text normal;normal.base="original";
    assert(normal.render(0)&&normal.shown=="original");
    assert(!normal.render(100));assert(normal.render(100,true));
    Text custom;custom.mode=Mode::custom;custom.base="自定义 👩‍💻";
    assert(custom.render(0)&&custom.shown==custom.base);assert(!custom.render(1));
    custom.base="";assert(custom.render(1,true)&&custom.shown.empty());
    Text t;t.mode=Mode::scramble;t.characters={"A","β","👩‍💻","é"};t.length=20;
    t.validate();assert(t.render(0));std::string initial=t.shown;
    assert(!t.render(.079));assert(t.shown==initial);
    assert(t.render(.08));assert(t.shown!=initial);
    std::string second=t.shown;assert(!t.render(.08));assert(t.shown==second);
    assert(!t.render(.07));assert(!t.render(nan));assert(!t.render(inf));
    assert(t.render(10000));assert(!t.render(10000)); // no catch-up storm
    Text stable=t;assert(t.render(10001)&&stable.render(10001));assert(t.shown==stable.shown);
    t.interval=.5;assert(!t.render(10001.49));assert(t.render(10001.5));
    Text unicode;unicode.mode=Mode::scramble;unicode.characters={"👩‍💻"};unicode.length=2;
    assert(unicode.render(0)&&unicode.shown=="👩‍💻👩‍💻");
    for(double invalid:{0.,-1.,nan,inf}){
        Text bad=t;bad.interval=invalid;bool threw=false;
        try{bad.validate();}catch(const std::invalid_argument&){threw=true;}assert(threw);
    }
    for(int invalid=0;invalid<4;++invalid){
        Text bad=t;
        if(invalid==0)bad.characters.clear();
        if(invalid==1)bad.length=0;
        if(invalid==2)bad.length=4097;
        if(invalid==3)bad.characters={""};
        bool threw=false;try{bad.validate();}catch(const std::invalid_argument&){threw=true;}assert(threw);
    }
    assert(originalInterval==.08&&originalSourceLength==15);
    assert(originalByteCounts[0]==20&&originalByteCounts[1]==15&&originalByteCounts[2]==15);
    assert(std::string(originalCharacters)=="あいうえおかきくけこさしすせそたちつてとなにぬねのはひふへほまみむめもやゆよん");
    std::cout<<"DetailPresentation: clock, modes, cadence, Unicode, validation, original constants passed\n";
}
