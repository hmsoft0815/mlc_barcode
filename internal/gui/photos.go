package gui

import (
	"encoding/base64"
	"errors"
	"os"
	"path/filepath"
	"runtime"
	"strings"

	"github.com/mlcmcp/mlc_barcode/internal/photokit"
)

// LibraryPhoto is one photo taken from the system photo library, ready for
// the same path as a picked file: a data: URL the decoder and <img> read.
// An empty DataURL means the user closed the picker.
type LibraryPhoto struct {
	Name    string `json:"name"`
	DataURL string `json:"dataUrl"`
}

// PhotoLibraryAvailable reports whether "From Photos" works here (macOS
// 13+). Elsewhere the frontend hides the button and keeps the file picker.
// On iOS the file picker already opens the photo library, so a second
// button would only repeat it.
func (a *BarcodeApp) PhotoLibraryAvailable() bool {
	return photokit.Supported() && runtime.GOOS != "ios"
}

// PickFromPhotos shows the system photo picker for one photo. It runs on
// the service goroutine, as photokit requires; the picker needs no
// permission. Formats beyond JPEG, PNG and TIFF arrive converted to JPEG.
func (a *BarcodeApp) PickFromPhotos() (LibraryPhoto, error) {
	dir, err := os.MkdirTemp("", "mlc-barcode-photos-")
	if err != nil {
		return LibraryPhoto{}, err
	}
	defer os.RemoveAll(dir)

	// Compatible: HEIC, RAW, TIFF … come as JPEG, which the decoder and
	// every web view read.
	photos, err := photokit.Pick(photokit.PickOptions{Limit: 1, Dir: dir, Compatible: true})
	if errors.Is(err, photokit.ErrCancelled) || (err == nil && len(photos) == 0) {
		return LibraryPhoto{}, nil
	}
	if len(photos) == 0 {
		return LibraryPhoto{}, err
	}
	p := photos[0]

	mime := map[string]string{"public.png": "image/png", "public.tiff": "image/tiff"}[p.Type]
	if mime == "" {
		mime = "image/jpeg"
	}

	data, err := os.ReadFile(p.Path)
	if err != nil {
		return LibraryPhoto{}, err
	}
	return LibraryPhoto{
		Name:    p.Name,
		DataURL: "data:" + mime + ";base64," + base64.StdEncoding.EncodeToString(data),
	}, nil
}

// PhotoSaveAvailable reports whether SaveToPhotos works here. Only iOS asks
// for it: the desktop has a save dialog, Android its own gallery bridge.
func (a *BarcodeApp) PhotoSaveAvailable() bool {
	return photokit.CanSave() && runtime.GOOS == "ios"
}

// SaveToPhotos adds a PNG (base64 or data URL) to the photo library as a
// new photo. iOS asks once for "add photos only"; a refusal comes back as
// the error "photos-denied", so the frontend can point to Settings.
func (a *BarcodeApp) SaveToPhotos(pngBase64, name string) error {
	if i := strings.Index(pngBase64, ","); strings.HasPrefix(pngBase64, "data:") && i > 0 {
		pngBase64 = pngBase64[i+1:]
	}
	data, err := base64.StdEncoding.DecodeString(pngBase64)
	if err != nil {
		return err
	}
	dir, err := os.MkdirTemp("", "mlc-barcode-save-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(dir)
	path := filepath.Join(dir, sanitizeFilename(name)+".png")
	if err := os.WriteFile(path, data, 0o600); err != nil {
		return err
	}
	if _, err := photokit.Save(path, photokit.SaveOptions{}); err != nil {
		if errors.Is(err, photokit.ErrDenied) {
			return errors.New("photos-denied")
		}
		return err
	}
	return nil
}
