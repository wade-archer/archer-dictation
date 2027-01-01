// Runs the Lua in a folder's boot.lua on the app's own layer: real timers, helper programs, files, text and pictures.
// Its clipboard is one of its own, and with HIDDEN set nothing shows on your screen.
//   run <folder with boot.lua> <name=value>…
#import "../Sources/hs.h"
extern NSPasteboard *hs_pasteboard;
@interface Host : NSObject <HSHost, NSApplicationDelegate> @property NSArray *arguments; @end
@implementation Host
- (void)quit { id bad = hs_call(@"bad", @[]); hs_close(); exit([bad intValue] > 0); }
- (void)relaunch { hs_log(@"RELAUNCH"); }
- (void)openSettings:(NSString *)page { hs_log(@"SETTINGS %@", page); }
- (void)applicationDidFinishLaunching:(NSNotification *)n {
  NSMutableDictionary *facts = [NSMutableDictionary dictionary];
  for (NSString *a in [_arguments subarrayWithRange:NSMakeRange(2, _arguments.count - 2)]) { NSRange r = [a rangeOfString:@"="]; facts[[a substringToIndex:r.location]] = [a substringFromIndex:NSMaxRange(r)]; }
  if (!hs_open(_arguments[1], facts, self)) exit(2);
}
@end
int main(int argc, char **argv) {
  @autoreleasepool {
    setvbuf(stdout, NULL, _IOLBF, 0);
    NSApplication *app = NSApplication.sharedApplication; app.activationPolicy = NSApplicationActivationPolicyAccessory;
    hs_pasteboard = NSPasteboard.pasteboardWithUniqueName; Host *h = [Host new]; h.arguments = NSProcessInfo.processInfo.arguments; app.delegate = h; [app run]; (void)h;
  }
}
