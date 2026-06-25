//
//  SAFPrefs.h — shared preference keys + accessors for SpokenAudioFix.
//
//  Stored in YouTube's own NSUserDefaults domain (com.google.ios.youtube),
//  which is fine: we run inside that process.
//
#import <Foundation/Foundation.h>

static NSString *const kSAFRewindEnabled = @"SAF_rewindEnabled"; // BOOL, default NO
static NSString *const kSAFRewindSeconds = @"SAF_rewindSeconds"; // double, default 5.0

static const double kSAFRewindMin = 0.0;
static const double kSAFRewindMax = 20.0;
static const double kSAFRewindDefault = 5.0;

static inline void SAFRegisterDefaults(void) {
    [[NSUserDefaults standardUserDefaults] registerDefaults:@{
        kSAFRewindEnabled: @NO,
        kSAFRewindSeconds: @(kSAFRewindDefault),
    }];
}

static inline BOOL SAFRewindEnabled(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kSAFRewindEnabled];
}

static inline double SAFRewindSeconds(void) {
    // clamp defensively in case a stale/out-of-range value was written
    double v = [[NSUserDefaults standardUserDefaults] doubleForKey:kSAFRewindSeconds];
    if (v < kSAFRewindMin) v = kSAFRewindMin;
    if (v > kSAFRewindMax) v = kSAFRewindMax;
    return v;
}

static inline void SAFSetRewindEnabled(BOOL on) {
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:kSAFRewindEnabled];
}

static inline void SAFSetRewindSeconds(double s) {
    if (s < kSAFRewindMin) s = kSAFRewindMin;
    if (s > kSAFRewindMax) s = kSAFRewindMax;
    [[NSUserDefaults standardUserDefaults] setDouble:s forKey:kSAFRewindSeconds];
}

// Implemented in SAFRewind.m — seeks the active YouTube video back by `seconds`.
// Safe to call from any thread; no-op if no active player is known.
extern void SAFRewindActiveVideoBySeconds(double seconds);
