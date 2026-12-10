// Package frontend embeds the built web UI for the desktop and mobile app.
//
// It lives here because //go:embed only reaches files below its own
// directory; the app's main package is cmd/mlc-barcode-gui. Run the frontend
// build (task build:frontend) first: without dist/ this package does not
// compile.
package frontend

import (
	"embed"
	"io/fs"
)

//go:embed all:dist
var dist embed.FS

// Assets returns the contents of dist/ with index.html at the root.
func Assets() fs.FS {
	sub, err := fs.Sub(dist, "dist")
	if err != nil {
		panic(err) // "dist" is a valid path; Sub fails only on invalid ones
	}
	return sub
}
