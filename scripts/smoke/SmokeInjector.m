// Test-only library that `scripts/smoke.sh` links into a throwaway copy of
// Halo.app. It never ships: the release bundle has no load command for it.
//
// It reads one command at a time from $HALO_SMOKE_DIR/cmd, runs it on the
// main thread inside Halo, and appends an acknowledgement to
// $HALO_SMOKE_DIR/out. Events go straight into Halo's own handlers, so the
// smoke test needs no Accessibility or event-posting permission:
//
//   hk press | hk release          Carbon hot-key event (the summon chord path)
//   key <code> <chars|-> [flags]   keyDown + keyUp through NSApp's event queue
//   flags <code> <flags>           flagsChanged through NSApp's event queue
//   warp <dx> <dy>                 move the pointer relative to where it is
//   warpabs <x> <y>                move the pointer to a global point
//   where                          report the pointer position
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>

static NSString *smokeDir;

static void ack(NSString *line) {
    NSString *path = [smokeDir stringByAppendingPathComponent:@"out"];
    NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!h) {
        [[NSFileManager defaultManager] createFileAtPath:path contents:nil attributes:nil];
        h = [NSFileHandle fileHandleForWritingAtPath:path];
    }
    [h seekToEndOfFile];
    [h writeData:[[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding]];
    [h closeFile];
}

/// HaloHotkey dispatches on the EventHotKeyID; ids that are not registered
/// are ignored, so every plausible id is tried.
static void hotKey(BOOL press) {
    for (UInt32 i = 1; i <= 16; i++) {
        EventRef ev = NULL;
        if (CreateEvent(NULL, kEventClassKeyboard, press ? kEventHotKeyPressed : kEventHotKeyReleased,
                        GetCurrentEventTime(), kEventAttributeNone, &ev) != noErr) continue;
        EventHotKeyID hk = { .signature = 'HALO', .id = i };
        SetEventParameter(ev, kEventParamDirectObject, typeEventHotKeyID, sizeof(hk), &hk);
        SendEventToEventTarget(ev, GetApplicationEventTarget());
        ReleaseEvent(ev);
    }
}

static void postKey(NSEventType type, unsigned short code, NSString *chars, NSEventModifierFlags flags) {
    NSEvent *e = [NSEvent keyEventWithType:type location:NSZeroPoint modifierFlags:flags
                                 timestamp:[NSProcessInfo processInfo].systemUptime
                              windowNumber:NSApp.keyWindow.windowNumber context:nil
                                characters:chars charactersIgnoringModifiers:chars
                                 isARepeat:NO keyCode:code];
    [NSApp postEvent:e atStart:NO];
}

static CGPoint pointer(void) {
    CGEventRef e = CGEventCreate(NULL);
    CGPoint p = CGEventGetLocation(e);
    CFRelease(e);
    return p;
}

static NSString *run(NSArray<NSString *> *a) {
    NSString *op = a.firstObject;
    if ([op isEqualToString:@"hk"] && a.count == 2) {
        hotKey([a[1] isEqualToString:@"press"]);
    } else if ([op isEqualToString:@"key"] && a.count >= 3) {
        NSString *chars = [a[2] isEqualToString:@"-"] ? @"" : a[2];
        NSEventModifierFlags flags = a.count >= 4 ? (NSEventModifierFlags)a[3].longLongValue : 0;
        postKey(NSEventTypeKeyDown, (unsigned short)a[1].intValue, chars, flags);
        postKey(NSEventTypeKeyUp, (unsigned short)a[1].intValue, chars, flags);
    } else if ([op isEqualToString:@"flags"] && a.count == 3) {
        postKey(NSEventTypeFlagsChanged, (unsigned short)a[1].intValue, @"",
                (NSEventModifierFlags)a[2].longLongValue);
    } else if ([op isEqualToString:@"warp"] && a.count == 3) {
        CGPoint p = pointer();
        CGWarpMouseCursorPosition(CGPointMake(p.x + a[1].doubleValue, p.y + a[2].doubleValue));
    } else if ([op isEqualToString:@"warpabs"] && a.count == 3) {
        CGWarpMouseCursorPosition(CGPointMake(a[1].doubleValue, a[2].doubleValue));
    } else if ([op isEqualToString:@"where"]) {
        CGPoint p = pointer();
        return [NSString stringWithFormat:@"pointer %.0f %.0f", p.x, p.y];
    } else {
        return [@"unknown " stringByAppendingString:[a componentsJoinedByString:@" "]];
    }
    return [@"done " stringByAppendingString:[a componentsJoinedByString:@" "]];
}

__attribute__((constructor)) static void start(void) {
    const char *dir = getenv("HALO_SMOKE_DIR");
    if (!dir || !*dir) return;
    smokeDir = @(dir);
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *cmd = [smokeDir stringByAppendingPathComponent:@"cmd"];
        NSTimer *t = [NSTimer timerWithTimeInterval:0.01 repeats:YES block:^(NSTimer *_) {
            NSString *s = [NSString stringWithContentsOfFile:cmd encoding:NSUTF8StringEncoding error:nil];
            if (!s) return;
            [[NSFileManager defaultManager] removeItemAtPath:cmd error:nil];
            NSString *line = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (line.length) ack(run([line componentsSeparatedByString:@" "]));
        }];
        [[NSRunLoop mainRunLoop] addTimer:t forMode:NSRunLoopCommonModes];
        ack(@"ready");
    });
}
