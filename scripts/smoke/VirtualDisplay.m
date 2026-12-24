// Headless virtual display host for `scripts/smoke.sh`.
//
// Creates a temporary 1440x900 CoreGraphics virtual display so Halo's smoke
// panels (wheel, ALL honeycomb, Action Arc, ripple) render off the user's
// physical monitors. Prints one ready line once AppKit registers the NSScreen:
//
//   ready <displayID> <midX_cocoa> <midY_cocoa> <x> <y> <w> <h>
//
// Stays alive until SIGTERM/SIGINT or stdin EOF, at which point releasing the
// CGVirtualDisplay tears it down cleanly.
#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <signal.h>

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)refreshRate;
@end

@interface CGVirtualDisplaySettings : NSObject
@property (nonatomic) unsigned int hiDPI;
@property (nonatomic, copy) NSArray<CGVirtualDisplayMode *> *modes;
@end

@interface CGVirtualDisplayDescriptor : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic) unsigned int maxPixelsWide;
@property (nonatomic) unsigned int maxPixelsHigh;
@property (nonatomic) CGSize sizeInMillimeters;
@property (nonatomic) unsigned int vendorID;
@property (nonatomic) unsigned int productID;
@property (nonatomic) unsigned int serialNum;
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, copy) void (^terminationHandler)(id, id);
@end

@interface CGVirtualDisplay : NSObject
@property (nonatomic, readonly) CGDirectDisplayID displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

static volatile sig_atomic_t gRunning = 1;

static void handleSignal(int sig) {
    (void)sig;
    gRunning = 0;
}

int main(void) {
    @autoreleasepool {
        signal(SIGTERM, handleSignal);
        signal(SIGINT, handleSignal);
        signal(SIGPIPE, SIG_IGN);

        Class descCls = NSClassFromString(@"CGVirtualDisplayDescriptor");
        Class dispCls = NSClassFromString(@"CGVirtualDisplay");
        Class modeCls = NSClassFromString(@"CGVirtualDisplayMode");
        Class settingsCls = NSClassFromString(@"CGVirtualDisplaySettings");
        if (!descCls || !dispCls || !modeCls || !settingsCls) {
            fprintf(stderr, "CGVirtualDisplay API unavailable\n");
            return 2;
        }

        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];

        CGVirtualDisplayDescriptor *desc = [[descCls alloc] init];
        desc.name = @"Halo Smoke Display";
        desc.maxPixelsWide = 2880;
        desc.maxPixelsHigh = 1800;
        desc.sizeInMillimeters = CGSizeMake(302, 189);
        desc.vendorID = 0x1337;
        desc.productID = 0x1042;
        desc.serialNum = (unsigned int)getpid();
        desc.queue = dispatch_get_main_queue();

        CGVirtualDisplay *vd = [[dispCls alloc] initWithDescriptor:desc];
        if (!vd || vd.displayID == 0) {
            fprintf(stderr, "Failed to allocate CGVirtualDisplay\n");
            return 3;
        }

        CGVirtualDisplayMode *mode = [[modeCls alloc] initWithWidth:1440 height:900 refreshRate:60.0];
        CGVirtualDisplaySettings *settings = [[settingsCls alloc] init];
        settings.hiDPI = 0;
        settings.modes = @[mode];
        if (![vd applySettings:settings]) {
            fprintf(stderr, "Failed to apply CGVirtualDisplay settings\n");
            return 4;
        }

        CGDirectDisplayID targetID = vd.displayID;
        BOOL matched = NO;
        NSRect screenFrame = NSZeroRect;
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:3.0];
        while (gRunning && [[NSDate date] compare:deadline] == NSOrderedAscending) {
            NSEvent *ev = [NSApp nextEventMatchingMask:NSEventMaskAny
                                             untilDate:[NSDate dateWithTimeIntervalSinceNow:0.04]
                                                inMode:NSDefaultRunLoopMode
                                               dequeue:YES];
            if (ev) [NSApp sendEvent:ev];
            for (NSScreen *screen in [NSScreen screens]) {
                NSNumber *num = screen.deviceDescription[@"NSScreenNumber"];
                if (num.unsignedIntValue == targetID) {
                    screenFrame = screen.frame;
                    matched = YES;
                    break;
                }
            }
            if (matched) break;
        }

        if (!matched) {
            fprintf(stderr, "Timed out waiting for virtual NSScreen (displayID=%u)\n", targetID);
            return 5;
        }

        printf("ready %u %.1f %.1f %.1f %.1f %.1f %.1f\n",
               targetID,
               NSMidX(screenFrame), NSMidY(screenFrame),
               screenFrame.origin.x, screenFrame.origin.y,
               screenFrame.size.width, screenFrame.size.height);
        fflush(stdout);

        // Exit automatically if parent closes stdin pipe or sends SIGTERM.
        dispatch_source_t stdinSource = dispatch_source_create(
            DISPATCH_SOURCE_TYPE_READ, (uintptr_t)STDIN_FILENO, 0, dispatch_get_main_queue()
        );
        dispatch_source_set_event_handler(stdinSource, ^{
            char buf[64];
            ssize_t n = read(STDIN_FILENO, buf, sizeof(buf));
            if (n <= 0) gRunning = 0;
        });
        dispatch_resume(stdinSource);

        while (gRunning) {
            @autoreleasepool {
                NSEvent *ev = [NSApp nextEventMatchingMask:NSEventMaskAny
                                                 untilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]
                                                    inMode:NSDefaultRunLoopMode
                                                   dequeue:YES];
                if (ev) [NSApp sendEvent:ev];
            }
        }

        dispatch_source_cancel(stdinSource);
        vd = nil;
        return 0;
    }
}
