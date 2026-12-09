package main

import (
	"context"
	"flag"
	"log"
	"mime"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
	"time"
)

func main() {
	dirFlag := flag.String("dir", `C:\POS\client\build\web`, "Directorio compilado de Flutter Web")
	portFlag := flag.String("port", "3000", "Puerto HTTP local")
	flag.Parse()

	webDir, err := filepath.Abs(*dirFlag)
	if err != nil {
		log.Fatalf("[FATAL] Directorio invalido: %v", err)
	}
	if _, err := os.Stat(filepath.Join(webDir, "index.html")); err != nil {
		log.Fatalf("[FATAL] No se encontro index.html en %s: %v", webDir, err)
	}

	// Asegurar tipos MIME criticos para Flutter Web, CanvasKit y sqflite WASM
	_ = mime.AddExtensionType(".wasm", "application/wasm")
	_ = mime.AddExtensionType(".js", "application/javascript; charset=utf-8")
	_ = mime.AddExtensionType(".mjs", "application/javascript; charset=utf-8")
	_ = mime.AddExtensionType(".json", "application/json; charset=utf-8")
	_ = mime.AddExtensionType(".css", "text/css; charset=utf-8")
	_ = mime.AddExtensionType(".svg", "image/svg+xml")
	_ = mime.AddExtensionType(".otf", "font/otf")
	_ = mime.AddExtensionType(".ttf", "font/ttf")
	_ = mime.AddExtensionType(".woff2", "font/woff2")

	fileServer := http.FileServer(http.Dir(webDir))

	handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		cleanPath := filepath.Clean(r.URL.Path)
		relPath := strings.TrimPrefix(cleanPath, string(os.PathSeparator))
		fullPath := filepath.Join(webDir, relPath)

		// Evitar que Brave/Chrome sirvan archivos bootstrap viejos desde cache
		lower := strings.ToLower(r.URL.Path)
		if lower == "/" ||
			strings.HasSuffix(lower, ".html") ||
			strings.HasSuffix(lower, "flutter_bootstrap.js") ||
			strings.HasSuffix(lower, "main.dart.js") ||
			strings.HasSuffix(lower, "sqflite_sw.js") ||
			strings.HasSuffix(lower, "manifest.json") ||
			strings.HasSuffix(lower, "version.json") {
			w.Header().Set("Cache-Control", "no-store, no-cache, must-revalidate, max-age=0")
			w.Header().Set("Pragma", "no-cache")
			w.Header().Set("Expires", "0")
		} else {
			w.Header().Set("Cache-Control", "public, max-age=3600")
		}

		// CORS local y aislamiento seguro para workers en localhost
		w.Header().Set("Access-Control-Allow-Origin", "*")

		info, statErr := os.Stat(fullPath)
		if statErr != nil || (info.IsDir() && r.URL.Path != "/") {
			// Fallback SPA solo para rutas sin extension de archivo
			if !strings.Contains(filepath.Base(r.URL.Path), ".") {
				w.Header().Set("Cache-Control", "no-store, no-cache, must-revalidate, max-age=0")
				http.ServeFile(w, r, filepath.Join(webDir, "index.html"))
				return
			}
			http.NotFound(w, r)
			return
		}

		fileServer.ServeHTTP(w, r)
	})

	// Escuchar en IPv4 (127.0.0.1) e IPv6 ([::1]) simultaneamente para que localhost:3000 funcione siempre
	addrs := []string{
		net.JoinHostPort("127.0.0.1", *portFlag),
		net.JoinHostPort("::1", *portFlag),
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	var servers []*http.Server
	var wg sync.WaitGroup

	for _, addr := range addrs {
		ln, err := net.Listen("tcp", addr)
		if err != nil {
			log.Printf("[WARN] No se pudo enlazar en %s: %v", addr, err)
			continue
		}
		srv := &http.Server{
			Handler:           handler,
			ReadHeaderTimeout: 10 * time.Second,
		}
		servers = append(servers, srv)
		wg.Add(1)
		go func(a string, l net.Listener, s *http.Server) {
			defer wg.Done()
			log.Printf("[POS-WEB] Sirviendo %s en http://%s", webDir, a)
			if err := s.Serve(l); err != nil && err != http.ErrServerClosed {
				log.Printf("[ERROR] Servidor en %s detenido: %v", a, err)
			}
		}(addr, ln, srv)
	}

	if len(servers) == 0 {
		log.Fatalf("[FATAL] No se pudo abrir el puerto %s ni en IPv4 ni en IPv6", *portFlag)
	}

	log.Printf("[POS-WEB] Listo en http://localhost:%s", *portFlag)
	<-ctx.Done()

	shutdownCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	for _, srv := range servers {
		_ = srv.Shutdown(shutdownCtx)
	}
	wg.Wait()
}
