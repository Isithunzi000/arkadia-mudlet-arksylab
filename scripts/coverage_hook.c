#include <lua.h>
#include <lauxlib.h>
#include <stdio.h>
#include <string.h>
#include <stdint.h>

#define MAX_SRC 1024
#define MAX_LINE 8192

static char names[MAX_SRC][256];
static uint8_t bits[MAX_SRC][MAX_LINE / 8 + 1];
static int nsrc = 0;

static void line_hook(lua_State *L, lua_Debug *ar) {
    if (ar->event != LUA_HOOKLINE) return;
    lua_Debug d = *ar;
    if (!lua_getinfo(L, "S", &d)) return;
    const char *src = d.source;
    if (!src || src[0] != '@') return;
    const char *p = strstr(src, "src/arksylab/");
    if (!p) return;
    lua_Debug d2 = *ar;
    if (!lua_getinfo(L, "l", &d2)) return;
    int line = d2.currentline;
    if (line < 1 || line > MAX_LINE) return;
    int id = -1;
    for (int i = 0; i < nsrc; i++) {
        if (strcmp(names[i], p) == 0) { id = i; break; }
    }
    if (id < 0) {
        if (nsrc >= MAX_SRC) return;
        id = nsrc++;
        strncpy(names[id], p, sizeof(names[id]) - 1);
        names[id][sizeof(names[id]) - 1] = 0;
    }
    bits[id][line >> 3] |= (uint8_t)(1u << (line & 7));
}

static int l_start(lua_State *L) {
    lua_sethook(L, line_hook, LUA_MASKLINE, 0);
    return 0;
}

static int l_dump(lua_State *L) {
    const char *path = luaL_checkstring(L, 1);
    lua_sethook(L, NULL, 0, 0);
    FILE *f = fopen(path, "wb");
    if (!f) return luaL_error(L, "cannot open coverage dump file");
    for (int i = 0; i < nsrc; i++) {
        for (int line = 1; line <= MAX_LINE; line++) {
            if (bits[i][line >> 3] & (uint8_t)(1u << (line & 7))) {
                fprintf(f, "%s\t%d\n", names[i], line);
            }
        }
    }
    fclose(f);
    return 0;
}

int luaopen_covhook(lua_State *L) {
    luaL_Reg funcs[] = {
        {"start", l_start},
        {"dump", l_dump},
        {NULL, NULL}
    };
    luaL_register(L, "covhook", funcs);
    return 1;
}
