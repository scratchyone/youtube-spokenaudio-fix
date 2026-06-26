//
//  Tweak.xm — SpokenAudioFix core hooks (Theos / Logos)
//
//  Makes Apple Maps turn-by-turn prompts PAUSE YouTube's audio instead of
//  DUCKING it.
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
//  The part that actually mattered: YouTube configures playback via the 5-arg
//  `setCategory:mode:routeSharingPolicy:options:error:`, NOT the more common
//  4-arg variant. We hook every variant below; the 5-arg one is the one that
//  fires for video playback.
//
//  Build SAF_DEBUG=1 to enable NSLog tracing (tag "SAFIX"). Off by default.
//

#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import "SAFPrefs.h"

#if defined(SAF_DEBUG) && SAF_DEBUG
  #define SAFLOG(fmt, ...) NSLog(@"SAFIX " fmt, ##__VA_ARGS__)
#else
  #define SAFLOG(fmt, ...) do {} while (0)
#endif

static BOOL ShouldForce(NSString *category) {
    return [category isEqualToString:AVAudioSessionCategoryPlayback];
}

// Debug-only trace of the resulting Playback session config.
static void RecordPlayback(__unused id session, __unused NSString *via,
                           __unused NSString *req, __unused NSString *forced) {
#if defined(SAF_DEBUG) && SAF_DEBUG
    NSString *eff = @"?";
    @try { eff = [session valueForKey:@"mode"] ?: @"(nil)"; } @catch (__unused id e) {}
    SAFLOG(@"PLAYBACK via=%@ requested=%@ forced=%@ effective-after=%@", via, req, forced, eff);
#endif
}

#pragma mark - AVAudioSession: force SpokenAudio mode for Playback sessions

%hook AVAudioSession

// setCategory:mode:options:error:
- (BOOL)setCategory:(NSString *)c mode:(NSString *)m options:(NSUInteger)o error:(NSError **)e {
    BOOL force = ShouldForce(c);
    SAFLOG(@"setCategory:mode:options: cat=%@ mode=%@ opt=%lu force=%d", c, m, (unsigned long)o, force);
    NSString *use = force ? AVAudioSessionModeSpokenAudio : m;
    BOOL rv = %orig(c, use, o, e);
    if (force) RecordPlayback(self, @"setCategory:mode:options:", m, use);
    return rv;
}

// setCategory:mode:routeSharingPolicy:options:error:  (the one YouTube uses for video)
- (BOOL)setCategory:(NSString *)c mode:(NSString *)m routeSharingPolicy:(NSUInteger)rsp options:(NSUInteger)o error:(NSError **)e {
    BOOL force = ShouldForce(c);
    SAFLOG(@"setCategory:mode:routeSharingPolicy:options: cat=%@ mode=%@ rsp=%lu opt=%lu force=%d",
           c, m, (unsigned long)rsp, (unsigned long)o, force);
    NSString *use = force ? AVAudioSessionModeSpokenAudio : m;
    BOOL rv = %orig(c, use, rsp, o, e);
    if (force) RecordPlayback(self, @"setCategory:mode:rsp:options:", m, use);
    return rv;
}

// setCategory:error:  -> redirect to the mode-aware setter when forcing
- (BOOL)setCategory:(NSString *)c error:(NSError **)e {
    BOOL force = ShouldForce(c);
    SAFLOG(@"setCategory:error: cat=%@ force=%d", c, force);
    if (force) {
        BOOL rv = [self setCategory:c mode:AVAudioSessionModeSpokenAudio options:0 error:e];
        RecordPlayback(self, @"setCategory:error:", @"(default)", AVAudioSessionModeSpokenAudio);
        return rv;
    }
    return %orig(c, e);
}

// setCategory:withOptions:error:  -> redirect to the mode-aware setter when forcing
- (BOOL)setCategory:(NSString *)c withOptions:(NSUInteger)o error:(NSError **)e {
    BOOL force = ShouldForce(c);
    SAFLOG(@"setCategory:withOptions: cat=%@ opt=%lu force=%d", c, (unsigned long)o, force);
    if (force) {
        BOOL rv = [self setCategory:c mode:AVAudioSessionModeSpokenAudio options:o error:e];
        RecordPlayback(self, @"setCategory:withOptions:", @"(default)", AVAudioSessionModeSpokenAudio);
        return rv;
    }
    return %orig(c, o, e);
}

// setMode:error:  -> force SpokenAudio while the current category is Playback
- (BOOL)setMode:(NSString *)m error:(NSError **)e {
    NSString *cat = @"?";
    @try { cat = [self valueForKey:@"category"]; } @catch (__unused id ex) {}
    BOOL force = ShouldForce(cat);
    SAFLOG(@"setMode: mode=%@ currentCat=%@ force=%d", m, cat, force);
    if (force) {
        BOOL rv = %orig(AVAudioSessionModeSpokenAudio, e);
        RecordPlayback(self, @"setMode:", m, AVAudioSessionModeSpokenAudio);
        return rv;
    }
    return %orig(m, e);
}

%end

#pragma mark - Interruption observer (rewind on resume, if enabled)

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

#pragma mark - Init

%ctor {
    @autoreleasepool {
        SAFLOG(@"loaded into %@", [NSProcessInfo processInfo].processName);
        SAFRegisterDefaults();
        gObs = [SAFObserver new];
        [[NSNotificationCenter defaultCenter] addObserver:gObs selector:@selector(interrupted:)
            name:AVAudioSessionInterruptionNotification object:nil];
    }
}
