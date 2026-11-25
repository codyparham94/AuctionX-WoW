// AuctionX Desktop: a read-only window onto the AuctionX addon's data
// (SavedVariables), TSM's AppData and BootyBay Broker's last scan.
//
//	axapp.exe                 open the window
//	axapp.exe -serve :8765    no window, serve the page for a browser
//	axapp.exe -wow D:\...     use this WoW _forever_ folder
package main

import (
	"embed"
	"encoding/json"
	"flag"
	"io/fs"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"sync"

	webview2 "github.com/jchv/go-webview2"
)

//go:embed web
var web embed.FS

func main() {
	serve := flag.String("serve", "", "serve on this address without a window")
	wow := flag.String("wow", "", "WoW _forever_ folder (default: whichever install has the newest AuctionX data)")
	flag.Parse()

	var mu sync.Mutex
	var cacheStamp string
	var cache []byte
	mux := http.NewServeMux()
	page, _ := fs.Sub(web, "web")
	mux.Handle("/", http.FileServer(http.FS(page)))
	mux.HandleFunc("/stamp", func(w http.ResponseWriter, r *http.Request) {
		src, err := findSources(*wow)
		if err != nil {
			http.Error(w, err.Error(), 404)
			return
		}
		w.Write([]byte(src.stamp()))
	})
	mux.HandleFunc("/data.json", func(w http.ResponseWriter, r *http.Request) {
		src, err := findSources(*wow)
		if err != nil {
			http.Error(w, err.Error(), 404)
			return
		}
		mu.Lock()
		defer mu.Unlock()
		if st := src.stamp(); st != cacheStamp {
			d, err := load(src)
			if err != nil { // WoW may be mid-write: keep the last good copy
				if cache == nil {
					http.Error(w, err.Error(), 500)
					return
				}
			} else {
				cache, _ = json.Marshal(d)
				cacheStamp = st
			}
		}
		w.Header().Set("Content-Type", "application/json")
		w.Write(cache)
	})

	addr := *serve
	if addr == "" {
		addr = "127.0.0.1:0"
	}
	ln, err := net.Listen("tcp", addr)
	if err != nil {
		log.Fatal(err)
	}
	if *serve != "" {
		log.Printf("serving on http://%s", ln.Addr())
		log.Fatal(http.Serve(ln, mux))
	}
	go http.Serve(ln, mux)

	dataDir := filepath.Join(os.Getenv("LOCALAPPDATA"), "AuctionXDesktop")
	w := webview2.NewWithOptions(webview2.WebViewOptions{
		DataPath:      dataDir,
		AutoFocus:     true,
		WindowOptions: webview2.WindowOptions{Title: "AuctionX", Width: 1400, Height: 860, Center: true},
	})
	if w == nil {
		log.Fatal("WebView2 runtime not found: install it from https://developer.microsoft.com/microsoft-edge/webview2/")
	}
	defer w.Destroy()
	setWindowIcon(uintptr(w.Window()))
	w.Navigate("http://" + ln.Addr().String() + "/")
	w.Run()
}
