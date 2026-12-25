//go:build darwin && cgo

// The part of photokit that macOS and iOS share: loading what the picker
// returned, and saving into the library. Neither needs AppKit or UIKit.

#import <Foundation/Foundation.h>
#import <Photos/Photos.h>
#import <PhotosUI/PhotosUI.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <stdint.h>
#include "_cgo_export.h"
#include "photokit_darwin.h"

void pkDoneWith(uintptr_t h, int status, NSString *data, NSString *msg) {
    @autoreleasepool {
        pkDone(h, status, (char *)(data ? data.UTF8String : ""), (char *)(msg ? msg.UTF8String : ""));
    }
}

PHPickerConfiguration *pkPickerConfig(int limit, BOOL compatible) {
    PHPickerConfiguration *c = [[PHPickerConfiguration alloc] init];
    c.selectionLimit = limit;
    c.filter = [PHPickerFilter imagesFilter];
    // Current: the photo as the library holds it (HEIC stays HEIC).
    // Compatible lets the system prepare a JPEG for pkImageType.
    c.preferredAssetRepresentationMode = compatible
        ? PHPickerConfigurationAssetRepresentationModeCompatible
        : PHPickerConfigurationAssetRepresentationModeCurrent;
    return c;
}

// First registered type that is an image, in the provider's own order —
// that is the original (public.heic, public.jpeg, com.adobe.raw-image …),
// not a converted copy. With compatible, anything but JPEG, PNG and TIFF
// is asked for as JPEG: the provider converts it and keeps the metadata.
static NSString *pkImageType(NSItemProvider *p, BOOL compatible) {
    for (NSString *t in p.registeredTypeIdentifiers) {
        UTType *u = [UTType typeWithIdentifier:t];
        if (!u || ![u conformsToType:UTTypeImage]) continue;
        if (compatible && ![u conformsToType:UTTypeJPEG] && ![u conformsToType:UTTypePNG] &&
            ![u conformsToType:UTTypeTIFF] && [p hasRepresentationConformingToTypeIdentifier:UTTypeJPEG.identifier
                                                                                   fileOptions:0])
            return UTTypeJPEG.identifier;
        return t;
    }
    return nil;
}

// A file name in dir that is neither on disk nor already handed out.
static NSString *pkReserve(NSString *dir, NSString *name, NSMutableSet *taken) {
    NSString *base = name.stringByDeletingPathExtension, *ext = name.pathExtension;
    NSString *cand = name;
    for (int i = 2; [taken containsObject:cand] ||
                    [[NSFileManager defaultManager] fileExistsAtPath:[dir stringByAppendingPathComponent:cand]]; i++) {
        cand = ext.length ? [NSString stringWithFormat:@"%@-%d.%@", base, i, ext]
                          : [NSString stringWithFormat:@"%@-%d", base, i];
    }
    [taken addObject:cand];
    return cand;
}

void pkLoadResults(NSArray<PHPickerResult *> *results, NSString *dir, BOOL compatible,
                   void (^finish)(int status, NSString *data, NSString *msg)) {
    if (results.count == 0) { finish(PK_CANCELLED, nil, nil); return; }

    // Names are fixed here, on the main thread, so parallel loads cannot
    // pick the same one.
    NSUInteger n = results.count;
    NSMutableArray *lines = [NSMutableArray arrayWithCapacity:n];
    NSMutableArray *types = [NSMutableArray arrayWithCapacity:n];
    NSMutableArray *names = [NSMutableArray arrayWithCapacity:n];
    NSMutableSet *taken = [NSMutableSet set];
    for (NSUInteger i = 0; i < n; i++) {
        NSItemProvider *p = results[i].itemProvider;
        NSString *t = pkImageType(p, compatible);
        NSString *ext = t ? [UTType typeWithIdentifier:t].preferredFilenameExtension : nil;
        NSString *stem = p.suggestedName.length ? p.suggestedName : [NSString stringWithFormat:@"Photo-%lu", (unsigned long)i + 1];
        NSString *name = ext.length ? [stem stringByAppendingPathExtension:ext] : stem;
        [lines addObject:[NSNull null]];
        [types addObject:t ?: (id)[NSNull null]];
        [names addObject:pkReserve(dir, name, taken)];
    }

    __block NSString *firstErr = nil;
    NSObject *lock = [NSObject new];
    dispatch_group_t g = dispatch_group_create();
    for (NSUInteger i = 0; i < n; i++) {
        if (types[i] == [NSNull null]) { firstErr = firstErr ?: @"a chosen item has no image data"; continue; }
        NSString *type = types[i], *name = names[i];
        NSString *dst = [dir stringByAppendingPathComponent:name];
        dispatch_group_enter(g);
        // The URL is a temporary copy, valid only inside the block.
        [results[i].itemProvider loadFileRepresentationForTypeIdentifier:type
                                                     completionHandler:^(NSURL *url, NSError *err) {
            NSString *line = nil, *e = nil;
            NSError *ce = nil;
            if (!url) e = err.localizedDescription ?: @"no file";
            else if ([[NSFileManager defaultManager] copyItemAtPath:url.path toPath:dst error:&ce])
                line = [NSString stringWithFormat:@"%@\t%@\t%@", dst, name, type];
            else e = ce.localizedDescription;
            @synchronized (lock) {
                if (line) lines[i] = line;
                else if (!firstErr) firstErr = e;
            }
            dispatch_group_leave(g);
        }];
    }
    dispatch_group_notify(g, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray *ok = [NSMutableArray array];
        for (id l in lines) if (l != [NSNull null]) [ok addObject:l];
        if (ok.count == 0) finish(PK_ERROR, nil, firstErr ?: @"nothing could be loaded");
        else finish(PK_OK, [ok componentsJoinedByString:@"\n"], firstErr);
    });
}

void pkSave(uintptr_t h, const char *cpath, const char *cname) {
    NSString *path = [NSString stringWithUTF8String:cpath];
    NSString *name = [NSString stringWithUTF8String:cname];
    [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly
                                               handler:^(PHAuthorizationStatus s) {
        if (s != PHAuthorizationStatusAuthorized && s != PHAuthorizationStatusLimited) {
            pkDoneWith(h, PK_DENIED, nil, nil);
            return;
        }
        __block NSString *ident = nil;
        [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
            PHAssetCreationRequest *r = [PHAssetCreationRequest creationRequestForAsset];
            PHAssetResourceCreationOptions *o = [PHAssetResourceCreationOptions new];
            if (name.length) o.originalFilename = name;
            [r addResourceWithType:PHAssetResourceTypePhoto fileURL:[NSURL fileURLWithPath:path] options:o];
            ident = r.placeholderForCreatedAsset.localIdentifier;
        } completionHandler:^(BOOL ok, NSError *e) {
            if (ok) pkDoneWith(h, PK_OK, ident, nil);
            else pkDoneWith(h, PK_ERROR, nil, e.localizedDescription ?: @"saving failed");
        }];
    }];
}
