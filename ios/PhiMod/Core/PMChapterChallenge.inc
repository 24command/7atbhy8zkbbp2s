/* Chapter challenge declarations and action lookup. Included by PMChapterVM.c. */
static int challengeInteger(lua_State *L, int table, const char *key, int min, int max) {
    lua_getfield(L, table, key);
    luaL_checktype(L, -1, LUA_TNUMBER);
    lua_Integer value = luaL_checkinteger(L, -1);
    if (value < min || value > max) luaL_error(L, "invalid challenge %s", key);
    lua_pop(L, 1);
    return (int)value;
}

/* Match Options::validate in PMGameplayCore.hpp before narrowing to engine floats. */
static float challengeHP(lua_State *L, const char *key, int min) {
    lua_getfield(L, -1, key);
    luaL_checktype(L, -1, LUA_TNUMBER);
    lua_Number value = lua_tonumber(L, -1);
    if (!(value >= min && value <= 10000)) luaL_error(L, "invalid challenge %s", key);
    lua_pop(L, 1);
    return (float)value;
}

static void challengeTiers(lua_State *L, PMOSChallenge *c) {
    lua_getfield(L, 1, "tiers");
    luaL_checktype(L, -1, LUA_TTABLE);
    int table = lua_gettop(L);
    size_t count = lua_rawlen(L, table);
    if (!count || count > PMOSMaxChallengeTiers) luaL_error(L, "invalid challenge tier count");
    /* rawlen alone can hide keys beyond a hole or non-array keys. */
    lua_pushnil(L);
    while (lua_next(L, table)) {
        lua_Integer key = lua_tointeger(L, -2);
        if (!lua_isinteger(L, -2) || key < 1 || key > (lua_Integer)count)
            luaL_error(L, "challenge tiers must be a dense array");
        lua_pop(L, 1);
    }
    c->tierCount = (int)count;
    for (int i = 0; i < c->tierCount; ++i) {
        lua_rawgeti(L, table, i + 1);
        luaL_checktype(L, -1, LUA_TTABLE);
        PMOSChallengeTier *tier = &c->tiers[i];
        tier->after = challengeInteger(L, -1, "after", 0, INT_MAX);
        if (i == 0 ? tier->after != 0 : tier->after <= c->tiers[i - 1].after)
            luaL_error(L, "challenge after thresholds must start at zero and increase");
        tier->hp = challengeHP(L, "hp", 1);
        tier->perfect = challengeHP(L, "perfect", -10000);
        tier->good = challengeHP(L, "good", -10000);
        tier->bad = challengeHP(L, "bad", -10000);
        tier->miss = challengeHP(L, "miss", -10000);
        lua_pop(L, 1);
    }
    lua_pop(L, 1);
}

/* Keep the installed key format behind an API so authored interfaces can use
   arbitrary artwork and query another challenge before declaring its widget. */
static void readChallengeHistory(lua_State *L, const char *id, int *cleared, int *failures) {
    char key[PMOSProgressKeyMax + 1];
    snprintf(key, sizeof(key), "door.%s.clear", id);
    *cleared = readProgress(L, session(L), key) > 0;
    snprintf(key, sizeof(key), "door.%s.fail", id);
    int count = readProgress(L, session(L), key);
    *failures = count > 0 ? count : 0;
}

static int challengeProgress(lua_State *L) {
    char id[PMOSChallengeIdMax + 1];
    if (lua_gettop(L) != 1) return luaL_error(L, "challengeProgress expects one id");
    word(L, 1, id, sizeof(id));
    validateKeyChars(L, id, strlen(id));
    int cleared, failures;
    readChallengeHistory(L, id, &cleared, &failures);
    lua_createtable(L, 0, 2);
    lua_pushboolean(L, cleared); lua_setfield(L, -2, "cleared");
    lua_pushinteger(L, failures); lua_setfield(L, -2, "failures");
    return 1;
}

/* Read-only per-process preview outcome. Colon keys are an internal host
   channel, never legal author progress keys, and never sent to the save store. */
static int previewOutcome(lua_State *L) {
    char id[PMOSChallengeIdMax + 1], key[PMOSProgressKeyMax + 1];
    if (lua_gettop(L) != 1) return luaL_error(L, "previewOutcome expects one id");
    word(L, 1, id, sizeof(id));
    validateKeyChars(L, id, strlen(id));
    snprintf(key, sizeof(key), "test:%s:done", id);
    int available = readProgress(L, session(L), key) != 0;
    snprintf(key, sizeof(key), "test:%s:clear", id);
    int cleared = available && readProgress(L, session(L), key) != 0;
    lua_createtable(L, 0, 3);
    lua_pushboolean(L, available); lua_setfield(L, -2, "available");
    lua_pushboolean(L, cleared); lua_setfield(L, -2, "cleared");
    lua_pushboolean(L, available && !cleared); lua_setfield(L, -2, "failed");
    return 1;
}

#include "PMChapterPresentation.inc"
#include "PMChapterCues.inc"

/* Presentation choices and the playable row can be independent without
   granting access to any chart outside the current chapter. */
static void challengeStage(lua_State *L, PMOSChallenge *c, int songs) {
    c->countAttempts = fieldBool(L,"countAttempts");
    c->normalDetail = fieldBool(L,"normalDetail");
    c->ignoreSongEffects = fieldBool(L,"ignoreSongEffects");
    if(c->countAttempts && strlen(c->id) > PMOSProgressKeyMax-(sizeof("door..starts")-1))luaL_error(L,"counted challenge id too long");
    int locks = presentationArray(L,"lockedSlots",4);
    for (int i=0; i<locks; ++i) {
        static const char *const names[] = {"EZ","HD","IN","AT"};
        lua_rawgeti(L,-1,i+1);
        char name[8]; word(L,-1,name,sizeof(name)); lua_pop(L,1);
        unsigned slot=0; while (slot<4 && strcmp(name,names[slot])) ++slot;
        if (slot==4) luaL_error(L,"lockedSlots expects EZ, HD, IN or AT");
        if (c->lockedSlotMask & (1u<<slot)) luaL_error(L,"duplicate lockedSlots entry");
        c->lockedSlotMask |= 1u<<slot;
    }
    lua_pop(L,1);
    c->optionCount = presentationArray(L,"choices",PMOSMaxChallengeReplays);
    if (!lua_isnil(L,-1) && !c->optionCount) luaL_error(L,"choices must not be empty");
    for (int i=0;i<c->optionCount;++i) {
        lua_rawgeti(L,-1,i+1); challengeMember(L,&c->options[i],songs,"choices"); lua_pop(L,1);
        for(int j=0;j<i;++j)
            if(c->options[i].song==c->options[j].song && !strcmp(c->options[i].difficulty,c->options[j].difficulty))
                luaL_error(L,"duplicate challenge choice");
    }
    lua_pop(L,1);
    lua_getfield(L,1,"playAs");
    if (!lua_isnil(L,-1)) challengeMember(L,&c->playAs,songs,"playAs");
    lua_pop(L,1);
    lua_getfield(L,1,"coveredMovie");
    if (!lua_isnil(L,-1)) {
        challengeIntroName(L,c->coveredMovie,sizeof(c->coveredMovie));
        const char *ext=strrchr(c->coveredMovie,'.');
        if (!ext || tolower((unsigned char)ext[1])!='m' || c->coveredMovie[0]=='@') luaL_error(L,"coveredMovie expects local .mp4");
    }
    lua_pop(L,1);
    c->coveredMovieSkippable=fieldBool(L,"coveredMovieSkippable");
    if(c->coveredMovieSkippable && !c->coveredMovie[0])luaL_error(L,"coveredMovieSkippable requires coveredMovie");
    lua_getfield(L,1,"timedHP");
    if (!lua_isnil(L,-1)) {
        luaL_checktype(L,-1,LUA_TTABLE);
        lua_getfield(L,-1,"at"); luaL_checktype(L,-1,LUA_TNUMBER);c->phaseAt=lua_tonumber(L,-1); lua_pop(L,1);
        if (!isfinite(c->phaseAt)||c->phaseAt<0||c->phaseAt>86400) luaL_error(L,"invalid timedHP.at");
        lua_getfield(L,-1,"windows");char windows[16];word(L,-1,windows,sizeof(windows));lua_pop(L,1);
        if (strcmp(windows,"course")) luaL_error(L,"timedHP.windows expects course");
        c->phase.hp=challengeHP(L,"hp",1);c->phase.perfect=challengeHP(L,"perfect",-10000);
        c->phase.good=challengeHP(L,"good",-10000);c->phase.bad=challengeHP(L,"bad",-10000);c->phase.miss=challengeHP(L,"miss",-10000);
        c->timedHP=1;
    }
    lua_pop(L,1);
    if ((c->ignoreSongEffects || c->countAttempts || c->playAs.song || c->optionCount || c->timedHP || c->coveredMovie[0]) &&
        (c->courseCount || c->replayCount || c->nextSongCount)) luaL_error(L,"staged challenge requires a single HP trial");
}

static int declareChallenge(lua_State *L) {
    PMOSPage *page = declarationPage(L);
    PMOSSession *s = session(L);
    if (lua_gettop(L) != 1) return luaL_error(L, "challenge expects one table");
    luaL_checktype(L, 1, LUA_TTABLE);
    if (page->challengeCount >= PMOSMaxChallenges) return luaL_error(L, "too many challenges");
    PMOSChallenge *c = &page->challenges[page->challengeCount];
    lua_getfield(L, 1, "id");
    word(L, -1, c->id, sizeof(c->id));
    validateKeyChars(L, c->id, lua_rawlen(L, -1));
    lua_pop(L, 1);
    for (int i = 0; i < page->challengeCount; ++i)
        if (!strcmp(c->id, page->challenges[i].id)) return luaL_error(L, "duplicate challenge: %s", c->id);
    c->lifeTier = -1;
    c->courseCount = presentationArray(L, "secretCourse", 4);
    if (!lua_isnil(L, -1)) {
        if (c->courseCount < 3) return luaL_error(L, "secretCourse requires 3 or 4 members");
        for (int i=0; i<c->courseCount; ++i) {
            lua_rawgeti(L, -1, i+1);
            challengeMember(L, &c->course[i], s->songs, "secretCourse");
            lua_pop(L, 1);
        }
        c->song = c->course[0].song;
        strcpy(c->difficulty, c->course[0].difficulty);
        const char *incompatible[] = {"song", "difficulty", "tiers", "nextSongs", "cues"};
        for (size_t i=0; i<sizeof(incompatible)/sizeof(incompatible[0]); ++i) {
            lua_getfield(L, 1, incompatible[i]);
            if (!lua_isnil(L, -1)) return luaL_error(L, "secretCourse cannot use %s", incompatible[i]);
            lua_pop(L, 1);
        }
    } else {
        c->song = challengeInteger(L, 1, "song", 1, s->songs);
        fieldText(L, "difficulty", c->difficulty, sizeof(c->difficulty));
    }
    lua_pop(L, 1);
    lua_getfield(L, 1, "lifeTier");
    if (!lua_isnil(L, -1)) {
        if (!c->courseCount) return luaL_error(L, "lifeTier requires secretCourse");
        c->lifeTier = challengeInteger(L, 1, "lifeTier", -1, 4);
    }
    lua_pop(L, 1);
    lua_getfield(L, 1, "unlocked");
    if (!lua_isnil(L, -1)) luaL_checktype(L, -1, LUA_TBOOLEAN);
    int unlocked = lua_isnil(L, -1) || lua_toboolean(L, -1);
    lua_pop(L, 1);
    if (!c->courseCount) challengeTiers(L, c);
    challengePresentation(L, c, s->songs);
    challengeCues(L, page, c);
    challengeStage(L,c,s->songs);

    c->preview=fieldBool(L,"preview");
    if(c->preview && (c->courseCount || c->nextSongCount || c->replayCount))
        return luaL_error(L,"preview challenge cannot use secretCourse, nextSongs or replaySongs");
    int clear=0;
    if(!c->preview)readChallengeHistory(L, c->id, &clear, &c->failures);
    c->state = clear ? PMOSChallengeClear : unlocked ? PMOSChallengeClosed : PMOSChallengeLocked;
    ++page->challengeCount;
    lua_pushstring(L, c->state == PMOSChallengeClear ? "clear" : unlocked ? "closed" : "locked");
    lua_pushinteger(L, c->failures);
    lua_createtable(L, 0, 3);
    lua_pushboolean(L, c->state != PMOSChallengeLocked); lua_setfield(L, -2, "available");
    lua_pushboolean(L, clear); lua_setfield(L, -2, "cleared");
    lua_pushinteger(L, c->failures); lua_setfield(L, -2, "failures");
    return 3;
}

static int challengeAction(lua_State *L, PMOSSession *s) {
    char id[PMOSChallengeIdMax + 1];
    word(L, -1, id, sizeof(id));
    for (int i = 0; i < s->challengeCount; ++i)
        if (!strcmp(id, s->challenges[i].id))
            return s->challenges[i].state == PMOSChallengeLocked ? 0 : i + 1;
    return luaL_error(L, "unknown challenge: %s", id);
}
