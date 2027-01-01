// Lua itself, timers, helper programs, files and settings, and waking up.
#import "hs.h"
#import <os/log.h>
#import <AVFoundation/AVFoundation.h>
#include <mach/mach_time.h>
#include <sys/stat.h>

lua_State *HS;

void hs_log(NSString *format, ...) {
  va_list a; va_start(a, format); NSString *s = [[NSString alloc] initWithFormat:format arguments:a]; va_end(a);
  os_log(OS_LOG_DEFAULT, "%{public}@", s);
#ifdef TESTING
  fprintf(stderr, "%s\n", s.UTF8String);
#endif
}

#pragma mark - calling Lua

static int trace(lua_State *L) { luaL_traceback(L, L, luaL_tolstring(L, 1, NULL), 1); return 1; }

int hs_keep(lua_State *L, int i) {
  if (lua_isnoneornil(L, i)) return LUA_NOREF;
  luaL_checktype(L, i, LUA_TFUNCTION); lua_pushvalue(L, i); return luaL_ref(L, LUA_REGISTRYINDEX);
}
void hs_drop(int *ref) { if (*ref != LUA_NOREF && HS) luaL_unref(HS, LUA_REGISTRYINDEX, *ref); *ref = LUA_NOREF; }

BOOL hs_start(int ref) {
  if (ref == LUA_NOREF || !HS) return NO;
  luaL_checkstack(HS, 20, NULL); lua_pushcfunction(HS, trace); lua_rawgeti(HS, LUA_REGISTRYINDEX, ref); return YES;
}
BOOL hs_finish(int arguments, int results) {
  int at = lua_gettop(HS) - arguments - 1;                    // where trace is
  if (lua_pcall(HS, arguments, results, at) == LUA_OK) { lua_remove(HS, at); return YES; }
  hs_log(@"ERROR %s", lua_tostring(HS, -1)); lua_settop(HS, at - 1); return NO;
}

#pragma mark - objects

typedef struct { void *object; } Holder;

static int collect(lua_State *L) {
  Holder *h = lua_touserdata(L, 1);
  if (h && h->object) { id o = (__bridge_transfer id)h->object; h->object = NULL; if ([o respondsToSelector:@selector(letGo)]) [o letGo]; }
  return 0;
}
void hs_type(lua_State *L, const char *name, const luaL_Reg *methods) {
  luaL_newmetatable(L, name); lua_pushvalue(L, -1); lua_setfield(L, -2, "__index");
  luaL_setfuncs(L, methods, 0); lua_pushcfunction(L, collect); lua_setfield(L, -2, "__gc"); lua_pop(L, 1);
}
void hs_push(lua_State *L, id object, const char *name) {
  if (!object) { lua_pushnil(L); return; }
  Holder *h = lua_newuserdatauv(L, sizeof(Holder), 0); h->object = NULL;
  luaL_setmetatable(L, name); h->object = (__bridge_retained void *)object;
}
id hs_try(lua_State *L, int i, const char *name) { Holder *h = luaL_testudata(L, i, name); return h ? (__bridge id)h->object : nil; }
id hs_get(lua_State *L, int i, const char *name) {
  luaL_checkudata(L, i, name); id o = hs_try(L, i, name); if (!o) luaL_error(L, "this %s has gone", name); return o;
}

static NSString *string(lua_State *L, int i) {
  size_t n; const char *s = lua_tolstring(L, i, &n);
  return [[NSString alloc] initWithBytes:s length:n encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithBytes:s length:n encoding:NSISOLatin1StringEncoding];
}

id hs_value(lua_State *L, int i) {
  i = lua_absindex(L, i);
  switch (lua_type(L, i)) {
    case LUA_TBOOLEAN: return @((BOOL)lua_toboolean(L, i));
    case LUA_TNUMBER: return lua_isinteger(L, i) ? @(lua_tointeger(L, i)) : @(lua_tonumber(L, i));
    case LUA_TSTRING: return string(L, i);
    case LUA_TUSERDATA: { Holder *h = lua_touserdata(L, i); return h->object ? (__bridge id)h->object : nil; }
    case LUA_TTABLE: {
      luaL_checkstack(L, 6, NULL); lua_Integer n = (lua_Integer)lua_rawlen(L, i);
      if (n > 0) {
        NSMutableArray *a = [NSMutableArray array];
        for (lua_Integer k = 1; k <= n; k++) { lua_rawgeti(L, i, k); id v = hs_value(L, -1); lua_pop(L, 1); [a addObject:v ?: NSNull.null]; }
        return a;
      }
      NSMutableDictionary *d = [NSMutableDictionary dictionary];
      lua_pushnil(L);
      while (lua_next(L, i)) { if (lua_type(L, -2) == LUA_TSTRING) { id v = hs_value(L, -1); if (v) d[string(L, -2)] = v; } lua_pop(L, 1); }
      return d;
    }
  }
  return nil;
}
void hs_pushValue(lua_State *L, id v) {
  luaL_checkstack(L, 6, NULL);
  if ([v isKindOfClass:NSString.class]) { NSData *d = [v dataUsingEncoding:NSUTF8StringEncoding]; lua_pushlstring(L, d.bytes, d.length); }
  else if ([v isKindOfClass:NSData.class]) lua_pushlstring(L, [v bytes], [v length]);
  else if ([v isKindOfClass:NSNumber.class]) {
    if (CFGetTypeID((__bridge CFTypeRef)v) == CFBooleanGetTypeID()) lua_pushboolean(L, [v boolValue]);
    else if (CFNumberIsFloatType((__bridge CFNumberRef)v)) lua_pushnumber(L, [v doubleValue]);
    else lua_pushinteger(L, [v longLongValue]);
  }
  else if ([v isKindOfClass:NSArray.class]) { lua_createtable(L, (int)[v count], 0); int i = 0; for (id x in v) { hs_pushValue(L, x); lua_rawseti(L, -2, ++i); } }
  else if ([v isKindOfClass:NSDictionary.class]) { lua_newtable(L); for (id k in v) { hs_pushValue(L, k); hs_pushValue(L, v[k]); lua_rawset(L, -3); } }
  else lua_pushnil(L);
}

#pragma mark - timers

// A running timer looks after itself: unlike Hammerspoon's, it isn't thrown away if the program forgets about it.
@interface HSTimer : NSObject { @public int fn, me; }
@property (nonatomic) NSTimer *timer; @property (nonatomic) double seconds; @property (nonatomic) BOOL once, stubborn;
@end
@implementation HSTimer
- (void)start {
  if (_timer) return;
  __weak HSTimer *weak = self;
  _timer = [NSTimer timerWithTimeInterval:MAX(_seconds, 0.0001) repeats:!_once block:^(NSTimer *t) { [weak fire]; }];
  [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}
- (void)fire {
  int held = LUA_NOREF;
  if (_once) { _timer = nil; held = me; me = LUA_NOREF; }     // kept until it's done
  if (hs_start(fn) && !hs_finish(0, 0) && !_stubborn) [self stop];
  hs_drop(&held);
}
- (void)stop { [_timer invalidate]; _timer = nil; hs_drop(&me); }
- (void)letGo { [self stop]; hs_drop(&fn); }
@end
#define TIMER "hs.timer"
static int timer_new(lua_State *L) {                          // seconds, function, carry on after a fault, only once
  HSTimer *t = [HSTimer new]; t.seconds = luaL_checknumber(L, 1); luaL_checktype(L, 2, LUA_TFUNCTION);
  t->fn = hs_keep(L, 2); t->me = LUA_NOREF; t.stubborn = lua_toboolean(L, 3); t.once = lua_toboolean(L, 4); hs_push(L, t, TIMER); return 1;
}
static int timer_start(lua_State *L) {
  HSTimer *t = hs_get(L, 1, TIMER); [t start];
  if (t->me == LUA_NOREF) { lua_pushvalue(L, 1); t->me = luaL_ref(L, LUA_REGISTRYINDEX); }
  lua_settop(L, 1); return 1;
}
static int timer_stop(lua_State *L) { [(HSTimer *)hs_get(L, 1, TIMER) stop]; lua_settop(L, 1); return 1; }
static int timer_running(lua_State *L) { lua_pushboolean(L, [(HSTimer *)hs_get(L, 1, TIMER) timer] != nil); return 1; }
static const luaL_Reg timerMethods[] = { { "start", timer_start }, { "stop", timer_stop }, { "running", timer_running }, { NULL, NULL } };

static int time_epoch(lua_State *L) { lua_pushnumber(L, NSDate.date.timeIntervalSince1970); return 1; }
static int time_absolute(lua_State *L) { lua_pushinteger(L, (lua_Integer)clock_gettime_nsec_np(CLOCK_UPTIME_RAW)); return 1; }

#pragma mark - helper programs

@interface HSTask : NSObject { @public int ended, heard, me; }
@property (nonatomic) NSTask *task; @property (nonatomic) NSPipe *toIt, *outPipe, *errPipe; @property (nonatomic) NSMutableData *out, *err;
@property (nonatomic) dispatch_queue_t writer; @property (nonatomic) BOOL started;
@end
@implementation HSTask
// what it writes, as it comes. The main thread gets the pieces in order, and the end after the last piece.
- (void)read:(NSFileHandle *)from isError:(BOOL)isError group:(dispatch_group_t)group {
  dispatch_group_enter(group);
  from.readabilityHandler = ^(NSFileHandle *h) {
    NSData *piece = h.availableData;
    if (!piece.length) { h.readabilityHandler = nil; dispatch_group_leave(group); return; }
    dispatch_async(dispatch_get_main_queue(), ^{ [self got:piece isError:isError]; });
  };
}
- (void)got:(NSData *)piece isError:(BOOL)isError {
  if (heard == LUA_NOREF) { [isError ? _err : _out appendData:piece]; return; }
  if (hs_start(heard)) { lua_pushnil(HS); hs_pushValue(HS, isError ? NSData.data : piece); hs_pushValue(HS, isError ? piece : NSData.data); hs_finish(3, 0); }
}
- (BOOL)start {
  if (_started) return NO;
  dispatch_group_t group = dispatch_group_create(); dispatch_group_enter(group);
  __block BOOL over = NO; NSTask *task = _task;
  void (^end)(void) = ^{ if (!over) { over = YES; [self endedWith:task.terminationStatus]; } };
  _task.terminationHandler = ^(NSTask *t) {
    dispatch_group_leave(group);
    // something it started may still hold its output open: don't wait for that
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), end);
  };
  NSError *e;
  if (![_task launchAndReturnError:&e]) { hs_log(@"can't start %@: %@", _task.executableURL.path, e.localizedDescription); _task.terminationHandler = nil; dispatch_group_leave(group); return NO; }
  _started = YES;
  [self read:_outPipe.fileHandleForReading isError:NO group:group]; [self read:_errPipe.fileHandleForReading isError:YES group:group];
  dispatch_group_notify(group, dispatch_get_main_queue(), end);
  return YES;
}
- (void)endedWith:(int)code {
  int held = me; me = LUA_NOREF;
  if (hs_start(ended)) { lua_pushinteger(HS, code); hs_pushValue(HS, _out); hs_pushValue(HS, _err); hs_finish(3, 0); }
  hs_drop(&held);
}
- (void)write:(NSData *)data {
  NSFileHandle *h = _toIt.fileHandleForWriting;
  dispatch_async(_writer, ^{ [h writeData:data error:NULL]; });
}
- (void)stop { if (_started && _task.running) [_task terminate]; }
- (void)letGo { [self stop]; hs_drop(&ended); hs_drop(&heard); hs_drop(&me); }
@end
#define TASK "hs.task"
static int task_new(lua_State *L) {                           // path, ended(code, out, err), [heard(task, out, err)], arguments
  HSTask *t = [HSTask new]; int args = lua_isfunction(L, 3) ? 4 : 3;
  t->ended = hs_keep(L, 2); t->heard = args == 4 ? hs_keep(L, 3) : LUA_NOREF; t->me = LUA_NOREF;
  t.task = [NSTask new]; t.task.executableURL = [NSURL fileURLWithPath:@(luaL_checkstring(L, 1))]; t.task.qualityOfService = NSQualityOfServiceUserInitiated;
  NSMutableArray *list = [NSMutableArray array]; id given = hs_value(L, args); if ([given isKindOfClass:NSArray.class]) for (id a in given) [list addObject:[a description]];
  t.task.arguments = list; t.out = [NSMutableData data]; t.err = [NSMutableData data]; t.writer = dispatch_queue_create("to a helper", DISPATCH_QUEUE_SERIAL);
  t.task.standardInput = t.toIt = [NSPipe pipe]; t.task.standardOutput = t.outPipe = [NSPipe pipe]; t.task.standardError = t.errPipe = [NSPipe pipe];
  hs_push(L, t, TASK); return 1;
}
static int task_run(lua_State *L) {
  HSTask *t = hs_get(L, 1, TASK); if (![t start]) { lua_pushboolean(L, 0); return 1; }
  lua_pushvalue(L, 1); t->me = luaL_ref(L, LUA_REGISTRYINDEX); lua_settop(L, 1); return 1;
}
static int task_stop(lua_State *L) { [(HSTask *)hs_get(L, 1, TASK) stop]; lua_settop(L, 1); return 1; }
static int task_input(lua_State *L) { size_t n; const char *s = luaL_checklstring(L, 2, &n); [(HSTask *)hs_get(L, 1, TASK) write:[NSData dataWithBytes:s length:n]]; lua_settop(L, 1); return 1; }
static int task_running(lua_State *L) { HSTask *t = hs_get(L, 1, TASK); lua_pushboolean(L, t.started && t.task.running); return 1; }
static const luaL_Reg taskMethods[] = { { "start", task_run }, { "terminate", task_stop }, { "setInput", task_input }, { "isRunning", task_running }, { NULL, NULL } };

#pragma mark - files and settings

static int fs_attributes(lua_State *L) {
  struct stat s; if (stat(luaL_checkstring(L, 1), &s) != 0) { lua_pushnil(L); return 1; }
  lua_newtable(L); lua_pushstring(L, S_ISDIR(s.st_mode) ? "directory" : "file"); lua_setfield(L, -2, "mode"); lua_pushinteger(L, s.st_size); lua_setfield(L, -2, "size"); return 1;
}
static int fs_list(lua_State *L) { hs_pushValue(L, [NSFileManager.defaultManager contentsOfDirectoryAtPath:@(luaL_checkstring(L, 1)) error:NULL] ?: @[]); return 1; }
static int json_read(lua_State *L) {
  NSData *d = [NSData dataWithContentsOfFile:@(luaL_checkstring(L, 1))]; hs_pushValue(L, d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil); return 1;
}
static int json_write(lua_State *L) {
  id v = hs_value(L, 1); NSData *d = [NSJSONSerialization isValidJSONObject:v] ? [NSJSONSerialization dataWithJSONObject:v options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:NULL] : nil;
  lua_pushboolean(L, d && [d writeToFile:@(luaL_checkstring(L, 2)) atomically:YES]); return 1;
}

#pragma mark - the Mac

static int host_version(lua_State *L) { NSOperatingSystemVersion v = NSProcessInfo.processInfo.operatingSystemVersion; hs_pushValue(L, @{ @"major": @(v.majorVersion), @"minor": @(v.minorVersion), @"patch": @(v.patchVersion) }); return 1; }
static int open_url(lua_State *L) { NSURL *u = [NSURL URLWithString:@(luaL_checkstring(L, 1))]; lua_pushboolean(L, u && [NSWorkspace.sharedWorkspace openURL:u]); return 1; }
static int accessibility(lua_State *L) { lua_pushboolean(L, AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{ (__bridge NSString *)kAXTrustedCheckOptionPrompt: @((BOOL)lua_toboolean(L, 1)) })); return 1; }
static int microphone(lua_State *L) {
  AVAuthorizationStatus s = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
  if (s == AVAuthorizationStatusNotDetermined && lua_toboolean(L, 1)) [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL yes) {}];
  lua_pushboolean(L, s == AVAuthorizationStatusAuthorized); return 1;
}

@interface HSWaking : NSObject { @public int fn, me; } @property (nonatomic) id token; @end
@implementation HSWaking
- (void)start {
  if (_token) return;
  __weak HSWaking *weak = self;
  _token = [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceDidWakeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
    HSWaking *w = weak; if (w && hs_start(w->fn)) { lua_pushliteral(HS, "woke"); hs_finish(1, 0); } }];
}
- (void)stop { if (_token) [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:_token]; _token = nil; hs_drop(&me); }
- (void)letGo { [self stop]; hs_drop(&fn); }
@end
#define WAKING "hs.waking"
static int waking_new(lua_State *L) { HSWaking *w = [HSWaking new]; w->fn = hs_keep(L, 1); w->me = LUA_NOREF; hs_push(L, w, WAKING); return 1; }
static int waking_start(lua_State *L) { HSWaking *w = hs_get(L, 1, WAKING); [w start]; if (w->me == LUA_NOREF) { lua_pushvalue(L, 1); w->me = luaL_ref(L, LUA_REGISTRYINDEX); } lua_settop(L, 1); return 1; }
static int waking_stop(lua_State *L) { [(HSWaking *)hs_get(L, 1, WAKING) stop]; lua_settop(L, 1); return 1; }
static const luaL_Reg wakingMethods[] = { { "start", waking_start }, { "stop", waking_stop }, { NULL, NULL } };

static int print(lua_State *L) {
  NSMutableArray *all = [NSMutableArray array]; int n = lua_gettop(L);
  for (int i = 1; i <= n; i++) { luaL_tolstring(L, i, NULL); [all addObject:string(L, -1)]; lua_pop(L, 1); }
  hs_log(@"%@", [all componentsJoinedByString:@"  "]); return 0;
}

void hs_core(lua_State *L) {
  signal(SIGPIPE, SIG_IGN);                                   // a helper that has just gone isn't the end of us
  hs_type(L, TIMER, timerMethods); hs_type(L, TASK, taskMethods); hs_type(L, WAKING, wakingMethods);
  lua_pushcfunction(L, print); lua_setglobal(L, "print");
  luaL_setfuncs(L, (luaL_Reg[]){ { "timer", timer_new }, { "time", time_epoch }, { "clock", time_absolute }, { "task", task_new }, { "attributes", fs_attributes }, { "list", fs_list },
    { "readJSON", json_read }, { "writeJSON", json_write }, { "version", host_version }, { "openURL", open_url }, { "accessibility", accessibility }, { "microphone", microphone }, { "waking", waking_new }, { NULL, NULL } }, 0);
}
