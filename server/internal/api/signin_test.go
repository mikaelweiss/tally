package api_test

import (
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/mikaelweiss/tally/server/internal/api"
	"github.com/mikaelweiss/tally/server/internal/db"
)

type cloud struct {
	*testHarness
	emails *captureEmailSender
}

func newCloud(t *testing.T) *cloud {
	t.Helper()
	store, err := db.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { store.Close() })
	c := &cloud{testHarness: &testHarness{t: t, store: store, now: time.Date(2026, 12, 9, 12, 0, 0, 0, time.UTC)}, emails: &captureEmailSender{}}
	c.server = api.NewServer(api.Config{Mode: api.ModeCloud, Store: store, EmailSender: c.emails, Clock: func() time.Time { return c.now }})
	return c
}

func (c *cloud) requestCode(email string) (int, string) {
	c.t.Helper()
	status := c.do("POST", "/api/v1/auth/otp/request", "", map[string]any{"email": email}).Code
	return status, c.emails.codes[email]
}

func (c *cloud) verify(email, code string) (int, string) {
	c.t.Helper()
	rec := c.do("POST", "/api/v1/auth/otp/verify", "", map[string]any{"email": email, "code": code})
	token, _ := decodeMap(c.t, rec)["token"].(string)
	return rec.Code, token
}

func (c *cloud) signIn(email string) string {
	c.t.Helper()
	_, code := c.requestCode(email)
	status, token := c.verify(email, code)
	if status != http.StatusOK {
		c.t.Fatalf("sign in %s: %d", email, status)
	}
	return token
}

func wrong(code string) string {
	if code == "000000" {
		return "000001"
	}
	return "000000"
}

func TestAnInviteNeverSignsInToSomeoneElsesAccount(t *testing.T) {
	c := newCloud(t)
	victim := c.signIn("victim@example.com")
	c.do("POST", "/api/v1/workspaces", victim, map[string]any{"name": "Private"})

	attacker := c.signIn("attacker@example.com")
	ws := decodeMap(t, c.do("POST", "/api/v1/workspaces", attacker, map[string]any{"name": "Trap"}))["id"].(string)
	code := decodeMap(t, c.do("POST", "/api/v1/workspaces/"+ws+"/invites", attacker, map[string]any{"role": "member"}))["code"]
	joined := decodeMap(t, c.do("POST", "/api/v1/auth/invite/redeem", "", map[string]any{"code": code, "display_name": "Me", "email": "victim@example.com"}))

	token, _ := joined["token"].(string)
	for _, w := range decodeMap(t, c.do("GET", "/api/v1/workspaces", token, nil))["workspaces"].([]any) {
		if w.(map[string]any)["name"] == "Private" {
			t.Fatal("redeeming an invite with someone's email opened their workspaces")
		}
	}
}

func TestOpeningYourOwnInviteKeepsYourRoleAndTheInvite(t *testing.T) {
	c := newCloud(t)
	admin := c.signIn("admin@example.com")
	ws := decodeMap(t, c.do("POST", "/api/v1/workspaces", admin, map[string]any{"name": "Studio", "owner_name": "Mikael"}))["id"].(string)
	code := decodeMap(t, c.do("POST", "/api/v1/workspaces/"+ws+"/invites", admin, map[string]any{"role": "member"}))["code"]

	invite := map[string]any{"code": code, "display_name": "Dana"}
	if got := c.do("POST", "/api/v1/auth/invite/redeem", admin, invite).Code; got != http.StatusConflict {
		t.Fatalf("an admin redeemed their own invite: %d", got)
	}
	if got := c.do("POST", "/api/v1/workspaces/"+ws+"/invites", admin, map[string]any{"role": "member"}).Code; got != http.StatusCreated {
		t.Fatalf("the admin lost their role: %d", got)
	}
	if got := c.do("POST", "/api/v1/auth/invite/redeem", "", invite).Code; got != http.StatusOK {
		t.Fatalf("the invite was used up: %d", got)
	}
}

func TestSignInCodesCannotBeGuessed(t *testing.T) {
	c := newCloud(t)
	const email = "someone@example.com"

	_, first := c.requestCode(email)
	c.now = c.now.Add(time.Second)
	_, second := c.requestCode(email)
	if first != second {
		if status, _ := c.verify(email, first); status != http.StatusUnauthorized {
			t.Errorf("a replaced code still works: %d", status)
		}
	} else {
		c.verify(email, wrong(second))
	}
	for range 4 {
		c.verify(email, wrong(second))
	}
	if status, _ := c.verify(email, second); status != http.StatusTooManyRequests {
		t.Errorf("the right code after five wrong ones: %d", status)
	}

	for range 3 {
		c.now = c.now.Add(time.Second)
		if status, _ := c.requestCode(email); status != http.StatusOK {
			t.Fatalf("request a code: %d", status)
		}
	}
	if status, _ := c.requestCode(email); status != http.StatusTooManyRequests {
		t.Errorf("a sixth code in an hour: %d", status)
	}
	c.now = c.now.Add(time.Hour + time.Second)
	c.signIn(email)
}

func TestCloudServersCannotBeClaimedWithoutSigningIn(t *testing.T) {
	c := newCloud(t)
	if got := c.do("POST", "/api/v1/auth/bootstrap", "", map[string]any{"display_name": "X", "workspace_name": "Y", "email": "victim@example.com"}).Code; got != http.StatusBadRequest {
		t.Fatalf("bootstrap on a cloud server: %d", got)
	}
}

func TestOneVisitorCannotEmailCodesToEveryone(t *testing.T) {
	c := newCloud(t)
	sent := 0
	ask := func(from string) int {
		sent++
		req := httptest.NewRequest("POST", "/api/v1/auth/otp/request", strings.NewReader(fmt.Sprintf(`{"email":"person%d@example.com"}`, sent)))
		req.Header.Set("CF-Connecting-IP", from)
		rec := httptest.NewRecorder()
		c.server.ServeHTTP(rec, req)
		return rec.Code
	}

	for i := range 20 {
		if got := ask(fmt.Sprintf("2001:db8:1:1::%x", i+1)); got != http.StatusOK {
			t.Fatalf("code %d: %d", i+1, got)
		}
	}
	if got := ask("2001:db8:1:1::ffff"); got != http.StatusTooManyRequests {
		t.Errorf("a new address on the same network got around the limit: %d", got)
	}
	if got := ask("203.0.113.7"); got != http.StatusOK {
		t.Errorf("someone else was blocked: %d", got)
	}
	c.now = c.now.Add(time.Hour + time.Second)
	if got := ask("2001:db8:1:1::1"); got != http.StatusOK {
		t.Errorf("still blocked after an hour: %d", got)
	}
}
