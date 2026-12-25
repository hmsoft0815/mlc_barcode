package photokit

import "unsafe"

// Drop is one drop of promised files on a window: photos dragged from the
// Photos app, attachments from Mail and anything else that is handed over
// as a file promise instead of a path.
type Drop struct {
	// Photos are the files received, each in a new directory under
	// DropOptions.Dir. Their Name is the file name the source chose.
	Photos []Photo
	// X and Y are the drop point in the window's content area, in points
	// from its top-left corner: the same as CSS pixels in a webview that
	// fills the window, so document.elementFromPoint(X, Y) finds the
	// element the photos were dropped on.
	X, Y int
	// Err is set when some or all promised files did not arrive (for
	// example a photo still in iCloud while offline). Photos holds the
	// ones that did.
	Err error
}

// DropOptions control AcceptPromisedDrops.
type DropOptions struct {
	// Window is the NSWindow* to accept drops on, for example what a Wails
	// window's NativeWindow() returns. Nil means the key window at the time
	// of the call.
	Window unsafe.Pointer
	// Dir is the parent of the directories the files are written to, one
	// new directory per drop. It must exist. Empty means os.TempDir(). The
	// caller removes them.
	Dir string
	// Compatible converts images that are not JPEG, PNG or TIFF (HEIC from
	// an iPhone, RAW) to JPEG with their metadata, like PickOptions.
	// Other files, such as videos, arrive as they are.
	Compatible bool
}

// AcceptPromisedDrops makes the window accept file promises and calls fn,
// on a goroutine of its own, for every drop that brought some.
//
// Drags that carry file paths, as from the Finder, are left to whoever
// handled them before, such as Wails' own file drop. photokit only takes
// the drags that offer nothing but promises; those would otherwise be
// refused. Call it once per window, after the window exists (in Wails:
// on events.Common.WindowRuntimeReady, guarded by a sync.Once).
//
// Returns ErrUnsupported off macOS and ErrNoApp without a running Cocoa
// application.
func AcceptPromisedDrops(opts DropOptions, fn func(Drop)) error {
	return acceptDrops(opts, fn)
}
