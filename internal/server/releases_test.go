package server

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func newReleaseTestServer(t *testing.T, apiHandler, webHandler http.Handler) *Server {
	t.Helper()
	api := httptest.NewServer(apiHandler)
	web := httptest.NewServer(webHandler)
	t.Cleanup(api.Close)
	t.Cleanup(web.Close)
	srv, err := NewServer(Config{
		AdminToken:    "admin-token",
		DataDir:       t.TempDir(),
		GitHubRepo:    "pcc-258/warpmesh",
		GitHubAPIBase: api.URL,
		GitHubWebBase: web.URL,
	})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = srv.Close() })
	return srv
}

func TestLatestReleaseProxiesGitHubAPI(t *testing.T) {
	srv := newReleaseTestServer(t,
		http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			_ = json.NewEncoder(w).Encode(map[string]any{
				"tag_name": "v1.2.3",
				"name":     "v1.2.3",
				"html_url": "https://github.com/pcc-258/warpmesh/releases/tag/v1.2.3",
				"assets": []map[string]any{{
					"name":                 "warpmesh-workbench-android.apk",
					"browser_download_url": "https://github.com/pcc-258/warpmesh/releases/download/v1.2.3/warpmesh-workbench-android.apk",
					"size":                 12345,
				}},
			})
		}),
		http.NotFoundHandler(),
	)
	req := httptest.NewRequest(http.MethodGet, "/api/latest-release", nil)
	rec := httptest.NewRecorder()
	srv.Handler().ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, body=%s", rec.Code, rec.Body.String())
	}
	var got releasePayload
	if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
		t.Fatal(err)
	}
	if got.TagName != "v1.2.3" || len(got.Assets) != 1 || got.Assets[0].Size != 12345 {
		t.Fatalf("unexpected payload: %+v", got)
	}
}

func TestLatestReleaseFallsBackWhenAPIRateLimited(t *testing.T) {
	srv := newReleaseTestServer(t,
		http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			http.Error(w, "rate limited", http.StatusForbidden)
		}),
		http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if r.URL.Path == "/pcc-258/warpmesh/releases/latest" {
				http.Redirect(w, r, "/pcc-258/warpmesh/releases/tag/v2.0.0", http.StatusFound)
				return
			}
			http.NotFound(w, r)
		}),
	)
	req := httptest.NewRequest(http.MethodGet, "/api/latest-release", nil)
	rec := httptest.NewRecorder()
	srv.Handler().ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, body=%s", rec.Code, rec.Body.String())
	}
	var got releasePayload
	if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
		t.Fatal(err)
	}
	if got.TagName != "v2.0.0" || len(got.Assets) < 1 || got.Assets[0].Name != "warpmesh-workbench-android.apk" {
		t.Fatalf("unexpected fallback payload: %+v", got)
	}
}

func TestLatestReleaseReportsMissingRelease(t *testing.T) {
	srv := newReleaseTestServer(t,
		http.NotFoundHandler(),
		http.NotFoundHandler(),
	)
	req := httptest.NewRequest(http.MethodGet, "/api/latest-release", nil)
	rec := httptest.NewRecorder()
	srv.Handler().ServeHTTP(rec, req)
	if rec.Code != http.StatusNotFound {
		t.Fatalf("status = %d, want 404", rec.Code)
	}
}
