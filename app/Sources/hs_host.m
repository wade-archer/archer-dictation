// Starts Lua with everything the dictation program needs, and lets the app talk to it.
#import "hs.h"

static id<HSHost> theHost; static int functions = LUA_NOREF;

static int host_quit(lua_State *L) { [theHost quit]; return 0; }
static int host_relaunch(lua_State *L) { [theHost relaunch]; return 0; }
static int host_settings(lua_State *L) { [theHost openSettings:@(luaL_optstring(L, 1, "general"))]; return 0; }

BOOL hs_open(NSString *folder, NSDictionary<NSString *, NSString *> *facts, id<HSHost> host) {
  if (HS) return YES;
  theHost = host; lua_State *L = HS = luaL_newstate(); luaL_openlibs(L);
  lua_newtable(L); hs_core(L); hs_input(L); hs_draw(L);
  luaL_setfuncs(L, (luaL_Reg[]){ { "quit", host_quit }, { "relaunch", host_relaunch }, { "openSettings", host_settings }, { NULL, NULL } }, 0);
  hs_pushValue(L, facts); lua_setfield(L, -2, "facts"); lua_setglobal(L, "mac");
  NSString *boot = [folder stringByAppendingPathComponent:@"boot.lua"];
  if (luaL_loadfile(L, boot.fileSystemRepresentation) != LUA_OK) { hs_log(@"ERROR %s", lua_tostring(L, -1)); hs_close(); return NO; }
  int start = luaL_ref(L, LUA_REGISTRYINDEX);
  BOOL ok = hs_start(start) && hs_finish(0, 1); hs_drop(&start);
  if (ok && lua_istable(L, -1)) { functions = luaL_ref(L, LUA_REGISTRYINDEX); return YES; }
  hs_close(); return NO;
}

id hs_call(NSString *name, NSArray *arguments) {
  if (!HS || functions == LUA_NOREF) return nil;
  int top = lua_gettop(HS); lua_rawgeti(HS, LUA_REGISTRYINDEX, functions); lua_getfield(HS, -1, name.UTF8String);
  int f = lua_isfunction(HS, -1) ? hs_keep(HS, -1) : LUA_NOREF; lua_settop(HS, top); id result = nil;
  if (f == LUA_NOREF) hs_log(@"the program has no function %@", name);
  if (hs_start(f)) { for (id a in arguments) hs_pushValue(HS, a); if (hs_finish((int)arguments.count, 1)) result = hs_value(HS, -1); }
  hs_drop(&f); lua_settop(HS, top); return result;
}

void hs_close(void) { if (HS) { lua_State *L = HS; functions = LUA_NOREF; lua_close(L); HS = NULL; } }
