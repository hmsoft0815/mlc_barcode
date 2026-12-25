//go:build ios && cgo

// iOS side of photokit (T-20261112-03): PHPickerViewController presented
// over the topmost view controller of the key window. Loading and saving
// are in photokit_shared_darwin.m, as on macOS.

#import <UIKit/UIKit.h>
#import <PhotosUI/PhotosUI.h>
#include <stdint.h>
#include "photokit_darwin.h"

int pkPickAvailable(void) {
    if (@available(iOS 14.0, *)) return 1;
    return 0;
}

// sharedApplication is set once UIApplicationMain runs and never changes;
// reading it off the main thread is only a read of that pointer.
int pkAppRunning(void) {
    return [UIApplication sharedApplication] != nil;
}

static NSMutableSet *pkLive; // PHPicker's delegate is weak: keep ours alive

// The view controller to present on: the key window's, or the first
// foreground scene's first window, then down its presented chain.
static UIViewController *pkTopController(void) {
    UIWindow *win = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class] || s.activationState != UISceneActivationStateForegroundActive)
            continue;
        for (UIWindow *w in ((UIWindowScene *)s).windows) {
            if (w.isKeyWindow) { win = w; break; }
            if (!win) win = w;
        }
        if (win.isKeyWindow) break;
    }
    UIViewController *vc = win.rootViewController;
    while (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed)
        vc = vc.presentedViewController;
    return vc;
}

API_AVAILABLE(ios(14.0))
@interface PKPick : NSObject <PHPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate>
@property (nonatomic) uintptr_t handle;
@property (nonatomic, copy) NSString *dir;
@property (nonatomic) BOOL compatible;
@property (nonatomic) BOOL answered;
@end

@implementation PKPick

- (void)take:(NSArray<PHPickerResult *> *)results {
    if (self.answered) return;
    self.answered = YES;
    pkLoadResults(results, self.dir, self.compatible, ^(int status, NSString *data, NSString *msg) {
        pkDoneWith(self.handle, status, data, msg);
        dispatch_async(dispatch_get_main_queue(), ^{ [pkLive removeObject:self]; });
    });
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    [self take:results];
}

// Swiping the sheet down closes it without the delegate call above.
- (void)presentationControllerDidDismiss:(UIPresentationController *)pc {
    [self take:@[]];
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
        if (@available(iOS 14.0, *)) {
            UIViewController *top = pkTopController();
            if (!top) {
                pkDoneWith(h, PK_ERROR, nil, @"no window to show the picker in");
                return;
            }
            PHPickerViewController *vc =
                [[PHPickerViewController alloc] initWithConfiguration:pkPickerConfig(limit, compatible != 0)];
            PKPick *d = [PKPick new];
            d.handle = h;
            d.dir = dir;
            d.compatible = compatible != 0;
            vc.delegate = d;
            vc.presentationController.delegate = d;
            if (!pkLive) pkLive = [NSMutableSet set];
            [pkLive addObject:d];
            [top presentViewController:vc animated:YES completion:nil];
        } else {
            pkDoneWith(h, PK_UNSUPPORTED, nil, nil);
        }
    });
}
