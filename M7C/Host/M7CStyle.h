//
//  M7CStyle.h
//  M7C10
//
//  M7C10's look: iOSVN charcoal and orange, Open Sans for everything.
//  m7c_style_install() runs once, before the first screen.
//
//  GPL-3.0-or-later.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, M7CColor) {
    M7CColorCanvas,        // page background        #111113
    M7CColorSurface,       // cards, cells, bars      #1B1B1F
    M7CColorRaised,        // pressed / inset fill    #26262C
    M7CColorBorder,        // 1 px lines              #34343C
    M7CColorText,          // primary text            #F5F5F7
    M7CColorTextMuted,     // secondary text          #A8A8B3
    M7CColorTextSubtle,    // tertiary text           #7C7C88
    M7CColorAccent,        // links, buttons          #FF6A13
    M7CColorSuccess,       //                         #30D158
    M7CColorWarning,       //                         #FFB340
    M7CColorDanger,        //                         #FF453A
};

UIColor *m7c_color(M7CColor which);

// Open Sans at `size` and `weight` (Light, Regular, SemiBold, Bold, ExtraBold).
UIFont *m7c_font(CGFloat size, UIFontWeight weight);

// Colors, fonts and bar appearances for the whole app.
void m7c_style_install(void);

NS_ASSUME_NONNULL_END
