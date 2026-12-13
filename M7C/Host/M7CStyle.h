//
//  M7CStyle.h
//  M7C10
//
//  M7C10's look: Ink and mint colors and the Open Sans font, everywhere.
//  m7c_style_install() runs once, before the first screen.
//
//  GPL-3.0-or-later.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, M7CColor) {
    M7CColorCanvas,        // page background        #0B101D
    M7CColorSurface,       // cards, cells, bars      #131D2E
    M7CColorRaised,        // pressed / inset fill    #1D2C40
    M7CColorBorder,        // 1 px lines              #283850
    M7CColorText,          // primary text            #EDF4FF
    M7CColorTextMuted,     // secondary text          #A2B3C8
    M7CColorTextSubtle,    // tertiary text           #8294AC
    M7CColorAccent,        // links, buttons          #52DEC6
    M7CColorSuccess,       //                         #72DBAD
    M7CColorWarning,       //                         #FFB26C
    M7CColorDanger,        //                         #FF777D
};

UIColor *m7c_color(M7CColor which);

// Open Sans at `size` and `weight` (Light, Regular, SemiBold, Bold, ExtraBold).
UIFont *m7c_font(CGFloat size, UIFontWeight weight);

// Colors, fonts and bar appearances for the whole app.
void m7c_style_install(void);

NS_ASSUME_NONNULL_END
