// SpotifyBar v0.3 — experimental private Touch Bar adapter.
// No third-party library. Builds from local source in Xcode.
#import <Cocoa/Cocoa.h>

@interface PersistentTouchBar : NSObject
+ (BOOL)startWithTouchBar:(NSTouchBar *)touchBar NS_SWIFT_NAME(start(with:));
+ (void)stop;
@end
