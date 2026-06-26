//
//  SAFRewind.xm — seeks the currently-playing YouTube video back by N seconds.
//
//  YouTube exposes no singleton for "the active player", so we stash a weak
//  reference to the YTPlayerViewController each time a video activates
//  (mirroring where iSponsorBlock does its per-video setup), and fall back to
//  walking the window's view-controller hierarchy if the stash is empty.
//
//  Seek primitive (from YTPlayerViewController, via PoomSmart/YouTubeHeader):
//      - (CGFloat)currentVideoMediaTime;   // current position, seconds
//      - (void)seekToTime:(CGFloat)time;   // absolute seconds (>= 17.30.1)
//      - (void)scrubToTime:(CGFloat)time;  // older YouTube
//

#import <UIKit/UIKit.h>
#import <objc/message.h>
#import "SAFPrefs.h"

@interface YTPlayerViewController : UIViewController
- (CGFloat)currentVideoMediaTime;
- (CGFloat)currentVideoTotalMediaTime;
- (void)seekToTime:(CGFloat)time;
- (void)scrubToTime:(CGFloat)time;
- (void)playbackController:(id)controller didActivateVideo:(id)video withPlaybackData:(id)data;
@end

// Weak so we never message a deallocated controller.
static __weak id gActivePVC = nil;

static UIViewController *SAFFindPlayer(UIViewController *vc, Class pvcCls) {
    if (!vc) return nil;
    if ([vc isKindOfClass:pvcCls]) return vc;
    for (UIViewController *child in vc.childViewControllers) {
        UIViewController *r = SAFFindPlayer(child, pvcCls);
        if (r) return r;
    }
    return SAFFindPlayer(vc.presentedViewController, pvcCls);
}

static id SAFActivePlayer(void) {
    id pvc = gActivePVC;          // __weak load -> retained/autoreleased, safe to use
    if (pvc) return pvc;
    Class pvcCls = objc_getClass("YTPlayerViewController");
    if (!pvcCls) return nil;
    UIWindow *key = nil;
    for (UIWindow *w in UIApplication.sharedApplication.windows)
        if (w.isKeyWindow) { key = w; break; }
    if (!key) key = UIApplication.sharedApplication.windows.firstObject;
    return SAFFindPlayer(key.rootViewController, pvcCls);
}

void SAFRewindActiveVideoBySeconds(double seconds) {
    if (seconds <= 0) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        id pvc = SAFActivePlayer();
        if (!pvc || ![pvc respondsToSelector:@selector(currentVideoMediaTime)]) return;

        CGFloat now = ((CGFloat (*)(id, SEL))objc_msgSend)(pvc, @selector(currentVideoMediaTime));
        CGFloat target = now - (CGFloat)seconds;
        if (target < 0) target = 0;

        SEL seekSel = [pvc respondsToSelector:@selector(seekToTime:)]
                        ? @selector(seekToTime:)
                        : @selector(scrubToTime:);
        if (![pvc respondsToSelector:seekSel]) return;
        ((void (*)(id, SEL, CGFloat))objc_msgSend)(pvc, seekSel, target);
    });
}

#pragma mark - Capture the active player

%hook YTPlayerViewController
- (void)playbackController:(id)controller didActivateVideo:(id)video withPlaybackData:(id)data {
    %orig;
    gActivePVC = self;
}
%end
