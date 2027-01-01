// A bare Lua 5.4 that uses the app's own copy, so the tests run without the app.
#import <Foundation/Foundation.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
static int trace(lua_State *L) { luaL_traceback(L, L, lua_tostring(L, 1), 1); return 1; }
int main(int argc, char **argv) {
  if (argc < 2) return 2;
  lua_State *L = luaL_newstate(); luaL_openlibs(L);
  lua_newtable(L); for (int i = 1; i < argc; i++) { lua_pushstring(L, argv[i]); lua_rawseti(L, -2, i - 1); } lua_setglobal(L, "arg");
  lua_pushcfunction(L, trace);
  int r = luaL_loadfile(L, argv[1]); if (r == LUA_OK) r = lua_pcall(L, 0, 0, -2);
  if (r != LUA_OK) { fprintf(stderr, "%s\n", lua_tostring(L, -1)); return 1; }
  return 0;
}
