// What you see: the pill and the notes, their text, the menu bar icon and its menu.
#import "hs.h"

static CGFloat number(id v, CGFloat other) { return [v isKindOfClass:NSNumber.class] ? [v doubleValue] : other; }
static id part(id table, NSString *key) { return [table isKindOfClass:NSDictionary.class] ? table[key] : nil; }
static NSRect rect(id f) { return NSMakeRect(number(part(f, @"x"), 0), number(part(f, @"y"), 0), number(part(f, @"w"), 0), number(part(f, @"h"), 0)); }
static NSPoint point(id p, NSString *x, NSString *y) { return NSMakePoint(number(part(p, x), 0), number(part(p, y), 0)); }

static NSColor *colour(id c) {
  CGFloat a = number(part(c, @"alpha"), 1); id white = part(c, @"white");
  if (white) return [NSColor colorWithSRGBRed:number(white, 0) green:number(white, 0) blue:number(white, 0) alpha:a];
  return [NSColor colorWithSRGBRed:number(part(c, @"red"), 0) green:number(part(c, @"green"), 0) blue:number(part(c, @"blue"), 0) alpha:a];
}
static NSFont *font(id name, CGFloat size) {
  if ([name isEqual:@"bold system"]) return [NSFont boldSystemFontOfSize:size];
  return ([name isKindOfClass:NSString.class] && ![name isEqual:@"system"] ? [NSFont fontWithName:name size:size] : nil) ?: [NSFont systemFontOfSize:size];
}

#pragma mark - text in more than one style

#define STYLED "hs.styled"
static int styled_new(lua_State *L) {                         // text, { font = { name, size }, color, strikethroughStyle }
  id a = hs_value(L, 2), f = part(a, @"font"); NSMutableDictionary *d = [NSMutableDictionary dictionary];
  d[NSFontAttributeName] = font(part(f, @"name"), number(part(f, @"size"), 13));
  if (part(a, @"color")) d[NSForegroundColorAttributeName] = colour(part(a, @"color"));
  if (part(a, @"strikethroughStyle")) d[NSStrikethroughStyleAttributeName] = part(a, @"strikethroughStyle");
  hs_push(L, [[NSAttributedString alloc] initWithString:[hs_value(L, 1) description] ?: @"" attributes:d], STYLED); return 1;
}
static int styled_join(lua_State *L) {
  NSMutableAttributedString *s = [NSMutableAttributedString new];
  for (int i = 1; i <= 2; i++) { id x = hs_value(L, i); [s appendAttributedString:[x isKindOfClass:NSAttributedString.class] ? x : [[NSAttributedString alloc] initWithString:[x description] ?: @""]]; }
  hs_push(L, s, STYLED); return 1;
}
static const luaL_Reg styledMethods[] = { { "__concat", styled_join }, { NULL, NULL } };

static NSAttributedString *words(id text, id fontName, CGFloat size, id textColour, id alignment) {
  if ([text isKindOfClass:NSAttributedString.class]) return text;
  NSMutableParagraphStyle *p = [NSMutableParagraphStyle new];
  p.alignment = [alignment isEqual:@"center"] ? NSTextAlignmentCenter : [alignment isEqual:@"right"] ? NSTextAlignmentRight : NSTextAlignmentLeft;
  return [[NSAttributedString alloc] initWithString:[text description] ?: @"" attributes:@{ NSFontAttributeName: font(fontName, size), NSForegroundColorAttributeName: colour(textColour), NSParagraphStyleAttributeName: p }];
}
static int text_size(lua_State *L) {                          // text, font name, size, [widest it may be] -> width, height
  CGFloat widest = luaL_optnumber(L, 4, 100000);
  NSRect r = [words(hs_value(L, 1), hs_value(L, 2), luaL_optnumber(L, 3, 13), nil, nil) boundingRectWithSize:NSMakeSize(widest, 100000) options:NSStringDrawingUsesLineFragmentOrigin];
  lua_pushnumber(L, ceil(r.size.width)); lua_pushnumber(L, ceil(r.size.height)); return 2;
}

#pragma mark - drawing

static NSBezierPath *shapeOf(NSDictionary *e) {
  NSString *type = e[@"type"];
  if ([type isEqual:@"rectangle"]) { id r = e[@"roundedRectRadii"]; return [NSBezierPath bezierPathWithRoundedRect:rect(e[@"frame"]) xRadius:number(part(r, @"xRadius"), 0) yRadius:number(part(r, @"yRadius"), 0)]; }
  if ([type isEqual:@"circle"]) { NSPoint c = point(e[@"center"], @"x", @"y"); CGFloat r = number(e[@"radius"], 0); return [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(c.x - r, c.y - r, 2 * r, 2 * r)]; }
  if ([type isEqual:@"segments"]) {
    NSBezierPath *p = [NSBezierPath bezierPath]; id all = e[@"coordinates"]; if (![all isKindOfClass:NSArray.class]) return p;
    for (id c in all) {
      if (p.empty) [p moveToPoint:point(c, @"x", @"y")];
      else if (part(c, @"c1x")) [p curveToPoint:point(c, @"x", @"y") controlPoint1:point(c, @"c1x", @"c1y") controlPoint2:point(c, @"c2x", @"c2y")];
      else [p lineToPoint:point(c, @"x", @"y")];
    }
    if ([e[@"closed"] boolValue]) [p closePath];
    return p;
  }
  return nil;
}

static void paint(NSArray<NSDictionary *> *elements, CGFloat scale) {
  NSGraphicsContext *g = NSGraphicsContext.currentContext; [g saveGraphicsState];
  if (scale != 1) { NSAffineTransform *t = [NSAffineTransform transform]; [t scaleBy:scale]; [t concat]; }
  for (NSDictionary *e in elements) {
    [g saveGraphicsState];
    if ([e[@"withShadow"] boolValue]) {
      NSShadow *s = [NSShadow new]; id d = e[@"shadow"], o = part(d, @"offset");
      s.shadowBlurRadius = number(part(d, @"blurRadius"), 5); s.shadowColor = colour(part(d, @"color")); s.shadowOffset = NSMakeSize(number(part(o, @"w"), 0), number(part(o, @"h"), 0)); [s set];
    }
    if ([e[@"type"] isEqual:@"text"]) [words(e[@"text"], e[@"textFont"], number(e[@"textSize"], 13), e[@"textColor"], e[@"textAlignment"]) drawWithRect:rect(e[@"frame"]) options:NSStringDrawingUsesLineFragmentOrigin];
    else {
      NSBezierPath *p = shapeOf(e); NSString *how = e[@"action"];
      p.lineWidth = number(e[@"strokeWidth"], 1); if ([e[@"strokeCapStyle"] isEqual:@"round"]) p.lineCapStyle = NSLineCapStyleRound;
      if (![how isEqual:@"stroke"]) { [colour(e[@"fillColor"]) setFill]; [p fill]; }
      if (![how isEqual:@"fill"]) { [colour(e[@"strokeColor"]) setStroke]; [p stroke]; }
    }
    [g restoreGraphicsState];
  }
  [g restoreGraphicsState];
}

#pragma mark - pictures

#define PICTURE "hs.picture"
static int picture_save(lua_State *L) {                       // as a PNG, at twice the size, as on a sharp screen
  NSImage *i = hs_get(L, 1, PICTURE); NSInteger w = i.size.width * 2, h = i.size.height * 2;
  NSBitmapImageRep *b = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:w pixelsHigh:h bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0]; b.size = i.size;
  [NSGraphicsContext saveGraphicsState]; NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:b];
  [i drawInRect:NSMakeRect(0, 0, i.size.width, i.size.height)]; [NSGraphicsContext restoreGraphicsState];
  lua_pushboolean(L, [[b representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(luaL_checkstring(L, 2)) atomically:YES]); return 1;
}
static const luaL_Reg pictureMethods[] = { { "saveToFile", picture_save }, { NULL, NULL } };

#pragma mark - a window without edges, drawn from a list of shapes

@interface HSPanel : NSPanel @end
@implementation HSPanel                                       // never takes the keyboard from the app you're typing in
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

@class HSCanvas;
@interface HSCanvasView : NSView @property (nonatomic, weak) HSCanvas *canvas; @end

@interface HSCanvas : NSObject { @public int onMouse; BOOL wantsDown, wantsUp, wantsEnter; }
@property (nonatomic) HSPanel *panel; @property (nonatomic) HSCanvasView *view; @property (nonatomic) NSMutableArray<NSMutableDictionary *> *elements;
@property (nonatomic) CGFloat scale; @property (nonatomic) NSString *under;
@end

static NSRect fromTop(NSRect r) { r.origin.y = NSMaxY(NSScreen.screens.firstObject.frame) - r.origin.y - r.size.height; return r; }   // Lua counts down from the top of the main screen, macOS up from its bottom

@implementation HSCanvas
- (instancetype)initWithFrame:(NSRect)frame {
  if (!(self = [super init])) return nil;
  onMouse = LUA_NOREF; _scale = 1; _elements = [NSMutableArray array];
  _view = [[HSCanvasView alloc] initWithFrame:NSMakeRect(0, 0, frame.size.width, frame.size.height)]; _view.canvas = self;
  _panel = [[HSPanel alloc] initWithContentRect:fromTop(frame) styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:YES];
  _panel.releasedWhenClosed = NO; _panel.opaque = NO; _panel.backgroundColor = NSColor.clearColor; _panel.hasShadow = NO; _panel.hidesOnDeactivate = NO; _panel.ignoresMouseEvents = YES;
  _panel.level = CGWindowLevelForKey(kCGOverlayWindowLevelKey); _panel.animationBehavior = NSWindowAnimationBehaviorNone; _panel.restorable = NO;
  _panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorStationary | NSWindowCollectionBehaviorFullScreenAuxiliary;
  _panel.contentView = _view;
  return self;
}
- (void)tell:(NSString *)what about:(NSString *)name { if (hs_start(onMouse)) { hs_pushValue(HS, what); hs_pushValue(HS, name); hs_finish(2, 0); } }
- (NSString *)nameAt:(NSPoint)p wants:(NSString *)what {      // the topmost one under the mouse that wants to hear about it
  p.x /= _scale; p.y /= _scale;
  for (NSDictionary *e in _elements.reverseObjectEnumerator) if ([e[what] boolValue] && [shapeOf(e) containsPoint:p]) return [e[@"id"] description];
  return nil;
}
- (void)mouseAt:(NSPoint)p inside:(BOOL)inside {
  NSString *now = inside ? [self nameAt:p wants:@"trackMouseEnterExit"] : nil, *before = _under;
  if (now == before || [now isEqual:before]) return;
  _under = now; if (before) [self tell:@"mouseExit" about:before]; if (now) [self tell:@"mouseEnter" about:now];
}
- (void)close { hs_drop(&onMouse); [_panel orderOut:nil]; }
- (void)letGo { [self close]; }
@end

@implementation HSCanvasView
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (void)drawRect:(NSRect)r { paint(_canvas.elements, _canvas.scale); }
- (void)updateTrackingAreas {
  [super updateTrackingAreas]; for (NSTrackingArea *a in self.trackingAreas.copy) [self removeTrackingArea:a];
  [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect owner:self userInfo:nil]];
}
- (NSPoint)at:(NSEvent *)e { return [self convertPoint:e.locationInWindow fromView:nil]; }
- (void)mouseEntered:(NSEvent *)e { HSCanvas *c = _canvas; if (c->wantsEnter) [c tell:@"mouseEnter" about:@"_canvas_"]; [c mouseAt:[self at:e] inside:YES]; }
- (void)mouseExited:(NSEvent *)e { HSCanvas *c = _canvas; [c mouseAt:NSZeroPoint inside:NO]; if (c->wantsEnter) [c tell:@"mouseExit" about:@"_canvas_"]; }
- (void)mouseMoved:(NSEvent *)e { [_canvas mouseAt:[self at:e] inside:YES]; }
- (void)mouseDown:(NSEvent *)e { HSCanvas *c = _canvas; NSString *n = [c nameAt:[self at:e] wants:@"trackMouseDown"]; if (n) [c tell:@"mouseDown" about:n]; else if (c->wantsDown) [c tell:@"mouseDown" about:@"_canvas_"]; }
- (void)mouseUp:(NSEvent *)e { HSCanvas *c = _canvas; if (c->wantsUp && NSPointInRect([self at:e], self.bounds)) [c tell:@"mouseUp" about:@"_canvas_"]; }
@end

#define CANVAS "hs.canvas"
static HSCanvas *canvas(lua_State *L) { return hs_get(L, 1, CANVAS); }
static NSRect frameAt(lua_State *L, int i) { return NSMakeRect(luaL_checknumber(L, i), luaL_checknumber(L, i + 1), luaL_checknumber(L, i + 2), luaL_checknumber(L, i + 3)); }
static int canvas_new(lua_State *L) { hs_push(L, [[HSCanvas alloc] initWithFrame:frameAt(L, 1)], CANVAS); return 1; }
static int canvas_put(lua_State *L) {                         // number, element
  HSCanvas *c = canvas(L); lua_Integer i = luaL_checkinteger(L, 2); id e = hs_value(L, 3);
  luaL_argcheck(L, i >= 1 && i <= (lua_Integer)c.elements.count + 1, 2, "shapes are numbered from 1, without gaps"); luaL_argcheck(L, [e isKindOfClass:NSDictionary.class], 3, "a shape is a table");
  c.elements[i - 1] = [e mutableCopy]; c.view.needsDisplay = YES; return 0;
}
static int canvas_set(lua_State *L) {                         // number, what, value
  HSCanvas *c = canvas(L); lua_Integer i = luaL_checkinteger(L, 2); luaL_argcheck(L, i >= 1 && i <= (lua_Integer)c.elements.count, 2, "there's no such shape");
  NSString *k = @(luaL_checkstring(L, 3)); id v = hs_value(L, 4);
  if (![v isEqual:c.elements[i - 1][k]]) { c.elements[i - 1][k] = v; c.view.needsDisplay = YES; }
  return 0;
}
static int canvas_scale(lua_State *L) { HSCanvas *c = canvas(L); c.scale = luaL_checknumber(L, 2); c.view.needsDisplay = YES; return 0; }
static int canvas_frame(lua_State *L) { [canvas(L).panel setFrame:fromTop(frameAt(L, 2)) display:NO]; return 0; }
static int canvas_alpha(lua_State *L) { canvas(L).panel.alphaValue = luaL_checknumber(L, 2); return 0; }
static int canvas_show(lua_State *L) {
  NSPanel *p = canvas(L).panel; double fade = luaL_optnumber(L, 2, 0);
#ifdef TESTING
  if (getenv("HIDDEN")) return 0;                             // tests don't put anything on your screen
#endif
  if (fade > 0) p.alphaValue = 0;
  [p orderFrontRegardless];
  if (fade > 0) [NSAnimationContext runAnimationGroup:^(NSAnimationContext *a) { a.duration = fade; p.animator.alphaValue = 1; }];
  return 0;
}
static int canvas_hide(lua_State *L) { [canvas(L).panel orderOut:nil]; return 0; }
static int canvas_delete(lua_State *L) {
  HSCanvas *c = canvas(L); double fade = luaL_optnumber(L, 2, 0); hs_drop(&c->onMouse); c.panel.ignoresMouseEvents = YES;
  if (fade <= 0 || !c.panel.visible) { [c close]; return 0; }
  NSPanel *p = c.panel; [NSAnimationContext runAnimationGroup:^(NSAnimationContext *a) { a.duration = fade; p.animator.alphaValue = 0; } completionHandler:^{ [p orderOut:nil]; (void)c; }]; return 0;
}
static int canvas_mouse(lua_State *L) { HSCanvas *c = canvas(L); hs_drop(&c->onMouse); c->onMouse = hs_keep(L, 2); c.panel.ignoresMouseEvents = c->onMouse == LUA_NOREF; return 0; }
static int canvas_events(lua_State *L) { HSCanvas *c = canvas(L); c->wantsDown = lua_toboolean(L, 2); c->wantsUp = lua_toboolean(L, 3); c->wantsEnter = lua_toboolean(L, 4); return 0; }
static int canvas_picture(lua_State *L) {
  HSCanvas *c = canvas(L); NSMutableArray *all = [NSMutableArray array]; for (NSDictionary *e in c.elements) [all addObject:e.copy]; CGFloat scale = c.scale;
  hs_push(L, [NSImage imageWithSize:c.view.bounds.size flipped:YES drawingHandler:^BOOL(NSRect r) { paint(all, scale); return YES; }], PICTURE); return 1;
}
static const luaL_Reg canvasMethods[] = { { "put", canvas_put }, { "set", canvas_set }, { "scale", canvas_scale }, { "frame", canvas_frame }, { "alpha", canvas_alpha }, { "show", canvas_show }, { "hide", canvas_hide }, { "delete", canvas_delete },
  { "mouse", canvas_mouse }, { "events", canvas_events }, { "picture", canvas_picture }, { NULL, NULL } };

static int screen(lua_State *L) {                             // the usable part of the screen you're working on
  NSRect r = fromTop((NSScreen.mainScreen ?: NSScreen.screens.firstObject).visibleFrame);
  hs_pushValue(L, @{ @"x": @(r.origin.x), @"y": @(r.origin.y), @"w": @(r.size.width), @"h": @(r.size.height) }); return 1;
}

#pragma mark - the menu bar icon

@interface HSMenu : NSObject <NSMenuDelegate> { @public int fill; NSMutableArray<NSNumber *> *kept; } @property (nonatomic) NSStatusItem *item; @end
@implementation HSMenu
- (instancetype)init {
  if (!(self = [super init])) return nil;
  fill = LUA_NOREF; kept = [NSMutableArray array]; _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
#ifdef TESTING
  if (getenv("HIDDEN")) _item.visible = NO;
#endif
  _item.menu = [NSMenu new]; _item.menu.delegate = self; _item.menu.autoenablesItems = NO; _item.button.toolTip = @"Dictation"; _item.button.accessibilityLabel = @"Dictation"; return self;
}
- (void)forget { for (NSNumber *n in kept) { int ref = n.intValue; hs_drop(&ref); } [kept removeAllObjects]; }
- (void)menuNeedsUpdate:(NSMenu *)menu {                      // made afresh each time you open it
  [menu removeAllItems]; [self forget];
  if (!hs_start(fill) || !hs_finish(0, 1)) return;
  [self add:lua_gettop(HS) to:menu]; lua_pop(HS, 1);
}
- (void)add:(int)list to:(NSMenu *)menu {                     // the list of items at this place on the stack
  if (!lua_istable(HS, list)) return;
  luaL_checkstack(HS, 10, NULL);
  for (lua_Integer k = 1, n = (lua_Integer)lua_rawlen(HS, list); k <= n; k++) {
    lua_rawgeti(HS, list, k); int at = lua_gettop(HS);
    if (lua_istable(HS, at)) {
      lua_getfield(HS, at, "title"); NSString *title = [hs_value(HS, -1) description] ?: @""; lua_pop(HS, 1);
      if ([title isEqual:@"-"]) [menu addItem:NSMenuItem.separatorItem];
      else {
        NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""]; [menu addItem:i];
        lua_getfield(HS, at, "disabled"); i.enabled = !lua_toboolean(HS, -1); lua_getfield(HS, at, "checked"); i.state = lua_toboolean(HS, -1) ? NSControlStateValueOn : NSControlStateValueOff;
        lua_getfield(HS, at, "tooltip"); if (lua_isstring(HS, -1)) i.toolTip = hs_value(HS, -1); lua_pop(HS, 3);
        lua_getfield(HS, at, "fn"); if (lua_isfunction(HS, -1)) { int ref = hs_keep(HS, -1); [kept addObject:@(ref)]; i.representedObject = @(ref); i.target = self; i.action = @selector(chosen:); } lua_pop(HS, 1);
        lua_getfield(HS, at, "menu"); if (lua_istable(HS, -1)) { i.submenu = [NSMenu new]; i.submenu.autoenablesItems = NO; [self add:lua_gettop(HS) to:i.submenu]; } lua_pop(HS, 1);
      }
    }
    lua_settop(HS, at - 1);
  }
}
- (void)chosen:(NSMenuItem *)i { if (hs_start([i.representedObject intValue])) hs_finish(0, 0); }
- (void)close { if (_item) [NSStatusBar.systemStatusBar removeStatusItem:_item]; _item = nil; [self forget]; hs_drop(&fill); }
- (void)letGo { [self close]; }
@end
#define MENU "hs.menu"
static int menu_new(lua_State *L) { hs_push(L, [HSMenu new], MENU); return 1; }
static int menu_fill(lua_State *L) { HSMenu *m = hs_get(L, 1, MENU); hs_drop(&m->fill); m->fill = hs_keep(L, 2); lua_settop(L, 1); return 1; }
static int menu_icon(lua_State *L) { HSMenu *m = hs_get(L, 1, MENU); NSImage *i = [(NSImage *)hs_get(L, 2, PICTURE) copy]; i.template = lua_toboolean(L, 3); m.item.button.image = i; lua_settop(L, 1); return 1; }
static int menu_delete(lua_State *L) { [(HSMenu *)hs_get(L, 1, MENU) close]; return 0; }
static const luaL_Reg menuMethods[] = { { "setMenu", menu_fill }, { "setIcon", menu_icon }, { "delete", menu_delete }, { NULL, NULL } };

void hs_draw(lua_State *L) {
  hs_type(L, STYLED, styledMethods); hs_type(L, PICTURE, pictureMethods); hs_type(L, CANVAS, canvasMethods); hs_type(L, MENU, menuMethods);
  luaL_setfuncs(L, (luaL_Reg[]){ { "styled", styled_new }, { "textSize", text_size }, { "canvas", canvas_new }, { "screen", screen }, { "menu", menu_new }, { NULL, NULL } }, 0);
}
