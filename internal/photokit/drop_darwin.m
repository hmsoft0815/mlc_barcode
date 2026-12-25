//go:build darwin && !ios && cgo

// File promises dropped on a window (T-20261112-02). The Photos app, Mail
// and others hand over a promise instead of a path; the file only comes
// into being when the target asks for it. A transparent view on top of the
// window's content takes those drags and fetches the files. Drags that
// carry paths go on to the view that took them before (Wails' WebviewDrag),
// so the app's own file drop keeps working.

#import <Cocoa/Cocoa.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <stdint.h>
#include <stdlib.h>
#include "_cgo_export.h"

enum { PK_OK = 0, PK_ERROR = 2 };

static NSString *const pkFilenamesType = @"NSFilenamesPboardType";

static void pkFinish(uintptr_t h, int status, NSString *msg) {
    @autoreleasepool {
        pkDone(h, status, (char *)"", (char *)(msg ? msg.UTF8String : ""));
    }
}

static BOOL pkDebug(void) {
    const char *v = getenv("PHOTOKIT_DEBUG");
    return v && *v && *v != '0';
}

// Images the engine cannot read (HEIC, RAW …) become a JPEG next to them,
// metadata and orientation included; the original is removed. Anything
// else, and every failure, keeps the file as it came.
static NSString *pkCompatible(NSString *path) {
    UTType *u = [UTType typeWithFilenameExtension:path.pathExtension];
    if (!u || ![u conformsToType:UTTypeImage] || [u conformsToType:UTTypeJPEG] ||
        [u conformsToType:UTTypePNG] || [u conformsToType:UTTypeTIFF])
        return path;
    NSString *dst = [path.stringByDeletingPathExtension stringByAppendingPathExtension:@"jpg"];
    for (int i = 2; [[NSFileManager defaultManager] fileExistsAtPath:dst]; i++)
        dst = [NSString stringWithFormat:@"%@-%d.jpg", path.stringByDeletingPathExtension, i];
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
    if (!src) return path;
    CGImageDestinationRef d = CGImageDestinationCreateWithURL(
        (__bridge CFURLRef)[NSURL fileURLWithPath:dst], (__bridge CFStringRef)UTTypeJPEG.identifier, 1, NULL);
    BOOL ok = NO;
    if (d) {
        NSDictionary *o = @{(__bridge id)kCGImageDestinationLossyCompressionQuality : @0.92};
        CGImageDestinationAddImageFromSource(d, src, 0, (__bridge CFDictionaryRef)o);
        ok = CGImageDestinationFinalize(d);
        CFRelease(d);
    }
    CFRelease(src);
    if (!ok) return path;
    [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
    return dst;
}

static NSString *pkLine(NSString *path) {
    UTType *u = [UTType typeWithFilenameExtension:path.pathExtension];
    return [NSString stringWithFormat:@"%@\t%@\t%@", path, path.lastPathComponent, u.identifier ?: @"public.data"];
}

@interface PKDropView : NSView
@property (nonatomic) uintptr_t handle;
@property (nonatomic, copy) NSString *dir;
@property (nonatomic) BOOL compatible;
@property (nonatomic, weak) NSView *fallback;
@property (nonatomic) BOOL forwarding;
@end

@implementation PKDropView

// Mouse events go to the webview underneath; drag delivery does not use
// hitTest, only the registered types and the geometry.
- (NSView *)hitTest:(NSPoint)point {
    return nil;
}

- (BOOL)hasPaths:(id<NSDraggingInfo>)s {
    NSArray *t = s.draggingPasteboard.types;
    return [t containsObject:NSPasteboardTypeFileURL] || [t containsObject:pkFilenamesType];
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)s {
    if (pkDebug()) NSLog(@"photokit: drag types %@", s.draggingPasteboard.types);
    self.forwarding = self.fallback && [self hasPaths:s];
    if (self.forwarding) return [(id<NSDraggingDestination>)self.fallback draggingEntered:s];
    return NSDragOperationCopy;
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)s {
    if (self.forwarding && [self.fallback respondsToSelector:@selector(draggingUpdated:)])
        return [(id<NSDraggingDestination>)self.fallback draggingUpdated:s];
    return NSDragOperationCopy;
}

- (void)draggingExited:(id<NSDraggingInfo>)s {
    if (self.forwarding && [self.fallback respondsToSelector:@selector(draggingExited:)])
        [(id<NSDraggingDestination>)self.fallback draggingExited:s];
}

- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)s {
    if (self.forwarding && [self.fallback respondsToSelector:@selector(prepareForDragOperation:)])
        return [(id<NSDraggingDestination>)self.fallback prepareForDragOperation:s];
    return YES;
}

- (void)concludeDragOperation:(id<NSDraggingInfo>)s {
    if (self.forwarding && [self.fallback respondsToSelector:@selector(concludeDragOperation:)])
        [(id<NSDraggingDestination>)self.fallback concludeDragOperation:s];
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)s {
    if (self.forwarding) return [(id<NSDraggingDestination>)self.fallback performDragOperation:s];
    NSArray<NSFilePromiseReceiver *> *rs =
        [s.draggingPasteboard readObjectsForClasses:@[ [NSFilePromiseReceiver class] ] options:nil];
    if (rs.count == 0) return NO;

    // Top-left origin, like Wails and the DOM.
    NSPoint p = [self convertPoint:s.draggingLocation fromView:nil];
    int x = (int)p.x, y = (int)(self.bounds.size.height - p.y);
    [self receive:rs x:x y:y];
    return YES;
}

- (void)report:(NSArray *)lines error:(NSString *)err x:(int)x y:(int)y {
    @autoreleasepool {
        NSString *data = [lines componentsJoinedByString:@"\n"];
        if (lines.count == 0 && !err) err = @"nothing arrived";
        pkDropped(self.handle, (char *)data.UTF8String, (char *)(err ? err.UTF8String : ""), x, y);
    }
}

// One new directory per drop, so files of the same name cannot collide.
- (void)receive:(NSArray<NSFilePromiseReceiver *> *)rs x:(int)x y:(int)y {
    NSString *sub = [self.dir stringByAppendingPathComponent:
                                  [@"drop-" stringByAppendingString:[NSUUID UUID].UUIDString]];
    NSError *mk = nil;
    if (![[NSFileManager defaultManager] createDirectoryAtPath:sub withIntermediateDirectories:NO
                                                    attributes:nil error:&mk]) {
        [self report:@[] error:mk.localizedDescription x:x y:y];
        return;
    }
    static NSOperationQueue *queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = [NSOperationQueue new]; });

    NSURL *dest = [NSURL fileURLWithPath:sub isDirectory:YES];
    NSMutableArray *lines = [NSMutableArray array];
    __block NSString *firstErr = nil;
    NSObject *lock = [NSObject new];
    BOOL compatible = self.compatible;
    dispatch_group_t g = dispatch_group_create();
    for (NSFilePromiseReceiver *r in rs) {
        // A receiver normally names its files up front; one that does not
        // is counted as one file. Callbacks beyond the count still record
        // their file but do not leave the group twice.
        __block NSInteger left = MAX((NSInteger)r.fileNames.count, 1);
        for (NSInteger i = 0; i < left; i++) dispatch_group_enter(g);
        [r receivePromisedFilesAtDestination:dest options:@{} operationQueue:queue
                                      reader:^(NSURL *url, NSError *err) {
            NSString *line = nil;
            if (!err && url) line = pkLine(compatible ? pkCompatible(url.path) : url.path);
            BOOL leave = NO;
            @synchronized (lock) {
                if (line) [lines addObject:line];
                else if (!firstErr) firstErr = err.localizedDescription ?: @"a promised file did not arrive";
                if (left > 0) { left--; leave = YES; }
            }
            if (leave) dispatch_group_leave(g);
        }];
    }
    dispatch_group_notify(g, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [self report:lines error:firstErr x:x y:y];
    });
}

@end

// The topmost view below ours that takes file paths, to pass such drags on.
static NSView *pkPathTaker(NSView *content) {
    for (NSView *v in content.subviews.reverseObjectEnumerator) {
        NSArray *t = v.registeredDraggedTypes;
        if ([v respondsToSelector:@selector(performDragOperation:)] &&
            ([t containsObject:pkFilenamesType] || [t containsObject:NSPasteboardTypeFileURL]))
            return v;
    }
    return nil;
}

static void pkInstall(uintptr_t h, uintptr_t drop, NSWindow *w, NSString *dir, BOOL compatible) {
    if (!w) w = NSApp.keyWindow ?: NSApp.mainWindow;
    NSView *content = w.contentView;
    if (!content) { pkFinish(h, PK_ERROR, @"no window to accept drops on"); return; }
    for (NSView *v in content.subviews)
        if ([v isKindOfClass:[PKDropView class]]) {
            pkFinish(h, PK_ERROR, @"this window already accepts promised drops");
            return;
        }
    PKDropView *pv = [[PKDropView alloc] initWithFrame:content.bounds];
    pv.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    pv.handle = drop;
    pv.dir = dir;
    pv.compatible = compatible;
    pv.fallback = pkPathTaker(content);
    [pv registerForDraggedTypes:[NSFilePromiseReceiver readableDraggedTypes]];
    [content addSubview:pv positioned:NSWindowAbove relativeTo:nil];
    pkFinish(h, PK_OK, nil);
}

void pkAcceptDrops(uintptr_t h, uintptr_t drop, void *window, const char *cdir, int compatible) {
    NSString *dir = [NSString stringWithUTF8String:cdir]; // copy now: Go frees cdir on return
    NSWindow *w = (__bridge NSWindow *)window;
    if ([NSThread isMainThread]) { pkInstall(h, drop, w, dir, compatible != 0); return; }
    dispatch_async(dispatch_get_main_queue(), ^{ pkInstall(h, drop, w, dir, compatible != 0); });
}
