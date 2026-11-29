/* Included after entryLocalName/presentationUTF8. Pure declaration decoding:
   no Lua callbacks, borrowed strings, filesystem access or native side effects. */
static void songPresentationString(lua_State *L, int index, const char *field,
                                   char *out, size_t capacity, int allowEmpty) {
    if (lua_type(L, index) != LUA_TSTRING)
        luaL_error(L, "songPresentation %s must be a string", field);
    size_t length;
    const char *value = lua_tolstring(L, index, &length);
    if ((!length && !allowEmpty) || length >= capacity || memchr(value, 0, length))
        luaL_error(L, "songPresentation %s is empty, oversized or contains NUL", field);
    if (!presentationUTF8((const unsigned char *)value))
        luaL_error(L, "songPresentation %s must be valid UTF-8", field);
    memcpy(out, value, length + 1);
}

static void songPresentationText(lua_State *L, int index, PMOSPresentationText *out) {
    out->interval = .08;
    if (lua_type(L, index) == LUA_TSTRING) {
        out->mode = PMOSPresentationCustom;
        songPresentationString(L, index, "text", out->text, sizeof(out->text), 1);
        out->hasText = 1;
        return;
    }
    if (!lua_istable(L, index))
        luaL_error(L, "songPresentation text expects a string or table");
    index = lua_absindex(L, index);
    int hasMode = 0;
    lua_pushnil(L);
    while (lua_next(L, index)) {
        char key[32];
        songPresentationString(L, -2, "text field name", key, sizeof(key), 0);
        if (!strcmp(key, "mode")) {
            char mode[16];
            songPresentationString(L, -1, "mode", mode, sizeof(mode), 0);
            if (!strcmp(mode, "normal")) out->mode = PMOSPresentationNormal;
            else if (!strcmp(mode, "custom")) out->mode = PMOSPresentationCustom;
            else if (!strcmp(mode, "scramble")) out->mode = PMOSPresentationScramble;
            else luaL_error(L, "songPresentation mode must be normal, custom or scramble");
            hasMode = 1;
        } else if (!strcmp(key, "text")) {
            songPresentationString(L, -1, key, out->text, sizeof(out->text), 1);
            out->hasText = 1;
        } else if (!strcmp(key, "characters")) {
            songPresentationString(L, -1, key, out->characters, sizeof(out->characters), 0);
            out->hasCharacters = 1;
        } else if (!strcmp(key, "interval")) {
            if (lua_type(L, -1) != LUA_TNUMBER)
                luaL_error(L, "songPresentation interval must be a number");
            double value = lua_tonumber(L, -1);
            if (!isfinite(value) || value <= 0 || value > PMOSPresentationMaxInterval)
                luaL_error(L, "songPresentation interval must be finite seconds in (0,600]");
            out->interval = value;
            out->hasInterval = 1;
        } else luaL_error(L, "unknown songPresentation text field: %s", key);
        lua_pop(L, 1);
    }
    if (!hasMode) luaL_error(L, "songPresentation text table requires mode");
}

static PMOSPresentationMode songGameplayMode(lua_State *L, int index) {
    char mode[16];
    songPresentationString(L, index, "gameplay mode", mode, sizeof(mode), 0);
    if (!strcmp(mode, "normal")) return PMOSPresentationNormal;
    if (!strcmp(mode, "hidden")) return PMOSPresentationHidden;
    if (!strcmp(mode, "scramble")) return PMOSPresentationScramble;
    if (!strcmp(mode, "question")) return PMOSPresentationQuestion;
    luaL_error(L, "songPresentation gameplay mode must be normal, hidden, scramble or question");
    return PMOSPresentationNormal;
}

static void songGameplayText(lua_State *L, int index, PMOSPresentationText *out) {
    out->interval = .08;
    if (lua_type(L, index) == LUA_TSTRING) {
        out->mode = songGameplayMode(L, index);
        return;
    }
    if (!lua_istable(L, index)) luaL_error(L, "songPresentation gameplay text expects a mode string or table");
    index = lua_absindex(L, index);
    int hasMode = 0;
    lua_pushnil(L);
    while (lua_next(L, index)) {
        char key[32];
        songPresentationString(L, -2, "gameplay text field name", key, sizeof(key), 0);
        if (!strcmp(key, "mode")) {
            out->mode = songGameplayMode(L, -1); hasMode = 1;
        } else if (!strcmp(key, "characters")) {
            songPresentationString(L, -1, key, out->characters, sizeof(out->characters), 0);
            out->hasCharacters = 1;
        } else if (!strcmp(key, "interval")) {
            if (lua_type(L, -1) != LUA_TNUMBER) luaL_error(L, "songPresentation gameplay interval must be a number");
            double value = lua_tonumber(L, -1);
            if (!isfinite(value) || value <= 0 || value > PMOSPresentationMaxInterval)
                luaL_error(L, "songPresentation gameplay interval must be finite seconds in (0,600]");
            out->interval = value; out->hasInterval = 1;
        } else luaL_error(L, "unknown songPresentation gameplay text field: %s", key);
        lua_pop(L, 1);
    }
    if (!hasMode) luaL_error(L, "songPresentation gameplay text table requires mode");
    if (out->mode != PMOSPresentationScramble && (out->hasCharacters || out->hasInterval))
        luaL_error(L, "songPresentation gameplay characters/interval require scramble");
}

static void songGameplay(lua_State *L, int index, PMOSGameplayPresentation *out) {
    if (!lua_istable(L, index)) luaL_error(L, "songPresentation gameplay expects a table");
    index = lua_absindex(L, index);
    lua_pushnil(L);
    while (lua_next(L, index)) {
        char key[32];
        songPresentationString(L, -2, "gameplay field name", key, sizeof(key), 0);
        if (!strcmp(key, "title")) {
            songGameplayText(L, -1, &out->title); out->hasTitle = 1;
        } else if (!strcmp(key, "difficulty")) {
            songGameplayText(L, -1, &out->difficulty); out->hasDifficulty = 1;
        } else luaL_error(L, "unknown songPresentation gameplay field: %s", key);
        lua_pop(L, 1);
    }
}

static void songPresentationTransition(lua_State *L, int index, PMOSPresentationTransition *out) {
    if (!lua_istable(L, index)) luaL_error(L, "songPresentation transition expects a table");
    index = lua_absindex(L, index);
    lua_pushnil(L);
    while (lua_next(L, index)) {
        char key[32];
        songPresentationString(L, -2, "transition field name", key, sizeof(key), 0);
        if (!strcmp(key, "style")) {
            char style[16];
            songPresentationString(L, -1, key, style, sizeof(style), 0);
            if (!strcmp(style, "native")) out->style = PMOSPresentationNative;
            else if (!strcmp(style, "black")) out->style = PMOSPresentationBlack;
            else luaL_error(L, "songPresentation transition style must be native or black");
            out->hasStyle = 1;
        } else if (!strcmp(key, "load")) {
            char load[16];
            songPresentationString(L, -1, key, load, sizeof(load), 0);
            if (!strcmp(load, "before")) out->load = PMOSPresentationBefore;
            else if (!strcmp(load, "covered")) out->load = PMOSPresentationCovered;
            else luaL_error(L, "songPresentation transition load must be before or covered");
            out->hasLoad = 1;
        } else if (!strcmp(key, "waitReady")) {
            if (!lua_isboolean(L, -1)) luaL_error(L, "songPresentation waitReady must be boolean");
            out->waitReady = lua_toboolean(L, -1);
            out->hasWaitReady = 1;
        } else luaL_error(L, "unknown songPresentation transition field: %s", key);
        lua_pop(L, 1);
    }
    if (out->style == PMOSPresentationBlack) {
        if (!out->hasLoad) out->load = PMOSPresentationCovered;
        if (!out->hasWaitReady) out->waitReady = 1;
    } else if (out->load != PMOSPresentationBefore || out->waitReady) {
        luaL_error(L, "songPresentation native transition requires load=before and waitReady=false");
    }
}

static int declareSongPresentation(lua_State *L) {
    PMOSPage *page = declarationPage(L);
    if (lua_gettop(L) != 1 || !lua_istable(L, 1))
        return luaL_error(L, "songPresentation expects one table");
    if (page->songPresentationCount >= PMOSMaxSongPresentations)
        return luaL_error(L, "too many songPresentations (maximum %d)", PMOSMaxSongPresentations);
    PMOSSongPresentation value = {0};
    lua_pushnil(L);
    while (lua_next(L, 1)) {
        char key[32];
        songPresentationString(L, -2, "field name", key, sizeof(key), 0);
        if (!strcmp(key, "song")) {
            int isInteger = 0;
            lua_Integer song = lua_tointegerx(L, -1, &isInteger);
            if (lua_type(L, -1) != LUA_TNUMBER || !isInteger ||
                song < 1 || song > session(L)->songs)
                return luaL_error(L, "songPresentation song must be an integer within chapter order");
            value.song = (int)song;
        } else if (!strcmp(key, "difficulty")) {
            songPresentationString(L, -1, key, value.difficulty, sizeof(value.difficulty), 1);
            value.hasDifficulty = 1;
        } else if (!strcmp(key, "cover")) {
            songPresentationString(L, -1, key, value.cover, sizeof(value.cover), 0);
            size_t n = strlen(value.cover);
            if (!entryLocalName(value.cover) || strpbrk(value.cover, "<>\"|?*") || n < 5 ||
                value.cover[n-4] != '.' ||
                tolower((unsigned char)value.cover[n-3]) != 'p' ||
                tolower((unsigned char)value.cover[n-2]) != 'n' ||
                tolower((unsigned char)value.cover[n-1]) != 'g')
                return luaL_error(L, "songPresentation cover expects a local PNG basename");
            value.hasCover = 1;
        } else if (!strcmp(key, "title")) {
            songPresentationText(L, -1, &value.title);
            value.hasTitle = 1;
        } else if (!strcmp(key, "composer")) {
            songPresentationText(L, -1, &value.composer);
            value.hasComposer = 1;
        } else if (!strcmp(key, "charter")) {
            songPresentationText(L, -1, &value.charter);
            value.hasCharter = 1;
        } else if (!strcmp(key, "difficultyText")) {
            songPresentationString(L, -1, key, value.difficultyText, sizeof(value.difficultyText), 1);
            value.hasDifficultyText = 1;
        } else if (!strcmp(key, "showAT")) {
            if (!lua_isboolean(L, -1)) return luaL_error(L, "songPresentation showAT must be boolean");
            value.showAT = lua_toboolean(L, -1);
            value.hasShowAT = 1;
        } else if (!strcmp(key, "gameplay")) {
            songGameplay(L, -1, &value.gameplay);
            value.hasGameplay = 1;
        } else if (!strcmp(key, "transition")) {
            songPresentationTransition(L, -1, &value.transition);
            value.hasTransition = 1;
        } else return luaL_error(L, "unknown songPresentation field: %s", key);
        lua_pop(L, 1);
    }
    if (!value.song) return luaL_error(L, "songPresentation requires song");
    for (int i = 0; i < page->songPresentationCount; ++i) {
        const PMOSSongPresentation *prior = &page->songPresentations[i];
        if (prior->song == value.song && !strcmp(prior->difficulty, value.difficulty))
            return luaL_error(L, "duplicate songPresentation song and difficulty");
    }
    page->songPresentations[page->songPresentationCount++] = value;
    return 0;
}
