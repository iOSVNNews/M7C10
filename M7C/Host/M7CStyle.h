//
//  M7CStyle.h
//  M7C10
//
//  M7C10's look: GitHub-dark colors and the Open Sans font, everywhere.
//  m7c_style_install() runs once, before the first screen.
//
//  GPL-3.0-or-later.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, M7CColor) {
    M7CColorCanvas,        // page background        #0D1117
    M7CColorSurface,       // cards, cells, bars      #161B22
    M7CColorRaised,        // pressed / inset fill    #21262D
    M7CColorBorder,        // 1 px lines              #30363D
    M7CColorText,          // primary text            #E6EDF3
    M7CColorTextMuted,     // secondary text          #8B949E
    M7CColorTextSubtle,    // tertiary text           #6E7681
    M7CColorAccent,        // links, buttons          #2F81F7
    M7CColorSuccess,       //                         #3FB950
    M7CColorWarning,       //                         #D29922
    M7CColorDanger,        //                         #F85149
};

UIColor *m7c_color(M7CColor which);

// Open Sans at `size` and `weight` (Light, Regular, SemiBold, Bold, ExtraBold).
UIFont *m7c_font(CGFloat size, UIFontWeight weight);

// Colors, fonts and bar appearances for the whole app.
void m7c_style_install(void);

NS_ASSUME_NONNULL_END
