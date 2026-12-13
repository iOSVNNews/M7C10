//
//  M7CStyle.h
//  M7C10
//
//  M7C10's look: ink, paper, serif headings and Open Sans body text.
//  m7c_style_install() runs once, before the first screen.
//
//  GPL-3.0-or-later.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, M7CColor) {
    M7CColorCanvas,        // page background        #0F171A
    M7CColorSurface,       // cards, cells, bars      #1A292A
    M7CColorRaised,        // pressed / inset fill    #1D2C40
    M7CColorBorder,        // 1 px lines              #405755
    M7CColorText,          // primary text            #F7F2E7
    M7CColorTextMuted,     // secondary text          #B5C8C2
    M7CColorTextSubtle,    // tertiary text           #99ADA7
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
