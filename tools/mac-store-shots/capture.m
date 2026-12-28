// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#import <AppKit/AppKit.h>
#import <UserNotifications/UserNotifications.h>
#import <dlfcn.h>
#import <ImageIO/ImageIO.h>
#import <objc/runtime.h>

// Loaded into the Debug build by shots.sh for the App Store pictures; not part of the app.
//
// The app takes a picture of its own windows, which needs no screen recording permission. The
// environment sets the scene: SHOT_SCHEME (light or dark), SHOT_DELAY (seconds), SHOT_PREVIEW
// (the Notification previews choice) and SHOT_END (scrolls the conversation to its end).

typedef CGImageRef (*WLArray)(CGRect, CFArrayRef, uint32_t);
// Replacements for system answers, in this process only.
static BOOL yes(id s, SEL c) { return YES; }
static NSRect given(id s, SEL c, NSRect r, NSScreen *screen) { return r; }
static NSInteger authorized(id s, SEL c) { return UNAuthorizationStatusAuthorized; }
static void force(Class k, const char *n) {
    Method m = class_getInstanceMethod(k, sel_registerName(n));
    if (m) class_replaceMethod(k, sel_registerName(n), (IMP)yes, method_getTypeEncoding(m)); else fprintf(stderr, "SHOT no %s\n", n);
}
// Draws `picture` (a transparent capture at native size) over the plain background, as an opaque sRGB PNG.
static void save(CGImageRef picture, NSString *name, BOOL dark) {
    if (!picture) { fprintf(stderr, "SHOT nil %s\n", name.UTF8String); return; }
    size_t w = CGImageGetWidth(picture), h = CGImageGetHeight(picture);
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, 0, srgb, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    // Quiet backgrounds next to the colors of the Pop theme.
    CGContextSetFillColorWithColor(c, dark ? CGColorCreateSRGB(0x26 / 255.0, 0x29 / 255.0, 0x38 / 255.0, 1)
                                           : CGColorCreateSRGB(0xDF / 255.0, 0xE3 / 255.0, 0xF6 / 255.0, 1));
    CGContextFillRect(c, CGRectMake(0, 0, w, h));
    CGContextDrawImage(c, CGRectMake(0, 0, w, h), picture);
    NSString *dir = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"Snapshots"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    CGImageDestinationRef d = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:name]], CFSTR("public.png"), 1, NULL);
    CGImageDestinationAddImage(d, CGBitmapContextCreateImage(c), NULL);
    CGImageDestinationFinalize(d);
    fprintf(stderr, "SHOT saved %zux%zu\n", w, h);
}
// The main window, which has the title of the chat.
static NSWindow *mainWindow(void) {
    for (NSWindow *w in NSApp.windows) if (w.isVisible && !w.sheetParent && w.title.length) return w;
    return nil;
}
// The Settings window, which has no title.
static NSWindow *settingsWindow(void) {
    for (NSWindow *w in NSApp.windows) if (w.isVisible && !w.sheetParent && !w.title.length && w.frame.size.width > 700) return w;
    return nil;
}
// The widest scroll view, which holds the conversation.
static NSScrollView *widest(NSView *v, NSScrollView *best) {
    if ([v isKindOfClass:NSScrollView.class] && (!best || v.frame.size.width > best.frame.size.width)) best = (NSScrollView *)v;
    for (NSView *s in v.subviews) best = widest(s, best);
    return best;
}
// Draws the windows as those of the active app, also on a Mac whose screen is locked.
static void activate(void) {
    [[NSNotificationCenter defaultCenter] postNotificationName:NSApplicationDidBecomeActiveNotification object:NSApp];
    for (NSWindow *w in NSApp.windows) if (w.isVisible && w.canBecomeKeyWindow) {
        [w makeKeyAndOrderFront:nil]; [w becomeKeyWindow]; [w becomeMainWindow];
        [w.contentView.superview setNeedsDisplay:YES];
        for (int b = 0; b < 3; b++) [[w standardWindowButton:b] setNeedsDisplay:YES];
    }
}
__attribute__((constructor)) static void start(void) {
    // Values for this run only: they are never saved.
    NSString *scheme = @(getenv("SHOT_SCHEME") ?: "light");
    [NSUserDefaults.standardUserDefaults registerDefaults:@{@"reticulum.appearance": scheme, @"maghop.theme": @"pop", @"NSQuitAlwaysKeepsWindows": @NO}];
    if (getenv("SHOT_PREVIEW")) [[[NSUserDefaults alloc] initWithSuiteName:@"maghop.notificationPreviews.mock"] setObject:@(getenv("SHOT_PREVIEW")) forKey:@"notificationPreview"];
    // A window may be a little taller than the space beside the menu bar and the Dock.
    class_replaceMethod(NSWindow.class, @selector(constrainFrameRect:toScreen:), (IMP)given,
                        method_getTypeEncoding(class_getInstanceMethod(NSWindow.class, @selector(constrainFrameRect:toScreen:))));
    // Notifications reads On, as after the user allowed them; nothing is asked and nothing is sent.
    class_replaceMethod(UNNotificationSettings.class, @selector(authorizationStatus), (IMP)authorized, "q@:");
    double d = atof(getenv("SHOT_DELAY") ?: "8");
    for (NSString *n in @[@"isKeyWindow", @"isMainWindow", @"_hasActiveAppearance", @"hasKeyAppearance", @"hasMainAppearance", @"_hasKeyAppearance", @"_hasMainAppearance"]) force(NSWindow.class, n.UTF8String);
    force(NSApplication.class, "isActive");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (d - 2) * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        activate();
        // Whole on the screen: the window server draws nothing beyond its edges.
        NSRect all = NSScreen.screens.firstObject.frame, own = mainWindow().frame;
        // The first move makes the second one count when the window server has another place for it.
        NSPoint middle = NSMakePoint(NSMidX(all) - own.size.width / 2, NSMidY(all) - own.size.height / 2);
        [mainWindow() setFrameOrigin:NSMakePoint(middle.x, middle.y - 5)];
        [mainWindow() setFrameOrigin:middle];
        if (getenv("SHOT_END")) {
            NSScrollView *v = widest(mainWindow().contentView, nil);
            [v.documentView scrollPoint:NSMakePoint(0, v.documentView.isFlipped ? v.documentView.frame.size.height : 0)];
        }
        // Settings goes in front, over the conversation, so that the chats stay in view.
        NSWindow *settings = settingsWindow();
        NSRect f = mainWindow().frame, g = settings.frame;
        [settings setFrameOrigin:NSMakePoint(NSMidX(f) + 155 - g.size.width / 2, NSMidY(f) - g.size.height / 2 - 40)];
        [settings orderFront:nil];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, d * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        // The app's own windows, composited by the window server (no screen capture permission).
        WLArray wl = (WLArray)dlsym(RTLD_DEFAULT, "CGWindowListCreateImageFromArray");
        NSWindow *subject = mainWindow();
        if (!subject) { fprintf(stderr, "SHOT no window\n"); exit(1); }
        const void *ids[8]; int n = 0;
        for (NSWindow *w in NSApp.orderedWindows)
            if (w.isVisible && n < 8 && (w == subject || w.sheetParent == subject || w == settingsWindow())) ids[n++] = (void *)(uintptr_t)w.windowNumber;
        // 1440 x 900 points around the window, 2880 x 1800 pixels on a Retina display.
        // The place comes from the window server, which draws the picture.
        NSArray *info = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, (CGWindowID)subject.windowNumber));
        CGRect f = CGRectZero;
        if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)[info.firstObject objectForKey:(id)kCGWindowBounds], &f)) {
            fprintf(stderr, "SHOT no bounds\n"); exit(1);
        }
        fprintf(stderr, "SHOT window %s, server %s\n", NSStringFromRect(subject.frame).UTF8String, NSStringFromRect(f).UTF8String);
        CGRect area = CGRectMake(CGRectGetMidX(f) - 720, CGRectGetMidY(f) - 450, 1440, 900);
        save(wl(area, CFArrayCreate(NULL, ids, n, NULL), 0), @"picture.png", [scheme isEqual:@"dark"]);
        fprintf(stderr, "SHOT done\n"); exit(0);
    });
}
