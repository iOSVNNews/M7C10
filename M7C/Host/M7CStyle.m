//
//  M7CStyle.m
//  M7C10
//
//  iOSVN palette (charcoal + orange) and Open Sans, applied app-wide:
//  - the semantic UIKit colors (backgrounds, labels, separators) answer with
//    the palette, so every screen follows without being rewritten;
//  - text set on labels, fields and text views in the system font is shown
//    in Open Sans at the same size and weight (monospaced text stays as is);
//  - navigation and tab bars are flat with a 1 px line.
//
//  GPL-3.0-or-later.
//

#import "M7CStyle.h"
#import <objc/runtime.h>

static UIColor *m7c_rgb(uint32_t rgb)
{
    return [UIColor colorWithRed:((rgb >> 16) & 0xff) / 255.0 green:((rgb >> 8) & 0xff) / 255.0
                            blue:(rgb & 0xff) / 255.0 alpha:1];
}

UIColor *m7c_color(M7CColor which)
{
    switch (which) {
        case M7CColorCanvas:     return m7c_rgb(0x111113);
        case M7CColorSurface:    return m7c_rgb(0x1B1B1F);
        case M7CColorRaised:     return m7c_rgb(0x26262C);
        case M7CColorBorder:     return m7c_rgb(0x34343C);
        case M7CColorText:       return m7c_rgb(0xF5F5F7);
        case M7CColorTextMuted:  return m7c_rgb(0xA8A8B3);
        case M7CColorTextSubtle: return m7c_rgb(0x7C7C88);
        case M7CColorAccent:     return m7c_rgb(0xFF6A13);
        case M7CColorSuccess:    return m7c_rgb(0x30D158);
        case M7CColorWarning:    return m7c_rgb(0xFFB340);
        case M7CColorDanger:     return m7c_rgb(0xFF453A);
    }
    return m7c_rgb(0x111113);
}

#pragma mark - Font

static NSString *m7c_font_name(UIFontWeight weight)
{
    if (weight >= UIFontWeightHeavy) return @"OpenSans-ExtraBold";
    if (weight >= UIFontWeightBold) return @"OpenSans-Bold";
    if (weight >= UIFontWeightMedium) return @"OpenSans-SemiBold";
    if (weight <= UIFontWeightLight) return @"OpenSans-Light";
    return @"OpenSans-Regular";
}

UIFont *m7c_font(CGFloat size, UIFontWeight weight)
{
    return [UIFont fontWithName:m7c_font_name(weight) size:size] ?: [UIFont systemFontOfSize:size weight:weight];
}

// Open Sans is a little larger than the system font at the same point size;
// this keeps layouts made for the system font tidy.
static const CGFloat M7CFontScale = 0.95;

// The Open Sans counterpart of a system font, or nil to keep `font`.
static UIFont *m7c_open_sans_for(UIFont *font)
{
    if (!font || ![font.familyName hasPrefix:@"."]) return nil;   // system fonts only
    UIFontDescriptor *descriptor = font.fontDescriptor;
    UIFontDescriptorSymbolicTraits traits = descriptor.symbolicTraits;
    if (traits & UIFontDescriptorTraitMonoSpace) return nil;        // hex, code, paths
    if ([font.fontName rangeOfString:@"Mono" options:NSCaseInsensitiveSearch].location != NSNotFound) return nil;
    NSDictionary *traitValues = [descriptor objectForKey:UIFontDescriptorTraitsAttribute];
    NSNumber *weightValue = [traitValues isKindOfClass:NSDictionary.class] ? traitValues[UIFontWeightTrait] : nil;
    UIFontWeight weight = weightValue ? (UIFontWeight)weightValue.doubleValue
                                      : ((traits & UIFontDescriptorTraitBold) ? UIFontWeightBold : UIFontWeightRegular);
    UIFont *open = [UIFont fontWithName:m7c_font_name(weight) size:font.pointSize * M7CFontScale];
    if (!open) return nil;
    if (traits & UIFontDescriptorTraitItalic) {
        UIFontDescriptor *italic = [open.fontDescriptor fontDescriptorWithSymbolicTraits:UIFontDescriptorTraitItalic];
        if (italic) open = [UIFont fontWithDescriptor:italic size:open.pointSize];
    }
    // Text styles keep following the Dynamic Type size.
    NSString *style = [descriptor objectForKey:UIFontDescriptorTextStyleAttribute];
    if (style.length) {
        UIFontMetrics *metrics = [UIFontMetrics metricsForTextStyle:style];
        UIFont *base = [UIFont preferredFontForTextStyle:style
                           compatibleWithTraitCollection:[UITraitCollection traitCollectionWithPreferredContentSizeCategory:UIContentSizeCategoryLarge]];
        CGFloat ratio = base.pointSize > 0 ? font.pointSize / base.pointSize : 1;
        UIFont *unscaled = [open fontWithSize:open.pointSize / MAX(ratio, 0.01)];
        open = [metrics scaledFontForFont:unscaled];
    }
    return open;
}

@implementation UILabel (M7CStyle)
- (void)m7c_setFont:(UIFont *)font
{
    [self m7c_setFont:m7c_open_sans_for(font) ?: font];
}
@end

@implementation UITextField (M7CStyle)
- (void)m7c_setFont:(UIFont *)font
{
    [self m7c_setFont:m7c_open_sans_for(font) ?: font];
}
@end

@implementation UITextView (M7CStyle)
- (void)m7c_setFont:(UIFont *)font
{
    [self m7c_setFont:m7c_open_sans_for(font) ?: font];
}
@end

static void m7c_swizzle_instance(Class cls, SEL original, SEL replacement)
{
    Method a = class_getInstanceMethod(cls, original);
    Method b = class_getInstanceMethod(cls, replacement);
    if (!a || !b) return;
    if (class_addMethod(cls, original, method_getImplementation(b), method_getTypeEncoding(b)))
        class_replaceMethod(cls, replacement, method_getImplementation(a), method_getTypeEncoding(a));
    else
        method_exchangeImplementations(a, b);
}

#pragma mark - Colors

// Each semantic color: the palette in dark mode, the system color otherwise.
#define M7C_SEMANTIC(getter, darkColor) \
    + (UIColor *)m7c_##getter \
    { \
        UIColor *system = [self m7c_##getter]; \
        UIColor *dark = (darkColor); \
        return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) { \
            return traits.userInterfaceStyle == UIUserInterfaceStyleDark ? dark : [system resolvedColorWithTraitCollection:traits]; \
        }]; \
    }

@implementation UIColor (M7CStyle)
M7C_SEMANTIC(systemBackgroundColor, m7c_color(M7CColorCanvas))
M7C_SEMANTIC(secondarySystemBackgroundColor, m7c_color(M7CColorSurface))
M7C_SEMANTIC(tertiarySystemBackgroundColor, m7c_color(M7CColorRaised))
M7C_SEMANTIC(systemGroupedBackgroundColor, m7c_color(M7CColorCanvas))
M7C_SEMANTIC(secondarySystemGroupedBackgroundColor, m7c_color(M7CColorSurface))
M7C_SEMANTIC(tertiarySystemGroupedBackgroundColor, m7c_color(M7CColorRaised))
M7C_SEMANTIC(labelColor, m7c_color(M7CColorText))
M7C_SEMANTIC(secondaryLabelColor, m7c_color(M7CColorTextMuted))
M7C_SEMANTIC(tertiaryLabelColor, m7c_color(M7CColorTextSubtle))
M7C_SEMANTIC(separatorColor, m7c_color(M7CColorBorder))
M7C_SEMANTIC(opaqueSeparatorColor, m7c_color(M7CColorBorder))
M7C_SEMANTIC(systemBlueColor, m7c_color(M7CColorAccent))
M7C_SEMANTIC(linkColor, m7c_color(M7CColorAccent))
M7C_SEMANTIC(systemGreenColor, m7c_color(M7CColorSuccess))
M7C_SEMANTIC(systemOrangeColor, m7c_color(M7CColorWarning))
M7C_SEMANTIC(systemRedColor, m7c_color(M7CColorDanger))
@end

static void m7c_swizzle_class(Class cls, SEL original, SEL replacement)
{
    Method a = class_getClassMethod(cls, original);
    Method b = class_getClassMethod(cls, replacement);
    if (a && b) method_exchangeImplementations(a, b);
}

#pragma mark - Install

// Titles in heavy Open Sans, like the iOSVN masthead.
static UIFont *m7c_title_font(CGFloat size, UIFontWeight weight)
{
    return m7c_font(size, weight);
}

static void m7c_style_bars(void)
{
    UIColor *bar = m7c_rgb(0x151518);
    UIColor *line = m7c_color(M7CColorBorder);

    UINavigationBarAppearance *nav = [UINavigationBarAppearance new];
    [nav configureWithOpaqueBackground];
    nav.backgroundColor = bar;
    nav.shadowColor = line;
    nav.titleTextAttributes = @{NSFontAttributeName: m7c_title_font(17, UIFontWeightBold),
                                NSForegroundColorAttributeName: m7c_color(M7CColorText)};
    nav.largeTitleTextAttributes = @{NSFontAttributeName: m7c_title_font(30, UIFontWeightHeavy),
                                     NSForegroundColorAttributeName: m7c_color(M7CColorText)};
    UIBarButtonItemAppearance *buttons = [UIBarButtonItemAppearance new];
    buttons.normal.titleTextAttributes = @{NSFontAttributeName: m7c_font(16, UIFontWeightRegular)};
    nav.buttonAppearance = buttons;
    UINavigationBar *navProxy = [UINavigationBar appearance];
    navProxy.standardAppearance = nav;
    navProxy.compactAppearance = nav;
    navProxy.scrollEdgeAppearance = nav;
    navProxy.compactScrollEdgeAppearance = nav;

    UITabBarAppearance *tab = [UITabBarAppearance new];
    [tab configureWithOpaqueBackground];
    tab.backgroundColor = bar;
    tab.shadowColor = line;
    for (UITabBarItemAppearance *item in @[tab.stackedLayoutAppearance, tab.inlineLayoutAppearance, tab.compactInlineLayoutAppearance]) {
        item.normal.titleTextAttributes = @{NSFontAttributeName: m7c_font(10, UIFontWeightSemibold),
                                            NSForegroundColorAttributeName: m7c_color(M7CColorTextMuted)};
        item.normal.iconColor = m7c_color(M7CColorTextMuted);
        item.selected.titleTextAttributes = @{NSFontAttributeName: m7c_font(10, UIFontWeightSemibold),
                                              NSForegroundColorAttributeName: m7c_color(M7CColorAccent)};
        item.selected.iconColor = m7c_color(M7CColorAccent);
    }
    UITabBar *tabProxy = [UITabBar appearance];
    tabProxy.standardAppearance = tab;
    tabProxy.scrollEdgeAppearance = tab;

    UIToolbarAppearance *toolbar = [UIToolbarAppearance new];
    [toolbar configureWithOpaqueBackground];
    toolbar.backgroundColor = bar;
    toolbar.shadowColor = line;
    [UIToolbar appearance].standardAppearance = toolbar;
    [UIToolbar appearance].scrollEdgeAppearance = toolbar;

    [UISwitch appearance].onTintColor = m7c_color(M7CColorSuccess);
    [UISegmentedControl appearance].selectedSegmentTintColor = m7c_color(M7CColorAccent);
    [[UISegmentedControl appearance] setTitleTextAttributes:@{NSFontAttributeName: m7c_font(13, UIFontWeightSemibold)}
                                                   forState:UIControlStateNormal];
    [[UISegmentedControl appearance] setTitleTextAttributes:@{NSFontAttributeName: m7c_font(13, UIFontWeightBold),
                                                              NSForegroundColorAttributeName: UIColor.whiteColor}
                                                   forState:UIControlStateSelected];
    [UIProgressView appearance].progressTintColor = m7c_color(M7CColorAccent);
    [UISlider appearance].minimumTrackTintColor = m7c_color(M7CColorAccent);
}

void m7c_style_install(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // Flat by default: no colored cards (Settings → Theme can turn them on).
        [NSUserDefaults.standardUserDefaults registerDefaults:@{@"WQColoredCardsOff": @YES}];

        SEL colors[] = {
            @selector(systemBackgroundColor), @selector(secondarySystemBackgroundColor), @selector(tertiarySystemBackgroundColor),
            @selector(systemGroupedBackgroundColor), @selector(secondarySystemGroupedBackgroundColor),
            @selector(tertiarySystemGroupedBackgroundColor), @selector(labelColor), @selector(secondaryLabelColor),
            @selector(tertiaryLabelColor), @selector(separatorColor), @selector(opaqueSeparatorColor),
            @selector(systemBlueColor), @selector(linkColor), @selector(systemGreenColor),
            @selector(systemOrangeColor), @selector(systemRedColor),
        };
        for (size_t i = 0; i < sizeof colors / sizeof colors[0]; i++) {
            SEL ours = NSSelectorFromString([@"m7c_" stringByAppendingString:NSStringFromSelector(colors[i])]);
            m7c_swizzle_class(UIColor.class, colors[i], ours);
        }
        m7c_swizzle_instance(UILabel.class, @selector(setFont:), @selector(m7c_setFont:));
        m7c_swizzle_instance(UITextField.class, @selector(setFont:), @selector(m7c_setFont:));
        m7c_swizzle_instance(UITextView.class, @selector(setFont:), @selector(m7c_setFont:));
        m7c_style_bars();
    });
}
