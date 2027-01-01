// Keys, the clipboard, and the text box you're in.
#import "hs.h"
#import <Carbon/Carbon.h>

#pragma mark - keys

@interface HSEvent : NSObject @property (nonatomic) CGEventRef event; @end
@implementation HSEvent
- (instancetype)initWith:(CGEventRef)e { if ((self = [super init])) _event = (CGEventRef)CFRetain(e); return self; }
- (void)dealloc { if (_event) CFRelease(_event); }
@end
#define EVENT "hs.event"
static CGEventRef event(lua_State *L) { return [(HSEvent *)hs_get(L, 1, EVENT) event]; }
static int event_code(lua_State *L) { lua_pushinteger(L, CGEventGetIntegerValueField(event(L), kCGKeyboardEventKeycode)); return 1; }
static int event_raw(lua_State *L) { lua_pushinteger(L, (lua_Integer)CGEventGetFlags(event(L))); return 1; }
static int event_flags(lua_State *L) {
  CGEventFlags f = CGEventGetFlags(event(L)); lua_newtable(L);
  struct { CGEventFlags mask; const char *name; } all[] = { { kCGEventFlagMaskCommand, "cmd" }, { kCGEventFlagMaskAlternate, "alt" }, { kCGEventFlagMaskShift, "shift" }, { kCGEventFlagMaskControl, "ctrl" }, { kCGEventFlagMaskSecondaryFn, "fn" } };
  for (int i = 0; i < 5; i++) if (f & all[i].mask) { lua_pushboolean(L, 1); lua_setfield(L, -2, all[i].name); }
  return 1;
}
static int event_characters(lua_State *L) {                   // plain = as if no ⌘, ⌥ or ⌃ was held
  NSEvent *e = [NSEvent eventWithCGEvent:event(L)];
  if (e.type != NSEventTypeKeyDown && e.type != NSEventTypeKeyUp) { lua_pushnil(L); return 1; }
  hs_pushValue(L, lua_toboolean(L, 2) ? e.charactersIgnoringModifiers : e.characters); return 1;
}
static int event_time(lua_State *L) { lua_pushinteger(L, (lua_Integer)CGEventGetTimestamp(event(L))); return 1; }
static int event_get(lua_State *L) { lua_pushinteger(L, CGEventGetIntegerValueField(event(L), (CGEventField)luaL_checkinteger(L, 2))); return 1; }
static int event_set(lua_State *L) { CGEventSetIntegerValueField(event(L), (CGEventField)luaL_checkinteger(L, 2), luaL_checkinteger(L, 3)); lua_settop(L, 1); return 1; }
static int event_post(lua_State *L) { CGEventPost(kCGSessionEventTap, event(L)); lua_settop(L, 1); return 1; }
static int event_key(lua_State *L) {                          // modifiers, key code, going down?
  static CGEventSourceRef source; if (!source) source = CGEventSourceCreate(kCGEventSourceStatePrivate);
  CGEventFlags f = 0; id mods = hs_value(L, 1);
  if ([mods isKindOfClass:NSArray.class]) for (NSString *m in mods) f |= [@{ @"cmd": @(kCGEventFlagMaskCommand), @"alt": @(kCGEventFlagMaskAlternate), @"shift": @(kCGEventFlagMaskShift), @"ctrl": @(kCGEventFlagMaskControl), @"fn": @(kCGEventFlagMaskSecondaryFn) }[m] unsignedLongLongValue];
  CGEventRef e = CGEventCreateKeyboardEvent(source, (CGKeyCode)luaL_checkinteger(L, 2), lua_toboolean(L, 3)); if (!e) return luaL_error(L, "can't make a key press");
  CGEventSetFlags(e, f); hs_push(L, [[HSEvent alloc] initWith:e], EVENT); CFRelease(e); return 1;
}
static const luaL_Reg eventMethods[] = { { "getKeyCode", event_code }, { "rawFlags", event_raw }, { "getFlags", event_flags }, { "getCharacters", event_characters }, { "timestamp", event_time }, { "getProperty", event_get }, { "setProperty", event_set }, { "post", event_post }, { NULL, NULL } };

@interface HSTap : NSObject { @public int fn, me; }
@property (nonatomic) CGEventMask mask; @property (nonatomic) CFMachPortRef port; @property (nonatomic) CFRunLoopSourceRef source;
@end
static CGEventRef heard(CGEventTapProxy proxy, CGEventType type, CGEventRef e, void *info) {
  HSTap *t = (__bridge HSTap *)info;
  if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) { if (t.port) CGEventTapEnable(t.port, true); return e; }
  BOOL swallow = NO;
  @autoreleasepool {
    if (hs_start(t->fn)) { hs_push(HS, [[HSEvent alloc] initWith:e], EVENT); if (hs_finish(1, 1)) { swallow = lua_toboolean(HS, -1); lua_pop(HS, 1); } }
  }
  return swallow ? NULL : e;
}
@implementation HSTap
- (BOOL)start {
  if (_port && CGEventTapIsEnabled(_port)) return YES;
  if (!_port) {
    _port = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault, _mask, heard, (__bridge void *)self);
    if (!_port) { hs_log(@"macOS won't let the app see the keys"); return NO; }
    _source = CFMachPortCreateRunLoopSource(NULL, _port, 0); CFRunLoopAddSource(CFRunLoopGetMain(), _source, kCFRunLoopCommonModes);
  }
  CGEventTapEnable(_port, true); return YES;
}
- (void)stop {
  if (_port) { CGEventTapEnable(_port, false); CFRunLoopRemoveSource(CFRunLoopGetMain(), _source, kCFRunLoopCommonModes); CFMachPortInvalidate(_port); CFRelease(_source); CFRelease(_port); _port = NULL; _source = NULL; }
  hs_drop(&me);
}
- (void)letGo { [self stop]; hs_drop(&fn); }
@end
#define TAP "hs.tap"
static int tap_new(lua_State *L) {
  HSTap *t = [HSTap new]; id types = hs_value(L, 1); if ([types isKindOfClass:NSArray.class]) for (NSNumber *n in types) t.mask |= CGEventMaskBit(n.intValue);
  luaL_checktype(L, 2, LUA_TFUNCTION); t->fn = hs_keep(L, 2); t->me = LUA_NOREF; hs_push(L, t, TAP); return 1;
}
static int tap_start(lua_State *L) { HSTap *t = hs_get(L, 1, TAP); if ([t start] && t->me == LUA_NOREF) { lua_pushvalue(L, 1); t->me = luaL_ref(L, LUA_REGISTRYINDEX); } lua_settop(L, 1); return 1; }
static int tap_stop(lua_State *L) { [(HSTap *)hs_get(L, 1, TAP) stop]; lua_settop(L, 1); return 1; }
static int tap_enabled(lua_State *L) { HSTap *t = hs_get(L, 1, TAP); lua_pushboolean(L, t.port && CGEventTapIsEnabled(t.port)); return 1; }
static const luaL_Reg tapMethods[] = { { "start", tap_start }, { "stop", tap_stop }, { "isEnabled", tap_enabled }, { NULL, NULL } };

// which key types this character on the keyboard you're using now
static int key_for(lua_State *L) {
  NSString *want = @(luaL_checkstring(L, 1)); TISInputSourceRef s = TISCopyCurrentKeyboardLayoutInputSource();
  CFDataRef d = s ? TISGetInputSourceProperty(s, kTISPropertyUnicodeKeyLayoutData) : NULL; int found = -1;
  for (int k = 0; d && k < 128 && found < 0; k++) {
    UInt32 dead = 0; UniChar out[4]; UniCharCount n = 0;
    if (UCKeyTranslate((const UCKeyboardLayout *)CFDataGetBytePtr(d), k, kUCKeyActionDown, 0, LMGetKbdType(), kUCKeyTranslateNoDeadKeysMask, &dead, 4, &n, out) == noErr && n == 1 && [[NSString stringWithCharacters:out length:1] isEqualToString:want]) found = k;
  }
  if (s) CFRelease(s);
  if (found < 0) lua_pushnil(L); else lua_pushinteger(L, found);
  return 1;
}

#pragma mark - the clipboard

NSPasteboard *hs_pasteboard;                                  // tests use one of their own
static NSPasteboard *board(void) { return hs_pasteboard ?: NSPasteboard.generalPasteboard; }
static int clip_get(lua_State *L) { hs_pushValue(L, [board() stringForType:NSPasteboardTypeString]); return 1; }
static int clip_set(lua_State *L) { NSPasteboard *b = board(); [b clearContents]; lua_pushboolean(L, [b setString:hs_value(L, 1) forType:NSPasteboardTypeString]); return 1; }
static int clip_count(lua_State *L) { lua_pushinteger(L, board().changeCount); return 1; }
static int clip_clear(lua_State *L) { [board() clearContents]; return 0; }
static int clip_types(lua_State *L) { NSMutableArray *a = [NSMutableArray array]; for (NSPasteboardItem *i in board().pasteboardItems) [a addObject:i.types]; hs_pushValue(L, a); return 1; }

// Everything on it, to be put back later exactly as it was: every item, each in every form. Files copied in Finder
// are kept as files, because asking for each of a thousand files in every form would take a while.
@interface HSKeptClip : NSObject @property (nonatomic) NSArray<NSDictionary<NSString *, NSData *> *> *items; @property (nonatomic) NSArray<NSURL *> *files; @end
@implementation HSKeptClip @end
#define KEPT "hs.keptclip"
static int clip_keep(lua_State *L) {                          // nil if there's nothing on it
  HSKeptClip *k = [HSKeptClip new]; NSArray<NSPasteboardItem *> *items = board().pasteboardItems; NSMutableArray *files = [NSMutableArray array], *all = [NSMutableArray array];
  if (items.count > 1) for (NSPasteboardItem *i in items) { NSString *s = [i stringForType:NSPasteboardTypeFileURL]; NSURL *u = s ? [NSURL URLWithString:s] : nil; if (!u) break; [files addObject:u]; }
  if (files.count && files.count == items.count) k.files = files;
  else for (NSPasteboardItem *i in items) { NSMutableDictionary *d = [NSMutableDictionary dictionary]; for (NSString *t in i.types) { NSData *x = [i dataForType:t]; if (x) d[t] = x; } if (d.count) [all addObject:d]; }
  k.items = all; hs_push(L, k.files || all.count ? k : nil, KEPT); return 1;
}
static BOOL put(NSArray<NSDictionary *> *items) {
  NSPasteboard *b = board(); [b clearContents]; NSMutableArray *all = [NSMutableArray array];
  for (NSDictionary *d in items) { NSPasteboardItem *i = [NSPasteboardItem new]; for (NSString *t in d) [i setData:d[t] forType:t]; [all addObject:i]; }
  return [b writeObjects:all];
}
static int clip_restore(lua_State *L) {
  HSKeptClip *k = hs_get(L, 1, KEPT); BOOL done;
  if (k.files) { [board() clearContents]; done = [board() writeObjects:k.files]; } else done = put(k.items);
  lua_pushboolean(L, done); return 1;
}
static int clip_write(lua_State *L) {                         // one item: { form = contents }
  luaL_checktype(L, 1, LUA_TTABLE); NSMutableDictionary *d = [NSMutableDictionary dictionary]; lua_pushnil(L);
  while (lua_next(L, 1)) { size_t n; const char *s = lua_type(L, -1) == LUA_TSTRING ? lua_tolstring(L, -1, &n) : NULL; if (s && lua_type(L, -2) == LUA_TSTRING) d[@(lua_tostring(L, -2))] = [NSData dataWithBytes:s length:n]; lua_pop(L, 1); }
  lua_pushboolean(L, put(@[ d ])); return 1;
}

#pragma mark - the text box you're in

@interface HSElement : NSObject @property (nonatomic) AXUIElementRef element; @end
@implementation HSElement
- (instancetype)initWith:(AXUIElementRef)e { if ((self = [super init])) _element = (AXUIElementRef)CFRetain(e); return self; }
- (void)dealloc { if (_element) CFRelease(_element); }
@end
#define ELEMENT "hs.element"
static AXUIElementRef element(lua_State *L) { return [(HSElement *)hs_get(L, 1, ELEMENT) element]; }
static int ax_system(lua_State *L) { AXUIElementRef e = AXUIElementCreateSystemWide(); hs_push(L, [[HSElement alloc] initWith:e], ELEMENT); CFRelease(e); return 1; }
static int ax_app(lua_State *L) { AXUIElementRef e = AXUIElementCreateApplication((pid_t)luaL_checkinteger(L, 1)); hs_push(L, [[HSElement alloc] initWith:e], ELEMENT); CFRelease(e); return 1; }
static int ax_timeout(lua_State *L) { AXUIElementSetMessagingTimeout(element(L), (float)luaL_checknumber(L, 2)); lua_settop(L, 1); return 1; }
static int ax_get(lua_State *L) {
  CFTypeRef v = NULL;
  if (AXUIElementCopyAttributeValue(element(L), (__bridge CFStringRef)@(luaL_checkstring(L, 2)), &v) != kAXErrorSuccess || !v) { lua_pushnil(L); return 1; }
  if (CFGetTypeID(v) == AXUIElementGetTypeID()) hs_push(L, [[HSElement alloc] initWith:(AXUIElementRef)v], ELEMENT);
  else if (CFGetTypeID(v) == CFAttributedStringGetTypeID()) hs_pushValue(L, [(__bridge NSAttributedString *)v string]);
  else hs_pushValue(L, (__bridge id)v);
  CFRelease(v); return 1;
}
static int ax_set(lua_State *L) {
  AXError r = AXUIElementSetAttributeValue(element(L), (__bridge CFStringRef)@(luaL_checkstring(L, 2)), (__bridge CFTypeRef)hs_value(L, 3)); lua_pushboolean(L, r == kAXErrorSuccess); return 1;
}
static int ax_settable(lua_State *L) { Boolean yes = false; AXUIElementIsAttributeSettable(element(L), (__bridge CFStringRef)@(luaL_checkstring(L, 2)), &yes); lua_pushboolean(L, yes); return 1; }
static int ax_same(lua_State *L) { HSElement *a = hs_try(L, 1, ELEMENT), *b = hs_try(L, 2, ELEMENT); lua_pushboolean(L, a && b && CFEqual(a.element, b.element)); return 1; }
static const luaL_Reg elementMethods[] = { { "setTimeout", ax_timeout }, { "attributeValue", ax_get }, { "setAttributeValue", ax_set }, { "isAttributeSettable", ax_settable }, { "__eq", ax_same }, { NULL, NULL } };

static int front(lua_State *L) {                              // the app in front: bundle ID, process number
  NSRunningApplication *a = NSWorkspace.sharedWorkspace.frontmostApplication; if (!a) { lua_pushnil(L); return 1; }
  lua_newtable(L); hs_pushValue(L, a.bundleIdentifier ?: @""); lua_setfield(L, -2, "bundle"); lua_pushinteger(L, a.processIdentifier); lua_setfield(L, -2, "pid"); return 1;
}

void hs_input(lua_State *L) {
  hs_type(L, EVENT, eventMethods); hs_type(L, TAP, tapMethods); hs_type(L, ELEMENT, elementMethods); hs_type(L, KEPT, (luaL_Reg[]){ { NULL, NULL } });
  luaL_setfuncs(L, (luaL_Reg[]){ { "tap", tap_new }, { "newKey", event_key }, { "keyFor", key_for }, { "getClip", clip_get }, { "setClip", clip_set }, { "clipCount", clip_count }, { "clearClip", clip_clear }, { "clipTypes", clip_types },
    { "keepClip", clip_keep }, { "restoreClip", clip_restore }, { "writeClip", clip_write }, { "axSystem", ax_system }, { "axApp", ax_app }, { "front", front }, { NULL, NULL } }, 0);
  hs_pushValue(L, @{ @"keyDown": @(kCGEventKeyDown), @"keyUp": @(kCGEventKeyUp), @"flagsChanged": @(kCGEventFlagsChanged), @"repeat": @(kCGKeyboardEventAutorepeat), @"userData": @(kCGEventSourceUserData), @"fnMask": @(kCGEventFlagMaskSecondaryFn), @"rightOptionMask": @(NX_DEVICERALTKEYMASK) });
  lua_setfield(L, -2, "keyNumbers");
}
