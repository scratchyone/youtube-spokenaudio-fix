//
//  SAFSettings.m — adds a native "SpokenAudioFix" section to YouTube's own
//  in-app Settings, with:
//    • a switch: "Rewind after navigation prompt" (off by default)
//    • a row: "Rewind amount" -> pushes a UISlider screen (0–20s) with a live
//      readout, into YouTube's settings navigation stack.
//
//  Same no-Theos style as the rest of the tweak: manual runtime swizzling and
//  objc_getClass(), so there is no Substrate/ElleKit or YouTubeHeader build
//  dependency. Private YouTube classes are reached at runtime and messaged
//  through minimal forward declarations below; if a class/selector is missing
//  on a given YouTube build, the section is simply skipped (no crash).
//

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>
#import "SAFPrefs.h"

// An arbitrary settings category id that won't collide with YouTube's own.
static const NSInteger SAFSection = 7421;

#pragma mark - Minimal forward declarations of the private YouTube API we call

@interface YTSettingsSectionItem : NSObject
+ (instancetype)switchItemWithTitle:(NSString *)title
                   titleDescription:(NSString *)titleDescription
            accessibilityIdentifier:(NSString *)accessibilityIdentifier
                           switchOn:(BOOL)switchOn
                        switchBlock:(BOOL (^)(id cell, BOOL enabled))switchBlock
                      settingItemId:(int)settingItemId;
+ (instancetype)itemWithTitle:(NSString *)title
      accessibilityIdentifier:(NSString *)accessibilityIdentifier
              detailTextBlock:(NSString *(^)(void))detailTextBlock
                  selectBlock:(BOOL (^)(id cell, NSUInteger index))selectBlock;
@end

@interface YTSettingsViewController : UIViewController
- (void)setSectionItems:(NSMutableArray *)sectionItems forCategory:(NSInteger)category
                  title:(NSString *)title titleDescription:(NSString *)titleDescription
           headerHidden:(BOOL)headerHidden;
- (void)setSectionItems:(NSMutableArray *)sectionItems forCategory:(NSInteger)category
                  title:(NSString *)title icon:(id)icon titleDescription:(NSString *)titleDescription
           headerHidden:(BOOL)headerHidden;
- (void)pushViewController:(UIViewController *)viewController;
- (void)reloadData;
@end

#pragma mark - The slider screen (lives inside YouTube's settings nav stack)

@interface SAFSliderViewController : UIViewController
@property (nonatomic, copy) void (^onChange)(void);
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic, strong) UILabel *readout;
@end

@implementation SAFSliderViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Rewind amount";
    if (@available(iOS 13.0, *)) self.view.backgroundColor = [UIColor systemBackgroundColor];
    else self.view.backgroundColor = [UIColor whiteColor];

    UILabel *caption = [UILabel new];
    caption.text = @"Rewind on resume";
    caption.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    caption.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *readout = [UILabel new];
    readout.font = [UIFont monospacedDigitSystemFontOfSize:34 weight:UIFontWeightSemibold];
    readout.textAlignment = NSTextAlignmentCenter;
    readout.translatesAutoresizingMaskIntoConstraints = NO;
    self.readout = readout;

    UISlider *slider = [UISlider new];
    slider.minimumValue = (float)kSAFRewindMin;
    slider.maximumValue = (float)kSAFRewindMax;
    slider.continuous = YES;
    slider.value = (float)SAFRewindSeconds();
    slider.translatesAutoresizingMaskIntoConstraints = NO;
    [slider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
    self.slider = slider;

    UILabel *hint = [UILabel new];
    hint.text = @"How far to skip back when YouTube resumes after a Maps prompt. Set to 0 to disable rewind.";
    hint.numberOfLines = 0;
    hint.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    if (@available(iOS 13.0, *)) hint.textColor = [UIColor secondaryLabelColor];
    hint.translatesAutoresizingMaskIntoConstraints = NO;

    [self.view addSubview:caption];
    [self.view addSubview:readout];
    [self.view addSubview:slider];
    [self.view addSubview:hint];

    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [caption.topAnchor constraintEqualToAnchor:g.topAnchor constant:28],
        [caption.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:20],
        [caption.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-20],

        [readout.topAnchor constraintEqualToAnchor:caption.bottomAnchor constant:24],
        [readout.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:20],
        [readout.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-20],

        [slider.topAnchor constraintEqualToAnchor:readout.bottomAnchor constant:24],
        [slider.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:20],
        [slider.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-20],

        [hint.topAnchor constraintEqualToAnchor:slider.bottomAnchor constant:20],
        [hint.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:20],
        [hint.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-20],
    ]];

    [self refreshReadout];
}

- (void)refreshReadout {
    double v = self.slider.value;
    if (v < 0.25) self.readout.text = @"Off";
    else self.readout.text = [NSString stringWithFormat:@"%.1f seconds", v];
}

- (void)sliderChanged:(UISlider *)slider {
    // snap to 0.5s steps for tidy values
    double snapped = round(slider.value / 0.5) * 0.5;
    if (snapped < kSAFRewindMin) snapped = kSAFRewindMin;
    if (snapped > kSAFRewindMax) snapped = kSAFRewindMax;
    slider.value = (float)snapped;
    [self refreshReadout];
    SAFSetRewindSeconds(snapped);
    if (self.onChange) self.onChange();
}
@end

#pragma mark - Build the section

static void SAFBuildSection(id manager, __unused id entry) {
    Class itemCls = objc_getClass("YTSettingsSectionItem");
    if (!itemCls) return;
    YTSettingsViewController *svc = [manager valueForKey:@"_settingsViewControllerDelegate"];
    if (!svc) return;

    NSMutableArray *items = [NSMutableArray array];

    YTSettingsSectionItem *toggle =
        [itemCls switchItemWithTitle:@"Rewind after navigation prompt"
                    titleDescription:@"When Apple Maps interrupts playback, skip back a few seconds on resume so you catch what you missed."
             accessibilityIdentifier:nil
                            switchOn:SAFRewindEnabled()
                         switchBlock:^BOOL(__unused id cell, BOOL enabled) {
                             SAFSetRewindEnabled(enabled);
                             return YES;
                         }
                       settingItemId:0];
    if (toggle) [items addObject:toggle];

    __weak YTSettingsViewController *weakSvc = svc;
    YTSettingsSectionItem *amount =
        [itemCls itemWithTitle:@"Rewind amount"
       accessibilityIdentifier:nil
               detailTextBlock:^NSString *{
                   double v = SAFRewindSeconds();
                   return v < 0.25 ? @"Off" : [NSString stringWithFormat:@"%.1f s", v];
               }
                   selectBlock:^BOOL(__unused id cell, __unused NSUInteger index) {
                       SAFSliderViewController *vc = [SAFSliderViewController new];
                       vc.onChange = ^{ [weakSvc reloadData]; };
                       [weakSvc pushViewController:vc];
                       return YES;
                   }];
    if (amount) [items addObject:amount];

    SEL iconSel = @selector(setSectionItems:forCategory:title:icon:titleDescription:headerHidden:);
    if ([svc respondsToSelector:iconSel])
        [svc setSectionItems:items forCategory:SAFSection title:@"SpokenAudioFix" icon:nil titleDescription:nil headerHidden:NO];
    else
        [svc setSectionItems:items forCategory:SAFSection title:@"SpokenAudioFix" titleDescription:nil headerHidden:NO];
}

#pragma mark - Swizzles

// + [YTAppSettingsPresentationData settingsCategoryOrder]  -> insert our id
static NSArray *(*orig_categoryOrder)(id, SEL);
static NSArray *repl_categoryOrder(id self, SEL _cmd) {
    NSArray *order = orig_categoryOrder(self, _cmd);
    if (![order isKindOfClass:[NSArray class]]) return order;
    NSMutableArray *m = [order mutableCopy];
    NSUInteger i = [m indexOfObject:@(1)];
    if (i != NSNotFound) [m insertObject:@(SAFSection) atIndex:i + 1];
    else [m addObject:@(SAFSection)];
    return m;
}

// - [YTSettingsSectionItemManager updateSectionForCategory:withEntry:]
static void (*orig_updateSection)(id, SEL, NSUInteger, id);
static void repl_updateSection(id self, SEL _cmd, NSUInteger category, id entry) {
    if (category == (NSUInteger)SAFSection) { SAFBuildSection(self, entry); return; }
    orig_updateSection(self, _cmd, category, entry);
}

__attribute__((constructor))
static void SAFSettingsInit(void) {
    @autoreleasepool {
        SAFRegisterDefaults();

        Class presCls = objc_getClass("YTAppSettingsPresentationData");
        Method cm = presCls ? class_getClassMethod(presCls, @selector(settingsCategoryOrder)) : NULL;
        if (cm) {
            orig_categoryOrder = (NSArray *(*)(id, SEL))method_getImplementation(cm);
            method_setImplementation(cm, (IMP)repl_categoryOrder);
        }

        Class mgrCls = objc_getClass("YTSettingsSectionItemManager");
        Method im = mgrCls ? class_getInstanceMethod(mgrCls, @selector(updateSectionForCategory:withEntry:)) : NULL;
        if (im) {
            orig_updateSection = (void (*)(id, SEL, NSUInteger, id))method_getImplementation(im);
            method_setImplementation(im, (IMP)repl_updateSection);
        }
    }
}
