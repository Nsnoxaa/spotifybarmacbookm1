// Experimental system-wide Touch Bar mode using Apple's *undocumented* APIs.
// Feature checks fail closed; user can always uncheck it in SpotifyBar.
// This is NOT a Gatekeeper bypass and it makes no security-setting changes.
#import "PersistentTouchBar.h"
#import <dlfcn.h>

// Private selector declarations; may disappear or change in newer macOS releases.
@interface NSTouchBar (SpotifyBarPrivateSystemModal)
+ (void)presentSystemModalTouchBar:(NSTouchBar *)bar systemTrayItemIdentifier:(NSString *)identifier;
+ (void)minimizeSystemModalTouchBar:(NSTouchBar *)bar;
+ (void)presentSystemModalFunctionBar:(NSTouchBar *)bar systemTrayItemIdentifier:(NSString *)identifier;
+ (void)minimizeSystemModalFunctionBar:(NSTouchBar *)bar;
@end

@interface NSTouchBarItem (SpotifyBarPrivateSystemTray)
+ (void)addSystemTrayItem:(NSTouchBarItem *)item;
+ (void)removeSystemTrayItem:(NSTouchBarItem *)item;
@end

typedef void (*SetTrayPresence)(NSString *, BOOL);
typedef void (*ShowModalCloseButton)(BOOL);

static NSString * const kSpotifyBarTrayID = @"local.spotifybar.alwayson.tray";
static void *sPrivateFramework = NULL;
static SetTrayPresence sSetTrayPresence = NULL;
static NSTouchBar *sPresentedBar = nil;
static NSCustomTouchBarItem *sTrayItem = nil;
static PersistentTouchBar *sController = nil;

@implementation PersistentTouchBar

+ (BOOL)startWithTouchBar:(NSTouchBar *)bar {
    [self stop];

    BOOL supportsModern = [NSTouchBar respondsToSelector:@selector(presentSystemModalTouchBar:systemTrayItemIdentifier:)];
    BOOL supportsLegacy = [NSTouchBar respondsToSelector:@selector(presentSystemModalFunctionBar:systemTrayItemIdentifier:)];
    if ((!supportsModern && !supportsLegacy) ||
        ![NSTouchBarItem respondsToSelector:@selector(addSystemTrayItem:)]) {
        return NO;
    }

    sPrivateFramework = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_LAZY | RTLD_LOCAL);
    if (!sPrivateFramework) return NO;
    sSetTrayPresence = (SetTrayPresence)dlsym(sPrivateFramework, "DFRElementSetControlStripPresenceForIdentifier");
    if (!sSetTrayPresence) {
        dlclose(sPrivateFramework);
        sPrivateFramework = NULL;
        return NO;
    }

    ShowModalCloseButton setClose = (ShowModalCloseButton)dlsym(sPrivateFramework, "DFRSystemModalShowsCloseBoxWhenFrontMost");
    if (setClose) setClose(YES); // Allow people to dismiss our bar manually.

    sController = [PersistentTouchBar new];
    sPresentedBar = bar;
    sTrayItem = [[NSCustomTouchBarItem alloc] initWithIdentifier:kSpotifyBarTrayID];
    NSButton *button = [NSButton buttonWithTitle:@"♫" target:sController action:@selector(showAgain:)];
    button.toolTip = @"Show SpotifyBar";
    sTrayItem.view = button;
    [NSTouchBarItem addSystemTrayItem:sTrayItem];
    sSetTrayPresence(kSpotifyBarTrayID, YES);
    [sController showAgain:nil];
    return YES;
}

- (void)showAgain:(id)sender {
    if (!sPresentedBar) return;
    if ([NSTouchBar respondsToSelector:@selector(presentSystemModalTouchBar:systemTrayItemIdentifier:)]) {
        [NSTouchBar presentSystemModalTouchBar:sPresentedBar systemTrayItemIdentifier:kSpotifyBarTrayID];
    } else if ([NSTouchBar respondsToSelector:@selector(presentSystemModalFunctionBar:systemTrayItemIdentifier:)]) {
        [NSTouchBar presentSystemModalFunctionBar:sPresentedBar systemTrayItemIdentifier:kSpotifyBarTrayID];
    }
}

+ (void)stop {
    if (sPresentedBar) {
        if ([NSTouchBar respondsToSelector:@selector(minimizeSystemModalTouchBar:)]) {
            [NSTouchBar minimizeSystemModalTouchBar:sPresentedBar];
        } else if ([NSTouchBar respondsToSelector:@selector(minimizeSystemModalFunctionBar:)]) {
            [NSTouchBar minimizeSystemModalFunctionBar:sPresentedBar];
        }
    }
    if (sSetTrayPresence) sSetTrayPresence(kSpotifyBarTrayID, NO);
    if (sTrayItem && [NSTouchBarItem respondsToSelector:@selector(removeSystemTrayItem:)]) {
        [NSTouchBarItem removeSystemTrayItem:sTrayItem];
    }
    sTrayItem = nil;
    sPresentedBar = nil;
    sController = nil;
    sSetTrayPresence = NULL;
    if (sPrivateFramework) {
        dlclose(sPrivateFramework);
        sPrivateFramework = NULL;
    }
}

@end
