#import <Foundation/Foundation.h>
#import "Native.h"

// Strictly read-only. Never call a setter or register a background item.
int main(void) { @autoreleasepool {
    NSError *error = nil;
    printf("Active console user: %s\n", KLActiveConsoleUser() ? "yes" : "no / unavailable");
    NSString *boot = KLBootID(&error);
    printf("Boot-session identity: %s\n", boot ? "readable" : "unavailable");
    error = nil;
    NSArray *keyboards = KLKeyboardServices(&error);
    if (keyboards) printf("Keyboard service readback: %lu visible (no keys or identifiers printed)\n", (unsigned long)keyboards.count);
    else printf("Keyboard service readback: unavailable (%s)\n", error.localizedDescription.UTF8String ?: "unknown");
    error = nil;
    printf("Live mouse-only linear property: %s\n", KLLinearMouse(&error) ? "available" : "unavailable");
    printf("AWDL interface flags: %s\n", KLAWDLSwitch() ? "available" : "unavailable");
    return 0;
} }
