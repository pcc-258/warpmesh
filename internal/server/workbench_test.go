package server

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"testing/fstest"
)

func TestWorkbenchServesFlutterBuildAndFallback(t *testing.T) {
	s := &Server{cfg: Config{WorkbenchFS: fstest.MapFS{
		"index.html":          &fstest.MapFile{Data: []byte("<html>workbench</html>")},
		"assets/main.dart.js": &fstest.MapFile{Data: []byte("console.log('ok')")},
	}}}
	for _, target := range []string{"/workbench/", "/workbench/assets/main.dart.js", "/workbench/settings"} {
		rec := httptest.NewRecorder()
		req := httptest.NewRequest(http.MethodGet, target, nil)
		s.handleWorkbench(rec, req)
		if rec.Code != http.StatusOK {
			t.Fatalf("%s status = %d", target, rec.Code)
		}
	}
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, "/workbench/settings", nil)
	s.handleWorkbench(rec, req)
	if !strings.Contains(rec.Body.String(), "workbench") {
		t.Fatalf("fallback body = %q", rec.Body.String())
	}
	if ct := rec.Header().Get("Content-Type"); !strings.HasPrefix(ct, "text/html") {
		t.Fatalf("fallback content type = %q", ct)
	}
}

func TestWorkbenchDisabledWithoutFS(t *testing.T) {
	s := &Server{cfg: Config{}}
	rec := httptest.NewRecorder()
	s.handleWorkbench(rec, httptest.NewRequest(http.MethodGet, "/workbench/", nil))
	if rec.Code != http.StatusNotFound {
		t.Fatalf("status = %d, want 404", rec.Code)
	}
}

func TestWorkbenchRejectsUnsupportedMethod(t *testing.T) {
	s := &Server{cfg: Config{WorkbenchFS: fstest.MapFS{"index.html": &fstest.MapFile{Data: []byte("x")}}}}
	rec := httptest.NewRecorder()
	s.handleWorkbench(rec, httptest.NewRequest(http.MethodPost, "/workbench/", nil))
	if rec.Code != http.StatusMethodNotAllowed {
		t.Fatalf("status = %d, want 405", rec.Code)
	}
}
