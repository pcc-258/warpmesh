package server

import (
	"io/fs"
	"mime"
	"net/http"
	"path"
	"path/filepath"
	"strings"
)

// handleLegacyWorkbenchRedirect keeps old /workbench bookmarks working while
// the Flutter client is served from the site root.
func (s *Server) handleLegacyWorkbenchRedirect(w http.ResponseWriter, r *http.Request) {
	http.Redirect(w, r, "/", http.StatusMovedPermanently)
}

// handleWorkbench serves the built Flutter Web client. Unknown paths fall back
// to index.html so client-side routes survive a hard refresh.
func (s *Server) handleWorkbench(w http.ResponseWriter, r *http.Request) {
	if s.cfg.WorkbenchFS == nil {
		http.Error(w, "workbench web ui not installed", http.StatusNotFound)
		return
	}
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		w.WriteHeader(http.StatusMethodNotAllowed)
		return
	}
	rel := strings.TrimPrefix(r.URL.Path, "/")
	if rel == "" {
		rel = "index.html"
	}
	rel = path.Clean("/" + rel)
	rel = strings.TrimPrefix(rel, "/")
	if !fs.ValidPath(rel) {
		http.NotFound(w, r)
		return
	}
	if rel == "flutter_service_worker.js" {
		// The client no longer ships Flutter's legacy service worker; a stale
		// registration must see a missing script instead of index.html.
		http.NotFound(w, r)
		return
	}
	raw, err := fs.ReadFile(s.cfg.WorkbenchFS, rel)
	if err != nil {
		rel = "index.html"
		raw, err = fs.ReadFile(s.cfg.WorkbenchFS, rel)
		if err != nil {
			http.Error(w, "workbench index.html not found", http.StatusNotFound)
			return
		}
	}
	if ctype := mime.TypeByExtension(filepath.Ext(rel)); ctype != "" {
		w.Header().Set("Content-Type", ctype)
	}
	// The Flutter build filename is stable (main.dart.js), so a long-lived
	// cache serves old UI after deploy. Keep every workbench asset revalidated.
	w.Header().Set("Cache-Control", "no-store, no-cache, must-revalidate")
	w.WriteHeader(http.StatusOK)
	if r.Method == http.MethodHead {
		return
	}
	_, _ = w.Write(raw)
}
