//go:build !darwin || ios || !cgo

package photokit

// File promises are a macOS drag-and-drop matter; iOS has no window to drag onto.
func acceptDrops(DropOptions, func(Drop)) error { return ErrUnsupported }
