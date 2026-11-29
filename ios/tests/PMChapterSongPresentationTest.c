/* Focused real-Lua schema tests. No host/file/media operations are performed. */
#include "../PhiMod/Core/PMChapterVM.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

static PMOSPage page, saved;
static unsigned checks;

static void accepts(const char *source) {
    PMOSSession *s = PMOSStart(source, strlen(source), 64, &page);
    if (!s) fprintf(stderr, "Unexpected rejection: %s\n%s\n", source, page.error);
    assert(s && !page.error[0]);
    PMOSStop(s);
    ++checks;
}

static void rejects(const char *source, const char *message) {
    PMOSSession *s = PMOSStart(source, strlen(source), 64, &page);
    if (s || !strstr(page.error, message))
        fprintf(stderr, "Expected '%s': %s\nActual: %s\n", message, source, page.error);
    assert(!s && strstr(page.error, message));
    assert(!page.songPresentationCount);
    PMOSSongPresentation zero = {0};
    for (int i = 0; i < PMOSMaxSongPresentations; ++i)
        assert(!memcmp(&page.songPresentations[i], &zero, sizeof(zero)));
    ++checks;
}

static void badField(const char *field, const char *message) {
    char source[4096];
    int n = snprintf(source, sizeof(source), "songPresentation{song=1,%s}", field);
    assert(n > 0 && (size_t)n < sizeof(source));
    rejects(source, message);
}

static void defaults(void) {
    accepts("-- No presentation declarations");
    assert(page.songPresentationCount == 0);
    assert(page.nativeChapter == 9 && page.nativePhase == 1);
    assert(!page.count && !page.nodes && !page.challengeCount && !page.audioCueCount);
    assert(!page.songInterruptionCount && !page.unlockAnimationCount);
    assert(page.initialScreen == -1 && page.entryTransition.screen == -1);
    assert(!page.enterScene.declared && page.enterScene.sourceScreen == -1);
    accepts("songPresentation{song=1}");
    assert(page.songPresentationCount == 1);
    const PMOSSongPresentation *v = &page.songPresentations[0];
    assert(v->song == 1 && !v->hasDifficulty && !v->hasCover);
    assert(!v->hasTitle && !v->hasComposer && !v->hasCharter);
    assert(!v->hasDifficultyText && !v->hasShowAT && !v->hasTransition);
    assert(v->transition.style == PMOSPresentationNative);
    assert(v->transition.load == PMOSPresentationBefore && !v->transition.waitReady);
    assert(!page.count && !page.nodes && !page.challengeCount && !page.songInterruptionCount);
    accepts("songPresentation{song=1.0,difficulty='',title={mode='normal'},"
            "composer={mode='custom'},charter={mode='scramble'},difficultyText='',showAT=false}");
    v = &page.songPresentations[0];
    assert(v->hasDifficulty && !v->difficulty[0]);
    assert(v->hasTitle && v->title.mode == PMOSPresentationNormal && !v->title.hasText);
    assert(v->hasComposer && v->composer.mode == PMOSPresentationCustom && !v->composer.hasText);
    assert(v->hasCharter && v->charter.mode == PMOSPresentationScramble);
    assert(v->title.interval == .08 && v->composer.interval == .08 && v->charter.interval == .08);
    assert(!v->charter.hasInterval && !v->charter.hasCharacters && !v->charter.hasText);
    assert(v->hasDifficultyText && !v->difficultyText[0]);
    assert(v->hasShowAT && !v->showAT);
    accepts("songPresentation{song=1,title='',composer='作曲',charter='谱师',showAT=true}");
    v = &page.songPresentations[0];
    assert(v->hasTitle && v->title.mode == PMOSPresentationCustom && v->title.hasText);
    assert(!v->title.text[0] && !v->title.hasInterval && v->title.interval == .08);
    assert(!strcmp(v->composer.text, "作曲") && !strcmp(v->charter.text, "谱师"));
    assert(v->hasShowAT && v->showAT);
}

static void ownership(void) {
    char source[] = "local t={mode='scramble',text='曲名😀',characters='甲乙AB😀',interval=.125};"
        "local tr={style='black'};local p={song=2,difficulty='IN',cover='封面.PNG',title=t,"
        "composer='composer',charter={mode='normal'},difficultyText='AT 16',showAT=true,transition=tr};"
        "songPresentation(p);t.text='changed';t.characters='x';t.interval=1;"
        "tr.style='native';p.cover='changed.png';p.song=3;songPresentation(p)";
    accepts(source);
    memset(source, 'x', sizeof(source));
    assert(page.songPresentationCount == 2);
    const PMOSSongPresentation *v = &page.songPresentations[0];
    assert(v->song == 2 && v->hasDifficulty && !strcmp(v->difficulty, "IN"));
    assert(v->hasCover && !strcmp(v->cover, "封面.PNG"));
    assert(v->title.mode == PMOSPresentationScramble && v->title.hasText);
    assert(!strcmp(v->title.text, "曲名😀") && !strcmp(v->title.characters, "甲乙AB😀"));
    assert(v->title.hasCharacters && v->title.hasInterval && v->title.interval == .125);
    assert(v->hasComposer && !strcmp(v->composer.text, "composer"));
    assert(v->hasCharter && v->charter.mode == PMOSPresentationNormal);
    assert(v->hasDifficultyText && !strcmp(v->difficultyText, "AT 16"));
    assert(v->hasTransition && v->transition.style == PMOSPresentationBlack);
    assert(v->transition.load == PMOSPresentationCovered && v->transition.waitReady);
    assert(v->transition.hasStyle && !v->transition.hasLoad && !v->transition.hasWaitReady);
    assert(page.songPresentations[1].transition.style == PMOSPresentationNative);
    assert(!strcmp(page.songPresentations[1].title.text, "changed"));
    saved = page;
    accepts("songPresentation{song=1}");
    assert(saved.songPresentationCount == 2 && !strcmp(saved.songPresentations[0].title.text, "曲名😀"));
    /* Exact chart labels stay exact; do not normalize/remap or treat omitted as wildcard. */
    accepts("songPresentation{song=1};songPresentation{song=1,difficulty='IN'};"
            "songPresentation{song=1,difficulty='in'};songPresentation{song=2,difficulty='IN'}");
    assert(page.songPresentationCount == 4 && !strcmp(page.songPresentations[2].difficulty, "in"));
}

static void transitions(void) {
    const char *valid[] = {"{}", "{style='native'}", "{load='before',waitReady=false}",
        "{style='native',load='before',waitReady=false}", "{style='black'}",
        "{style='black',load='before',waitReady=false}",
        "{style='black',load='covered',waitReady=false}",
        "{style='black',load='before',waitReady=true}",
        "{style='black',load='covered',waitReady=true}"};
    for (size_t i = 0; i < sizeof(valid)/sizeof(*valid); ++i) {
        char source[256];
        snprintf(source, sizeof(source), "songPresentation{song=1,transition=%s}", valid[i]);
        accepts(source);
        const PMOSPresentationTransition *t = &page.songPresentations[0].transition;
        assert(page.songPresentations[0].hasTransition);
        assert(t->style == (i < 4 ? PMOSPresentationNative : PMOSPresentationBlack));
        if (i < 4) assert(t->load == PMOSPresentationBefore && !t->waitReady);
        if (i == 4) assert(t->load == PMOSPresentationCovered && t->waitReady && !t->hasWaitReady);
        if (i >= 5) {
            assert(t->hasStyle && t->hasLoad && t->hasWaitReady);
            assert(t->load == ((i == 6 || i == 8) ? PMOSPresentationCovered : PMOSPresentationBefore));
            assert(t->waitReady == (i >= 7));
        }
    }
    const char *bad[] = {"{style='native',load='covered'}", "{style='native',waitReady=true}",
        "{style='native',load='covered',waitReady=true}", "{load='covered'}", "{waitReady=true}"};
    for (size_t i = 0; i < sizeof(bad)/sizeof(*bad); ++i) {
        char field[256]; snprintf(field, sizeof(field), "transition=%s", bad[i]);
        badField(field, "native transition requires");
    }
}

static void badTypesAndKeys(void) {
    rejects("songPresentation()", "expects one table");
    rejects("songPresentation(false)", "expects one table");
    rejects("songPresentation({}, {})", "expects one table");
    rejects("songPresentation{}", "requires song");
    const char *songs[] = {"0", "-1", "65", "1.5", "'1'", "false", "{}", "0/0", "1/0", "1e100"};
    for (size_t i = 0; i < sizeof(songs)/sizeof(*songs); ++i) {
        char source[128]; snprintf(source, sizeof(source), "songPresentation{song=%s}", songs[i]);
        rejects(source, "song must be an integer");
    }
    const char *fields[] = {"difficulty=2", "cover=false", "title=true", "composer=1", "charter=function() end",
        "difficultyText={}", "showAT=1", "transition='black'", "title={}", "title={mode=true}",
        "title={mode='Normal'}", "title={mode='custom',text=3}", "title={mode='scramble',characters={}}",
        "title={mode='scramble',characters=''}", "title={mode='scramble',interval='.05'}",
        "transition={style=1}", "transition={style='Black'}", "transition={load=true}",
        "transition={load='after'}", "transition={waitReady=0}",
        "extra=true", "[1]=true", "[false]=true", "['song\\0']=2", "['\\255']=2",
        "title={mode='normal',extra=1}", "title={mode='normal',[1]=2}",
        "title={mode='normal',['text\\0']='x'}", "title={mode='normal',['\\255']=2}",
        "title={mode='normal\\0'}", "transition={style='black',extra=true}",
        "transition={style='black',[1]=true}", "transition={['style\\0']='black'}",
        "transition={style='black\\0'}", "transition={load='before\\0'}"};
    for (size_t i = 0; i < sizeof(fields)/sizeof(*fields); ++i) badField(fields[i], "songPresentation");
    const char *times[] = {"0", "-0.1", "600.0001", "1e308", "0/0", "1/0", "-1/0"};
    for (size_t i = 0; i < sizeof(times)/sizeof(*times); ++i) {
        char field[256]; snprintf(field, sizeof(field), "title={mode='scramble',interval=%s}", times[i]);
        badField(field, "finite seconds in (0,600]");
    }
    accepts("songPresentation{song=64,title={mode='scramble',interval=600}};");
    assert(page.songPresentations[0].title.interval == 600);
}

static void utf8AndPaths(void) {
    const char *badBytes[] = {"\\0", "a\\0b", "\\128", "\\192\\128", "\\194", "\\226\\130",
        "\\224\\128\\128", "\\237\\160\\128", "\\240\\128\\128\\128", "\\244\\144\\128\\128",
        "\\245\\128\\128\\128", "\\255"};
    const char *formats[] = {"difficulty='%s'", "cover='%s.png'", "title='%s'", "composer='%s'",
        "charter='%s'", "difficultyText='%s'", "title={mode='custom',text='%s'}",
        "charter={mode='scramble',characters='%s'}"};
    for (size_t i = 0; i < sizeof(badBytes)/sizeof(*badBytes); ++i)
        for (size_t j = 0; j < sizeof(formats)/sizeof(*formats); ++j) {
            char field[256]; snprintf(field, sizeof(field), formats[j], badBytes[i]);
            badField(field, "songPresentation");
        }
    const char *paths[] = {"", ".png", "../a.png", "/a.png", "dir/a.png", "dir\\\\a.png", "C:a.png",
        "https://x/a.png", "@stock/a.png", "a.jpg", "a.png.exe", "a.png ", "a\\10.png", "a\\127.png",
        "a\\194\\128.png", "a?.png", "a*.png", "a|b.png", "a<b.png", "a>b.png", "a\"b.png"};
    for (size_t i = 0; i < sizeof(paths)/sizeof(*paths); ++i) {
        char field[256]; snprintf(field, sizeof(field), "cover='%s'", paths[i]);
        badField(field, "songPresentation");
    }
    accepts("songPresentation{song=1,cover='不存在的封面.PnG',title='\\194\\128\\224\\160\\128\\244\\143\\191\\191'}");
    assert(page.songPresentations[0].hasCover); /* Does not read/check the file. */
}

static void capacitiesAndDuplicates(void) {
    const char *formats[] = {"difficulty=s", "cover=s..'.png'", "title=s", "composer=s", "charter=s",
        "difficultyText=s", "title={mode='custom',text=s}", "title={mode='scramble',characters=s}"};
    const int caps[] = {96, 252, 256, 256, 256, 256, 256, 1024};
    for (size_t i = 0; i < sizeof(caps)/sizeof(*caps); ++i) {
        for (int extra = 0; extra <= 1; ++extra) {
            char source[256];
            snprintf(source, sizeof(source), "local s='';for i=1,%d do s=s..'x' end;"
                     "songPresentation{song=1,%s}", caps[i] - 1 + extra, formats[i]);
            if (extra) rejects(source, "oversized"); else accepts(source);
        }
    }
    accepts("for i=1,32 do songPresentation{song=i} end");
    assert(page.songPresentationCount == 32 && page.songPresentations[31].song == 32);
    rejects("for i=1,33 do songPresentation{song=i} end", "maximum 32");
    rejects("songPresentation{song=1};songPresentation{song=1}", "duplicate");
    rejects("songPresentation{song=1};songPresentation{song=1,difficulty=''}", "duplicate");
    rejects("songPresentation{song=1,difficulty='IN'};songPresentation{song=1,difficulty='IN'}", "duplicate");
    rejects("songPresentation{song=1};songPresentation{song=2,title={mode='bad'}}", "mode must be");
    rejects("songPresentation{song=1};unknownFunction()", "nil value");
}

static void gameplay(void) {
    accepts("songPresentation{song=1}");
    assert(!page.songPresentations[0].hasGameplay);
    accepts("songPresentation{song=1,gameplay={}}");
    const PMOSSongPresentation *v=&page.songPresentations[0];
    assert(v->hasGameplay && !v->gameplay.hasTitle && !v->gameplay.hasDifficulty);
    assert(v->gameplay.title.mode==PMOSPresentationNormal && v->gameplay.difficulty.mode==PMOSPresentationNormal);
    accepts("songPresentation{song=1,title='detail only',difficultyText='SP',"
            "gameplay={title='normal',difficulty={mode='question'}}}");
    v=&page.songPresentations[0];
    assert(v->gameplay.hasTitle && v->gameplay.hasDifficulty);
    assert(v->gameplay.title.mode==PMOSPresentationNormal && v->gameplay.difficulty.mode==PMOSPresentationQuestion);
    assert(!strcmp(v->title.text,"detail only") && !strcmp(v->difficultyText,"SP"));
    accepts("songPresentation{song=1,gameplay={title={mode='scramble',characters='あ👩‍💻é',interval=.12},difficulty='hidden'}}");
    v=&page.songPresentations[0];
    assert(v->gameplay.title.mode==PMOSPresentationScramble && v->gameplay.title.hasCharacters);
    assert(!strcmp(v->gameplay.title.characters,"あ👩‍💻é") && v->gameplay.title.interval==.12);
    assert(v->gameplay.difficulty.mode==PMOSPresentationHidden && !v->hasDifficultyText);
    saved=page;
    accepts("songPresentation{song=1,gameplay={difficulty='scramble'}};songPresentation{song=2,gameplay={title='hidden'}}");
    v=&page.songPresentations[0];
    assert(!v->gameplay.hasTitle && !v->gameplay.difficulty.hasCharacters);
    assert(v->gameplay.difficulty.interval==.08 && !v->gameplay.difficulty.hasInterval);
    assert(!strcmp(saved.songPresentations[0].gameplay.title.characters,"あ👩‍💻é"));
    accepts("songPresentation{song=1,gameplay={title={mode='scramble',interval=600},difficulty={mode='normal'}}}");
    badField("gameplay=false", "gameplay expects a table");
    badField("gameplay='normal'", "gameplay expects a table");
    badField("gameplay={composer='hidden'}", "unknown songPresentation gameplay field");
    badField("gameplay={[1]='hidden'}", "must be a string");
    badField("gameplay={title=true}", "mode string or table");
    badField("gameplay={title=2}", "mode string or table");
    badField("gameplay={title={}}", "table requires mode");
    badField("gameplay={title='custom'}", "must be normal, hidden, scramble or question");
    badField("gameplay={difficulty='Normal'}", "must be normal, hidden, scramble or question");
    badField("gameplay={title={mode=1}}", "must be a string");
    badField("gameplay={title={mode='hidden',text='x'}}", "unknown songPresentation gameplay text field");
    badField("gameplay={title={mode='normal',interval=.1}}", "require scramble");
    badField("gameplay={difficulty={mode='question',characters='ABC'}}", "require scramble");
    badField("gameplay={title={mode='hidden',characters='ABC'}}", "require scramble");
    badField("gameplay={title={mode='scramble',interval='0.08'}}", "must be a number");
    badField("gameplay={title={mode='scramble',interval=false}}", "must be a number");
    badField("gameplay={title={mode='scramble',interval=0}}", "finite seconds");
    badField("gameplay={title={mode='scramble',interval=-1}}", "finite seconds");
    badField("gameplay={title={mode='scramble',interval=601}}", "finite seconds");
    badField("gameplay={title={mode='scramble',interval=0/0}}", "finite seconds");
    badField("gameplay={title={mode='scramble',interval=1/0}}", "finite seconds");
    badField("gameplay={title={mode='scramble',characters=''}}", "empty, oversized or contains NUL");
    badField("gameplay={title={mode='scramble',characters='A\\0B'}}", "contains NUL");
    badField("gameplay={title={mode='scramble',characters='\\255'}}", "valid UTF-8");
    badField("gameplay={title={mode='scramble',characters=(function() local s='' for i=1,1024 do s=s..'a' end return s end)()}}", "oversized");
    badField("gameplay={title={mode='scramble',characters=true}}", "must be a string");
    badField("gameplay={title={mode='scramble',[1]='A'}}", "must be a string");
    // Detail modes stay unchanged: no hidden/question leak into the old schema.
    badField("title={mode='hidden'}", "normal, custom or scramble");
    badField("title={mode='question'}", "normal, custom or scramble");
    rejects("songPresentation{song=1,gameplay={title='hidden'}};songPresentation{song=1}", "duplicate");
    const char *source="songPresentation{song=1,gameplay={title='hidden'}};"
        "hotspot{onClick=function() songPresentation{song=2,gameplay={title='question'}} end}";
    PMOSSession *session=PMOSStart(source,strlen(source),64,&page);
    assert(session);PMOSAction action;
    assert(!PMOSClick(session,0,&action) && strstr(action.error,"declarations are closed"));
    assert(page.songPresentationCount==1 && page.songPresentations[0].gameplay.title.mode==PMOSPresentationHidden);
    PMOSStop(session);
    accepts("songPresentation{song=1}");
    assert(!page.songPresentations[0].hasGameplay && !page.songPresentations[0].gameplay.hasTitle);
}

static int commits;
static int commit(void *context, const PMOSProgressChange *changes, size_t count) {
    (void)context;
    assert(count == 1 && !strcmp(changes[0].key, "test") && changes[0].value == 1);
    ++commits;
    return 1;
}

static void declarationOnlyAndIsolation(void) {
    const char *source = "songPresentation{song=1,title='original'};"
        "hotspot{onClick=function() songPresentation{song=2} end};hotspot{open=2}";
    PMOSSession *s = PMOSStart(source, strlen(source), 64, &page);
    assert(s);
    PMOSAction action;
    assert(!PMOSClick(s, 0, &action) && strstr(action.error, "declarations are closed"));
    assert(page.songPresentationCount == 1 && !strcmp(page.songPresentations[0].title.text, "original"));
    assert(PMOSClick(s, 1, &action) && action.song == 2);
    PMOSStop(s);
    accepts("if io or os or package or require or dofile or loadfile or debug then missing() end;"
            "songPresentation{song=1,cover='not-present.png'}");
    PMOSProgress callbacks = {0, 0, commit};
    source = "progress.set('test',1);songPresentation{song=1};songPresentation{song=1}";
    s = PMOSStartWithProgress(source, strlen(source), 64, &page, callbacks);
    assert(!s && !commits && !page.songPresentationCount);
    source = "progress.set('test',1);songPresentation{song=1}";
    s = PMOSStartWithProgress(source, strlen(source), 64, &page, callbacks);
    assert(s && commits == 1 && page.songPresentationCount == 1);
    PMOSStop(s);
    source = "songPresentation{song=1}";
    s = PMOSStart(source, strlen(source), 0, &page);
    assert(!s && !page.songPresentationCount && strstr(page.error, "chapter order"));
}

int main(void) {
    defaults();
    ownership();
    transitions();
    badTypesAndKeys();
    utf8AndPaths();
    capacitiesAndDuplicates();
    declarationOnlyAndIsolation();
    gameplay();
    printf("PMChapterSongPresentationTest: %u schema checks plus lifecycle/transaction checks passed\n", checks);
    return 0;
}
