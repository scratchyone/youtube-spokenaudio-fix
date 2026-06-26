//
//  SAFSettings.xm — adds a native "SpokenAudioFix" section to YouTube's own
//  in-app Settings, with:
//    • a switch: "Rewind after navigation prompt" (off by default)
//    • a row: "Rewind amount" -> pushes a UISlider screen (0–20s) with a live
//      readout, into YouTube's settings navigation stack.
//
//  Private YouTube classes are reached at runtime and messaged through minimal
//  forward declarations below; if a class/selector is missing on a given
//  YouTube build, %hook simply doesn't apply (no crash) and the section is
//  skipped.
//

#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <math.h>
#import "SAFPrefs.h"

#if defined(SAF_DEBUG) && SAF_DEBUG
  #define SAFLOG(fmt, ...) NSLog(@"SAFIX " fmt, ##__VA_ARGS__)
#else
  #define SAFLOG(fmt, ...) do {} while (0)
#endif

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

@interface YTAppSettingsPresentationData : NSObject
+ (NSArray *)settingsCategoryOrder;
@end

// Modern "grouped settings" layout: the category order comes from here instead
// of +settingsCategoryOrder. Each group has a localized `title` and a `type`.
@interface YTSettingsGroupData : NSObject
@property (nonatomic, readonly, assign) NSUInteger type;
@property (nonatomic, readonly, strong) NSString *title;
- (NSArray<NSNumber *> *)orderedCategories;
@end

@interface YTSettingsSectionItemManager : NSObject
- (void)updateSectionForCategory:(NSUInteger)category withEntry:(id)entry;
@end

// YTIIcon is a protobuf whose only real field is an integer iconType (a catalog
// icon) — it has no custom-image slot. But the settings cell renders a section
// icon by simply sending -iconImageWithColor: to whatever object is passed as
// `icon:` (declared `id`, no type check). So we subclass YTIIcon and override
// that selector to return our own image — see SAFSettingsIcon below.
@interface YTIIcon : NSObject
@property (nonatomic, assign) NSInteger iconType;
- (UIImage *)iconImageWithColor:(UIColor *)color;
- (UIImage *)iconImageWithSelected:(BOOL)selected;
- (UIImage *)iconImageWithPageStyle:(NSInteger)style;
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

#pragma mark - Custom section icon

// Our settings-row icon. Self-contained (a template SF Symbol rendered at
// runtime) so it needs no bundled asset and works whether installed as a .deb
// or sideloaded into the .ipa. YouTube's cell tints the icon with the theme
// color, so we honor that to match the rest of the list (light/dark aware).
static UIImage *SAFIconImage(UIColor *color) {
    UIImage *img = nil;
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *cfg =
            [UIImageSymbolConfiguration configurationWithPointSize:22 weight:UIImageSymbolWeightRegular];
        img = [UIImage systemImageNamed:@"speaker.wave.2.fill" withConfiguration:cfg];
    }
    if (img && color && [img respondsToSelector:@selector(imageWithTintColor:renderingMode:)])
        img = [img imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal];
    return img;
}

// A YTIIcon subclass that renders our custom image instead of a catalog icon.
// Registered at load only if YTIIcon exists; otherwise we fall back to no icon.
%subclass SAFSettingsIcon : YTIIcon
%new
- (UIImage *)iconImageWithColor:(UIColor *)color { return SAFIconImage(color); }
%new
- (UIImage *)iconImageWithSelected:(BOOL)selected { return SAFIconImage(nil); }
%new
- (UIImage *)iconImageWithPageStyle:(NSInteger)style { return SAFIconImage(nil); }
%end

static id SAFMakeIcon(void) {
    Class cls = objc_getClass("SAFSettingsIcon");
    return cls ? [cls new] : nil;
}

#pragma mark - Build the section

static void SAFBuildSection(id manager, __unused id entry) {
    Class itemCls = objc_getClass("YTSettingsSectionItem");
    if (!itemCls) { SAFLOG(@"SAFBuildSection: YTSettingsSectionItem class missing"); return; }
    YTSettingsViewController *svc = [manager valueForKey:@"_settingsViewControllerDelegate"];
    if (!svc) { SAFLOG(@"SAFBuildSection: _settingsViewControllerDelegate nil"); return; }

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

    id icon = SAFMakeIcon();
    SEL iconSel = @selector(setSectionItems:forCategory:title:icon:titleDescription:headerHidden:);
    if (icon && [svc respondsToSelector:iconSel])
        [svc setSectionItems:items forCategory:SAFSection title:@"SpokenAudioFix" icon:icon titleDescription:nil headerHidden:NO];
    else
        [svc setSectionItems:items forCategory:SAFSection title:@"SpokenAudioFix" titleDescription:nil headerHidden:NO];
}

#pragma mark - Hooks

// Insert our category id into an order array (after "General" / id 1 if present).
static NSArray *SAFInsertCategory(NSArray *order) {
    if (![order isKindOfClass:[NSArray class]]) return order;
    if ([order containsObject:@(SAFSection)]) return order;   // already inserted
    NSMutableArray *m = [order mutableCopy];
    NSUInteger i = [m indexOfObject:@(1)];
    if (i != NSNotFound) [m insertObject:@(SAFSection) atIndex:i + 1];
    else [m addObject:@(SAFSection)];
    return m;
}

// Append our category id to the end of an order array (used for grouped layout,
// where we land inside a specific group rather than after General).
static NSArray *SAFAppendCategory(NSArray *order) {
    if (![order isKindOfClass:[NSArray class]]) return order;
    if ([order containsObject:@(SAFSection)]) return order;   // already inserted
    NSMutableArray *m = [order mutableCopy];
    [m addObject:@(SAFSection)];
    return m;
}

// YouTube's own localized title for the "Video and audio preferences" group.
// We match the live group against this so placement is locale-independent.
static NSString *SAFVideoAudioGroupTitle(void) {
    static NSString *title = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        title = [[NSBundle mainBundle]
            localizedStringForKey:@"settings.youtube.settings.group.video_and_audio_preferences"
                            value:@""
                            table:@"Localizable"];
    });
    return title.length ? title : nil;
}

// Classic settings layout: + [YTAppSettingsPresentationData settingsCategoryOrder]
%hook YTAppSettingsPresentationData
+ (NSArray *)settingsCategoryOrder {
    NSArray *order = SAFInsertCategory(%orig);
    SAFLOG(@"settingsCategoryOrder (classic) -> %@", order);
    return order;
}
%end

// Modern grouped-settings layout: - [YTSettingsGroupData orderedCategories]
// (newer YouTube builds no longer call settingsCategoryOrder). Place our row
// inside the "Video and audio preferences" group, matched by its localized
// title so it works regardless of device language.
%hook YTSettingsGroupData
- (NSArray<NSNumber *> *)orderedCategories {
    NSArray *cats = %orig;
    NSString *target = SAFVideoAudioGroupTitle();
    if (target && [self.title isEqualToString:target]) {
        NSArray *out = SAFAppendCategory(cats);
        SAFLOG(@"orderedCategories: injected into '%@' group -> %@", self.title, out);
        return out;
    }
    return cats;
}
%end

// - [YTSettingsSectionItemManager updateSectionForCategory:withEntry:]
%hook YTSettingsSectionItemManager
- (void)updateSectionForCategory:(NSUInteger)category withEntry:(id)entry {
    if (category == (NSUInteger)SAFSection) {
        SAFLOG(@"updateSectionForCategory: building SpokenAudioFix section");
        SAFBuildSection(self, entry);
        return;
    }
    %orig;
}
%end

#pragma mark - Init

%ctor {
    @autoreleasepool {
        SAFRegisterDefaults();
    }
}
