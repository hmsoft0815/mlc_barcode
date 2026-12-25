//go:build darwin && !ios && cgo

// macOS side of photokit: PHPickerViewController in a sheet on the key
// window. Loading and saving are in photokit_shared_darwin.m. Every request
// ends in exactly one pkDone(handle, …) call, on whatever thread finishes
// it; Go waits on that.

#import <Cocoa/Cocoa.h>
#import <PhotosUI/PhotosUI.h>
#include <stdint.h>
#include "photokit_darwin.h"

int pkPickAvailable(void) {
    if (@available(macOS 13.0, *)) return 1;
    return 0;
}

int pkAppRunning(void) {
    return NSApp != nil && [NSApp isRunning];
}

static NSMutableSet *pkLive; // PHPicker's delegate is weak: keep ours alive

API_AVAILABLE(macos(13.0))
@interface PKPick : NSObject <PHPickerViewControllerDelegate>
@property (nonatomic) uintptr_t handle;
@property (nonatomic, copy) NSString *dir;
@property (nonatomic) BOOL compatible;
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, weak) NSWindow *parent;
@end

@implementation PKPick

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    if (self.parent) [self.parent endSheet:self.window];
    else [self.window orderOut:nil];
    self.window = nil;
    pkLoadResults(results, self.dir, self.compatible, ^(int status, NSString *data, NSString *msg) {
        pkDoneWith(self.handle, status, data, msg);
        dispatch_async(dispatch_get_main_queue(), ^{ [pkLive removeObject:self]; });
    });
}

@end

void pkPick(uintptr_t h, int limit, const char *cdir, int compatible) {
    NSString *dir = [NSString stringWithUTF8String:cdir]; // copy now: Go frees cdir on return
    if ([NSThread isMainThread]) {
        // We would wait for the main thread on the main thread.
        pkDoneWith(h, PK_ERROR, nil, @"Pick must be called from a goroutine, not the main thread");
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (@available(macOS 13.0, *)) {
            PHPickerViewController *vc =
                [[PHPickerViewController alloc] initWithConfiguration:pkPickerConfig(limit, compatible != 0)];
            PKPick *d = [PKPick new];
            d.handle = h;
            d.dir = dir;
            d.compatible = compatible != 0;
            vc.delegate = d;
            if (!pkLive) pkLive = [NSMutableSet set];
            [pkLive addObject:d];

            NSWindow *w = [NSWindow windowWithContentViewController:vc];
            w.styleMask &= ~NSWindowStyleMaskClosable; // closing must go through the picker's Cancel
            [w setContentSize:NSMakeSize(880, 620)];
            d.window = w;
            NSWindow *parent = NSApp.keyWindow ?: NSApp.mainWindow;
            if (parent) {
                d.parent = parent;
                [parent beginSheet:w completionHandler:nil];
            } else {
                [w center];
                [w makeKeyAndOrderFront:nil];
                [NSApp activateIgnoringOtherApps:YES];
            }
        } else {
            pkDoneWith(h, PK_UNSUPPORTED, nil, nil);
        }
    });
}
