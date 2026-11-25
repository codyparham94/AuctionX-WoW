package main

// Window and taskbar icon from the embedded icon.ico (no resource compiler needed).
// The desktop shortcut points at icon.ico next to the exe for the Explorer icon.

import (
	_ "embed"
	"encoding/binary"
	"unsafe"

	"golang.org/x/sys/windows"
)

//go:embed icon.ico
var iconICO []byte

var (
	user32      = windows.NewLazySystemDLL("user32.dll")
	createIcon  = user32.NewProc("CreateIconFromResourceEx")
	sendMessage = user32.NewProc("SendMessageW")
)

// iconImage returns the ICO entry closest to size (PNG or DIB bytes).
func iconImage(size int) []byte {
	if len(iconICO) < 6 {
		return nil
	}
	n := int(binary.LittleEndian.Uint16(iconICO[4:]))
	var best []byte
	bestDiff := 1 << 30
	for i := 0; i < n; i++ {
		e := iconICO[6+16*i:]
		w := int(e[0])
		if w == 0 {
			w = 256
		}
		sz, off := binary.LittleEndian.Uint32(e[8:]), binary.LittleEndian.Uint32(e[12:])
		if int(off+sz) > len(iconICO) {
			continue
		}
		if d := abs(w - size); d < bestDiff {
			best, bestDiff = iconICO[off:off+sz], d
		}
	}
	return best
}

func abs(x int) int {
	if x < 0 {
		return -x
	}
	return x
}

// setWindowIcon sets the big (taskbar, alt-tab) and small (title bar) icons.
func setWindowIcon(hwnd uintptr) {
	const wmSetIcon = 0x0080
	for kind, size := range map[uintptr]int{1: 48, 0: 16} { // ICON_BIG, ICON_SMALL
		img := iconImage(size)
		if img == nil {
			continue
		}
		h, _, _ := createIcon.Call(uintptr(unsafe.Pointer(&img[0])), uintptr(len(img)), 1, 0x00030000, uintptr(size), uintptr(size), 0)
		if h != 0 {
			sendMessage.Call(hwnd, wmSetIcon, kind, h)
		}
	}
}
