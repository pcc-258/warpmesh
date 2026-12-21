package server

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"strings"
	"time"
)

const (
	defaultGitHubRepo    = "pcc-258/warpmesh"
	defaultGitHubAPIBase = "https://api.github.com"
	defaultGitHubWebBase = "https://github.com"
)

var releaseTagPattern = regexp.MustCompile(`/releases/tag/([^/?#]+)`)

type releaseAsset struct {
	Name               string `json:"name"`
	BrowserDownloadURL string `json:"browser_download_url"`
	Size               int64  `json:"size"`
}

type releasePayload struct {
	TagName string         `json:"tag_name"`
	Name    string         `json:"name"`
	Body    string         `json:"body"`
	HTMLURL string         `json:"html_url"`
	Assets  []releaseAsset `json:"assets"`
}

// handleLatestRelease proxies GitHub's "latest release" lookup so Flutter Web
// does not hit GitHub API's per-IP rate limit (and works without CORS). The
// release source remains GitHub Releases; only the lookup is cached here.
func (s *Server) handleLatestRelease(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		w.WriteHeader(http.StatusMethodNotAllowed)
		return
	}
	raw, status := s.latestReleaseJSON()
	if status != http.StatusOK {
		writeJSON(w, status, map[string]any{"error": latestReleaseError(status)})
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(http.StatusOK)
	if r.Method != http.MethodHead {
		_, _ = w.Write(raw)
	}
}

func latestReleaseError(status int) string {
	if status == http.StatusNotFound {
		return "no GitHub Release has been published yet"
	}
	return "GitHub Releases lookup failed"
}

func (s *Server) latestReleaseJSON() ([]byte, int) {
	s.releaseMu.Lock()
	defer s.releaseMu.Unlock()
	if len(s.releaseRaw) > 0 && time.Since(s.releaseAt) < 5*time.Minute {
		return s.releaseRaw, http.StatusOK
	}
	repo := strings.TrimSpace(s.cfg.GitHubRepo)
	if repo == "" {
		repo = defaultGitHubRepo
	}
	apiBase := strings.TrimRight(s.cfg.GitHubAPIBase, "/")
	if apiBase == "" {
		apiBase = defaultGitHubAPIBase
	}
	webBase := strings.TrimRight(s.cfg.GitHubWebBase, "/")
	if webBase == "" {
		webBase = defaultGitHubWebBase
	}

	payload, status := fetchReleaseFromAPI(apiBase, repo)
	if status != http.StatusOK {
		payload, status = fetchReleaseFromRedirect(webBase, repo)
	}
	if status != http.StatusOK {
		s.releaseErr = status
		return nil, status
	}
	raw, err := json.Marshal(payload)
	if err != nil {
		return nil, http.StatusInternalServerError
	}
	s.releaseRaw = raw
	s.releaseAt = time.Now()
	s.releaseErr = status
	return raw, http.StatusOK
}

func fetchReleaseFromAPI(apiBase, repo string) (releasePayload, int) {
	client := &http.Client{Timeout: 10 * time.Second}
	req, err := http.NewRequest(http.MethodGet, apiBase+"/repos/"+repo+"/releases/latest", nil)
	if err != nil {
		return releasePayload{}, http.StatusBadGateway
	}
	req.Header.Set("Accept", "application/vnd.github+json")
	req.Header.Set("User-Agent", "warpmesh-server")
	resp, err := client.Do(req)
	if err != nil {
		return releasePayload{}, http.StatusBadGateway
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode == http.StatusNotFound {
		return releasePayload{}, http.StatusNotFound
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return releasePayload{}, http.StatusBadGateway
	}
	var payload releasePayload
	if err := json.NewDecoder(io.LimitReader(resp.Body, 1<<20)).Decode(&payload); err != nil || payload.TagName == "" {
		return releasePayload{}, http.StatusBadGateway
	}
	if payload.HTMLURL == "" {
		payload.HTMLURL = "https://github.com/" + repo + "/releases/tag/" + url.PathEscape(payload.TagName)
	}
	return payload, http.StatusOK
}

func fetchReleaseFromRedirect(webBase, repo string) (releasePayload, int) {
	client := &http.Client{
		Timeout: 10 * time.Second,
		CheckRedirect: func(req *http.Request, via []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	req, err := http.NewRequest(http.MethodGet, webBase+"/"+repo+"/releases/latest", nil)
	if err != nil {
		return releasePayload{}, http.StatusBadGateway
	}
	req.Header.Set("User-Agent", "warpmesh-server")
	resp, err := client.Do(req)
	if err != nil {
		return releasePayload{}, http.StatusBadGateway
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode == http.StatusNotFound {
		return releasePayload{}, http.StatusNotFound
	}
	location := resp.Header.Get("Location")
	match := releaseTagPattern.FindStringSubmatch(location)
	if len(match) != 2 {
		// GitHub redirects /releases/latest to /releases when no release has
		// been published yet.
		if strings.HasSuffix(strings.TrimRight(location, "/"), "/releases") {
			return releasePayload{}, http.StatusNotFound
		}
		return releasePayload{}, http.StatusBadGateway
	}
	tag, err := url.PathUnescape(match[1])
	if err != nil || strings.TrimSpace(tag) == "" {
		return releasePayload{}, http.StatusBadGateway
	}
	assetBase := fmt.Sprintf("%s/%s/releases/download/%s/", webBase, repo, url.PathEscape(tag))
	return releasePayload{
		TagName: tag,
		Name:    tag,
		Body:    "",
		HTMLURL: fmt.Sprintf("%s/%s/releases/tag/%s", webBase, repo, url.PathEscape(tag)),
		Assets: []releaseAsset{
			{Name: "warpmesh-workbench-android.apk", BrowserDownloadURL: assetBase + "warpmesh-workbench-android.apk"},
			{Name: "warpmesh-workbench-android.apk.sha256", BrowserDownloadURL: assetBase + "warpmesh-workbench-android.apk.sha256"},
		},
	}, http.StatusOK
}
