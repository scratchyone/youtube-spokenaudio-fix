//
//  SpokenAudioFix.m
//
//  Jailed tweak for YouTube on iOS that makes Apple Maps turn-by-turn prompts
//  PAUSE the video's audio instead of DUCKING it.
//
//  Background
//  ----------
//  iOS decides whether a navigation prompt ducks or pauses other audio based on
//  the *other* app's AVAudioSession mode. When Apple Maps speaks a prompt it uses
//  `interruptSpokenAudioAndMixWithOthers`, which INTERRUPTS (pauses) sessions
//  whose mode is `AVAudioSessionModeSpokenAudio` but merely DUCKS everything
//  else. YouTube configures its playback session with `...ModeDefault`, so with
//  "Pause Spoken Audio" enabled in Maps you still lose a second or two of audio
//  under every prompt.
//
//  Fix: while the session category is Playback, force the mode to
//  `AVAudioSessionModeSpokenAudio`. Maps then pauses YouTube and YouTube resumes
//  itself when the prompt ends.
//
//  Note (the part that actually mattered): YouTube configures playback via the
//  5-argument `setCategory:mode:routeSharingPolicy:options:error:`, NOT the more
//  common 4-arg variant. Hooking only the usual setters does nothing. We hook
//  every variant below; the 5-arg one is the one that fires for video playback.
//
//  Implementation: pure Objective-C runtime swizzling in a load constructor — no
//  CydiaSubstrate / ElleKit / logos dependency, so the built dylib links only
//  system frameworks and can be signed as-is by Feather/Sideloadly.
//
//  Build SAF_DEBUG=1 to enable NSLog tracing (tag "SAFIX"). Off by default.
//  Diagnostic HUD: three-finger long-press (~0.7s) toggles an on-screen readout
//  of the last Playback session config. Hidden by default.
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "SAFPrefs.h"

#if defined(SAF_DEBUG) && SAF_DEBUG
  #define SAFLOG(fmt, ...) NSLog(@"SAFIX " fmt, ##__VA_ARGS__)
#else
  #define SAFLOG(fmt, ...) do {} while (0)
#endif

// Last PLAYBACK-category config, for the HUD (kept separate from haptics noise).
static NSString *gpVia    = @"(none)";
static NSString *gpReq    = @"(none)";
static NSString *gpForced = @"(none)";
static NSString *gpEff    = @"(none)";

static BOOL ShouldForce(NSString *category) {
    return [category isEqualToString:AVAudioSessionCategoryPlayback];
}

static void RecordPlayback(id session, NSString *via, NSString *req, NSString *forced) {
    NSString *eff = @"?";
    @try { eff = [session valueForKey:@"mode"] ?: @"(nil)"; } @catch (__unused id e) {}
    gpVia = via; gpReq = req ?: @"(default)"; gpForced = forced; gpEff = eff;
    SAFLOG(@"PLAYBACK via=%@ requested=%@ forced=%@ effective-after=%@", via, req, forced, eff);
}

// setCategory:mode:options:error:
static BOOL (*o_CMOE)(id, SEL, NSString *, NSString *, NSUInteger, NSError **);
static BOOL r_CMOE(id self, SEL _cmd, NSString *c, NSString *m, NSUInteger o, NSError **e) {
    BOOL force = ShouldForce(c);
    SAFLOG(@"setCategory:mode:options: cat=%@ mode=%@ opt=%lu force=%d", c, m, (unsigned long)o, force);
    NSString *use = force ? AVAudioSessionModeSpokenAudio : m;
    BOOL rv = o_CMOE(self, _cmd, c, use, o, e);
    if (force) RecordPlayback(self, @"setCategory:mode:options:", m, use);
    return rv;
}

// setCategory:mode:routeSharingPolicy:options:error:  (the one YouTube uses for video)
static BOOL (*o_CMRPOE)(id, SEL, NSString *, NSString *, NSUInteger, NSUInteger, NSError **);
static BOOL r_CMRPOE(id self, SEL _cmd, NSString *c, NSString *m, NSUInteger rsp, NSUInteger o, NSError **e) {
    BOOL force = ShouldForce(c);
    SAFLOG(@"setCategory:mode:routeSharingPolicy:options: cat=%@ mode=%@ rsp=%lu opt=%lu force=%d",
           c, m, (unsigned long)rsp, (unsigned long)o, force);
    NSString *use = force ? AVAudioSessionModeSpokenAudio : m;
    BOOL rv = o_CMRPOE(self, _cmd, c, use, rsp, o, e);
    if (force) RecordPlayback(self, @"setCategory:mode:rsp:options:", m, use);
    return rv;
}

// setCategory:error:
static BOOL (*o_CE)(id, SEL, NSString *, NSError **);
static BOOL r_CE(id self, SEL _cmd, NSString *c, NSError **e) {
    BOOL force = ShouldForce(c);
    SAFLOG(@"setCategory:error: cat=%@ force=%d", c, force);
    if (force) {
        BOOL rv = ((BOOL (*)(id, SEL, NSString *, NSString *, NSUInteger, NSError **))objc_msgSend)(
            self, @selector(setCategory:mode:options:error:),
            c, AVAudioSessionModeSpokenAudio, (NSUInteger)0, e);
        RecordPlayback(self, @"setCategory:error:", @"(default)", AVAudioSessionModeSpokenAudio);
        return rv;
    }
    return o_CE(self, _cmd, c, e);
}

// setCategory:withOptions:error:
static BOOL (*o_CWOE)(id, SEL, NSString *, NSUInteger, NSError **);
static BOOL r_CWOE(id self, SEL _cmd, NSString *c, NSUInteger o, NSError **e) {
    BOOL force = ShouldForce(c);
    SAFLOG(@"setCategory:withOptions: cat=%@ opt=%lu force=%d", c, (unsigned long)o, force);
    if (force) {
        BOOL rv = ((BOOL (*)(id, SEL, NSString *, NSString *, NSUInteger, NSError **))objc_msgSend)(
            self, @selector(setCategory:mode:options:error:),
            c, AVAudioSessionModeSpokenAudio, o, e);
        RecordPlayback(self, @"setCategory:withOptions:", @"(default)", AVAudioSessionModeSpokenAudio);
        return rv;
    }
    return o_CWOE(self, _cmd, c, o, e);
}

// setMode:error:
static BOOL (*o_ME)(id, SEL, NSString *, NSError **);
static BOOL r_ME(id self, SEL _cmd, NSString *m, NSError **e) {
    NSString *cat = @"?";
    @try { cat = [self valueForKey:@"category"]; } @catch (__unused id ex) {}
    BOOL force = ShouldForce(cat);
    SAFLOG(@"setMode: mode=%@ currentCat=%@ force=%d", m, cat, force);
    if (force) {
        BOOL rv = o_ME(self, _cmd, AVAudioSessionModeSpokenAudio, e);
        RecordPlayback(self, @"setMode:", m, AVAudioSessionModeSpokenAudio);
        return rv;
    }
    return o_ME(self, _cmd, m, e);
}

static void Swizzle(Class cls, SEL sel, IMP newImp, IMP *store) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) { SAFLOG(@"  (selector not found: %@)", NSStringFromSelector(sel)); return; }
    *store = method_getImplementation(m);
    method_setImplementation(m, newImp);
    SAFLOG(@"  hooked %@", NSStringFromSelector(sel));
}

// Always-on: watches for interruptions so we can rewind on resume (if enabled).
@interface SAFObserver : NSObject @end
@implementation SAFObserver
- (void)interrupted:(NSNotification *)n {
    NSNumber *type = n.userInfo[AVAudioSessionInterruptionTypeKey];
    SAFLOG(@"INTERRUPTION type=%@ userInfo=%@", type, n.userInfo);
    if (type.unsignedIntegerValue == AVAudioSessionInterruptionTypeEnded && SAFRewindEnabled()) {
        double secs = SAFRewindSeconds();
        if (secs <= 0) return;
        // Let YouTube's own resume settle, then rewind so you catch the recap.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.30 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            SAFRewindActiveVideoBySeconds(secs);
        });
    }
}
@end
static SAFObserver *gObs;

#pragma mark - Diagnostic HUD (3-finger long-press toggles)

@interface SAFHud : NSObject
@property (nonatomic, strong) UILabel *label;
@property (nonatomic, strong) NSTimer *timer;
+ (instancetype)shared;
- (void)attachToWindow:(UIWindow *)win;
- (void)toggle:(UILongPressGestureRecognizer *)g;
@end
@implementation SAFHud
+ (instancetype)shared { static SAFHud *s; static dispatch_once_t o; dispatch_once(&o,^{s=[SAFHud new];}); return s; }
- (void)attachToWindow:(UIWindow *)win {
    if (!win || self.label.superview == win) return;
    if (!self.label) {
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(8,70,380,104)];
        l.numberOfLines=0; l.font=[UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
        l.textColor=[UIColor greenColor]; l.backgroundColor=[[UIColor blackColor] colorWithAlphaComponent:0.72];
        l.layer.cornerRadius=6; l.clipsToBounds=YES; l.userInteractionEnabled=NO; l.hidden=YES;
        self.label=l;
    }
    [win addSubview:self.label]; [win bringSubviewToFront:self.label];
    UILongPressGestureRecognizer *g=[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(toggle:)];
    g.numberOfTouchesRequired=3; g.minimumPressDuration=0.7; g.cancelsTouchesInView=NO;
    [win addGestureRecognizer:g];
}
- (void)toggle:(UILongPressGestureRecognizer *)g {
    if (g.state!=UIGestureRecognizerStateBegan) return;
    self.label.hidden=!self.label.hidden;
    if (!self.label.hidden) {
        [self.label.superview bringSubviewToFront:self.label];
        if (!self.timer) self.timer=[NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t){
            [SAFHud shared].label.text=[NSString stringWithFormat:
              @" SpokenAudioFix (last PLAYBACK)\n via:      %@\n yt-mode:  %@\n forced:   %@\n effective:%@",
              gpVia, gpReq, gpForced, gpEff];
        }];
    }
}
@end
static void (*o_mkv)(id, SEL);
static void r_mkv(id self, SEL _cmd) {
    o_mkv(self, _cmd);
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([self isKindOfClass:[UIWindow class]]) [[SAFHud shared] attachToWindow:(UIWindow *)self];
    });
}

__attribute__((constructor))
static void Init(void) {
    @autoreleasepool {
        SAFLOG(@"loaded into %@", [NSProcessInfo processInfo].processName);
        Class s = objc_getClass("AVAudioSession");
        if (s) {
            Swizzle(s, @selector(setCategory:mode:options:error:), (IMP)r_CMOE, (IMP*)&o_CMOE);
            Swizzle(s, @selector(setCategory:mode:routeSharingPolicy:options:error:), (IMP)r_CMRPOE, (IMP*)&o_CMRPOE);
            Swizzle(s, @selector(setCategory:error:), (IMP)r_CE, (IMP*)&o_CE);
            Swizzle(s, @selector(setCategory:withOptions:error:), (IMP)r_CWOE, (IMP*)&o_CWOE);
            Swizzle(s, @selector(setMode:error:), (IMP)r_ME, (IMP*)&o_ME);
        } else { SAFLOG(@"ERROR: AVAudioSession class not found"); }
        SAFRegisterDefaults();
        gObs = [SAFObserver new];
        [[NSNotificationCenter defaultCenter] addObserver:gObs selector:@selector(interrupted:)
            name:AVAudioSessionInterruptionNotification object:nil];
        Class w = objc_getClass("UIWindow");
        if (w) Swizzle(w, @selector(makeKeyAndVisible), (IMP)r_mkv, (IMP*)&o_mkv);
    }
}
