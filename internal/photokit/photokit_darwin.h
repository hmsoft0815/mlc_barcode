// Shared by photokit_darwin.m (macOS) and photokit_ios.m: the parts of
// picking and saving that do not touch AppKit or UIKit. Defined in
// photokit_shared_darwin.m.

#import <Foundation/Foundation.h>
#import <PhotosUI/PhotosUI.h>
#include <stdint.h>

enum { PK_OK = 0, PK_CANCELLED = 1, PK_ERROR = 2, PK_DENIED = 3, PK_UNSUPPORTED = 4 };

// pkDoneWith ends a request: exactly one call per handle, on any thread.
void pkDoneWith(uintptr_t h, int status, NSString *data, NSString *msg);

// pkPickerConfig: the picker configuration both platforms use.
API_AVAILABLE(macos(13.0), ios(14.0))
PHPickerConfiguration *pkPickerConfig(int limit, BOOL compatible);

// pkLoadResults writes the chosen photos to dir and calls finish once,
// off the main thread: PK_OK with "path\tname\tuti" lines (msg names the
// first photo that failed, if any), PK_CANCELLED for an empty choice or
// PK_ERROR when nothing could be loaded. Call it on the main thread.
API_AVAILABLE(macos(13.0), ios(14.0))
void pkLoadResults(NSArray<PHPickerResult *> *results, NSString *dir, BOOL compatible,
                   void (^finish)(int status, NSString *data, NSString *msg));
