package api_test

import (
	"bufio"
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/mikaelweiss/tally/server/internal/api"
	"github.com/mikaelweiss/tally/server/internal/db"
	"github.com/mikaelweiss/tally/server/web"
)

type captureEmailSender struct {
	mu    sync.Mutex
	codes map[string]string
}

func (c *captureEmailSender) SendOTP(_ context.Context, email, code string) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.codes == nil {
		c.codes = map[string]string{}
	}
	c.codes[email] = code
	return nil
}

func TestCloudOTPFlowAndSSEWakeup(t *testing.T) {
	store, err := db.Open(":memory:")
	if err != nil {
		t.Fatalf("open memory db: %v", err)
	}
	defer store.Close()

	emails := &captureEmailSender{}
	srv := api.NewServer(api.Config{
		Mode:        api.ModeCloud,
		Version:     "0.1.0-cloud",
		Store:       store,
		EmailSender: emails,
		LandingFS:   web.FS,
	})
	ts := httptest.NewServer(srv)
	defer ts.Close()

	// Landing page is served in cloud mode.
	resp, err := http.Get(ts.URL + "/")
	if err != nil || resp.StatusCode != http.StatusOK {
		t.Fatalf("landing page failed: err=%v status=%v", err, resp)
	}
	_ = resp.Body.Close()

	// Request & verify OTP.
	reqBody := strings.NewReader(`{"email":"mikael@weisssolutions.org"}`)
	resp, err = http.Post(ts.URL+"/api/v1/auth/otp/request", "application/json", reqBody)
	if err != nil || resp.StatusCode != http.StatusOK {
		t.Fatalf("otp request failed: %v %v", err, resp)
	}
	_ = resp.Body.Close()

	emails.mu.Lock()
	code := emails.codes["mikael@weisssolutions.org"]
	emails.mu.Unlock()
	if len(code) != 6 {
		t.Fatalf("expected 6-digit OTP, got %q", code)
	}

	h := &testHarness{t: t, store: store, server: srv, now: time.Now().UTC()}
	verRec := h.do("POST", "/api/v1/auth/otp/verify", "", map[string]any{
		"email": "mikael@weisssolutions.org", "code": code, "display_name": "Mikael",
	})
	if verRec.Code != http.StatusOK {
		t.Fatalf("otp verify failed: %d %s", verRec.Code, verRec.Body.String())
	}
	token := decodeMap(t, verRec)["token"].(string)

	// Reusing the same OTP must be rejected.
	if replay := h.do("POST", "/api/v1/auth/otp/verify", "", map[string]any{
		"email": "mikael@weisssolutions.org", "code": code,
	}); replay.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 on OTP reuse, got %d", replay.Code)
	}

	wsID := decodeMap(t, h.do("POST", "/api/v1/workspaces", token, map[string]any{"name": "Weiss Solutions"}))["id"].(string)

	// Subscribe to SSE /events and verify a client write wakes the stream with the new sync_seq.
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	sseReq, _ := http.NewRequestWithContext(ctx, "GET", ts.URL+"/api/v1/workspaces/"+wsID+"/events", nil)
	sseReq.Header.Set("Authorization", "Bearer "+token)
	sseResp, err := http.DefaultClient.Do(sseReq)
	if err != nil {
		t.Fatalf("sse connect failed: %v", err)
	}
	defer sseResp.Body.Close()

	reader := bufio.NewReader(sseResp.Body)
	initialDone := make(chan struct{})
	nextData := make(chan string, 1)
	go func() {
		seenInitial := false
		for {
			line, err := reader.ReadString('\n')
			if err != nil {
				return
			}
			if strings.HasPrefix(line, "data: ") {
				if !seenInitial {
					seenInitial = true
					close(initialDone)
				} else {
					nextData <- strings.TrimSpace(line)
					return
				}
			}
		}
	}()

	<-initialDone
	h.do("POST", "/api/v1/workspaces/"+wsID+"/clients", token, map[string]any{"name": "Northstar"})

	select {
	case data := <-nextData:
		if data != `data: {"seq":2}` {
			t.Fatalf("expected seq 2 wakeup, got %q", data)
		}
	case <-ctx.Done():
		t.Fatal("timed out waiting for SSE sync wakeup")
	}
}
