// Package build holds the build resources the app embeds: the window icon.
// The rest of build/ (Taskfiles, platform projects, installers) is read by
// the build tools, not compiled into the app.
package build

import _ "embed"

// AppIcon is the window and taskbar icon (build/appicon.png, also the source
// of the platform icons that task generate:icons derives).
//
//go:embed appicon.png
var AppIcon []byte
