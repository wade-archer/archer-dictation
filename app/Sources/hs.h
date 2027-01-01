// The part of Hammerspoon the dictation program needs, written for this app. Everything here runs on the main thread.
#import <Cocoa/Cocoa.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"

extern lua_State *HS;                                         // the one Lua state

void hs_log(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

// Lua functions kept for later. Call one with: if (hs_start(ref)) { push the arguments; if (hs_finish(how many, results)) … }
int  hs_keep(lua_State *L, int index);
void hs_drop(int *ref);
BOOL hs_start(int ref);
BOOL hs_finish(int arguments, int results);                   // NO: it went wrong, which has been noted, and nothing is left on the stack

// Objects handed to Lua. When Lua is done with one it gets letGo, if it has that.
@interface NSObject (HSKept)
- (void)letGo;
@end
void hs_type(lua_State *L, const char *name, const luaL_Reg *methods);
void hs_push(lua_State *L, id object, const char *name);
id   hs_get(lua_State *L, int index, const char *name);       // a Lua error if it's something else
id   hs_try(lua_State *L, int index, const char *name);       // nil if it's something else

id   hs_value(lua_State *L, int index);                       // Lua value -> NSString, NSNumber, NSArray, NSDictionary or the object itself
void hs_pushValue(lua_State *L, id value);

// Each adds its functions to the table on top of the stack
void hs_core(lua_State *L);
void hs_input(lua_State *L);
void hs_draw(lua_State *L);

// What the program may ask of the app around it
@protocol HSHost <NSObject>
- (void)quit;
- (void)relaunch;
- (void)openSettings:(NSString *)page;
@end

// Starts Lua and runs boot.lua from this folder, which gives back a table of functions. NO: it couldn't, and why is in the log.
BOOL hs_open(NSString *folder, NSDictionary<NSString *, NSString *> *facts, id<HSHost> host);
id   hs_call(NSString *name, NSArray *arguments);             // calls one of those functions. nil if it gives nothing back, or went wrong
void hs_close(void);
