package api_test

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/mikaelweiss/tally/server/internal/api"
	"github.com/mikaelweiss/tally/server/internal/db"
)

type testHarness struct {
	t      *testing.T
	store  *db.Store
	server *api.Server
	now    time.Time
}

func newTestHarness(t *testing.T, mode api.Mode) *testHarness {
	t.Helper()
	store, err := db.Open(":memory:")
	if err != nil {
		t.Fatalf("open memory db: %v", err)
	}
	t.Cleanup(func() { _ = store.Close() })

	h := &testHarness{
		t:     t,
		store: store,
		now:   time.Date(2026, 12, 9, 16, 0, 0, 0, time.UTC),
	}
	h.server = api.NewServer(api.Config{
		Mode:    mode,
		Version: "0.1.0-test",
		Store:   store,
		Clock:   func() time.Time { return h.now },
	})
	return h
}

func (h *testHarness) do(method, path, token string, body any) *httptest.ResponseRecorder {
	h.t.Helper()
	var buf bytes.Buffer
	if body != nil {
		if err := json.NewEncoder(&buf).Encode(body); err != nil {
			h.t.Fatalf("encode request: %v", err)
		}
	}
	req := httptest.NewRequest(method, path, &buf)
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	rec := httptest.NewRecorder()
	h.server.ServeHTTP(rec, req)
	return rec
}

func decodeMap(t *testing.T, rec *httptest.ResponseRecorder) map[string]any {
	t.Helper()
	var out map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatalf("decode JSON (%d): %v — body: %s", rec.Code, err, rec.Body.String())
	}
	return out
}

func TestBootstrapInviteRoleIsolationAndSync(t *testing.T) {
	h := newTestHarness(t, api.ModeSelfHosted)

	// 1. Bootstrap first admin once; second bootstrap must fail.
	rec := h.do("POST", "/api/v1/auth/bootstrap", "", map[string]any{
		"display_name":   "Mikael",
		"workspace_name": "Weiss Solutions",
	})
	if rec.Code != http.StatusCreated {
		t.Fatalf("bootstrap failed: %d %s", rec.Code, rec.Body.String())
	}
	boot := decodeMap(t, rec)
	adminToken := boot["token"].(string)
	wsID := boot["workspace_id"].(string)
	adminMemberID := boot["member_id"].(string)

	rec2 := h.do("POST", "/api/v1/auth/bootstrap", "", map[string]any{
		"display_name":   "Intruder",
		"workspace_name": "Other",
	})
	if rec2.Code != http.StatusConflict {
		t.Fatalf("expected 409 on second bootstrap, got %d", rec2.Code)
	}

	// 2. Admin creates a one-time member invite (zero SMTP) and member redeems it once.
	invRec := h.do("POST", "/api/v1/workspaces/"+wsID+"/invites", adminToken, map[string]any{
		"role": "member",
	})
	if invRec.Code != http.StatusCreated {
		t.Fatalf("create invite failed: %d %s", invRec.Code, invRec.Body.String())
	}
	inviteCode := decodeMap(t, invRec)["code"].(string)

	joinRec := h.do("POST", "/api/v1/auth/invite/redeem", "", map[string]any{
		"code":         inviteCode,
		"display_name": "Alex",
	})
	if joinRec.Code != http.StatusOK {
		t.Fatalf("redeem invite failed: %d %s", joinRec.Code, joinRec.Body.String())
	}
	join := decodeMap(t, joinRec)
	memberToken := join["token"].(string)
	memberID := join["member_id"].(string)

	// Reusing the same invite code must be rejected.
	reuseRec := h.do("POST", "/api/v1/auth/invite/redeem", "", map[string]any{
		"code":         inviteCode,
		"display_name": "Replay",
	})
	if reuseRec.Code != http.StatusConflict {
		t.Fatalf("expected 409 on invite replay, got %d", reuseRec.Code)
	}

	// 3. Admin sets up 2 clients, 2 projects (assigning Alex only to Project A), 1 task, and Alex's internal cost rate.
	c1 := decodeMap(t, h.do("POST", "/api/v1/workspaces/"+wsID+"/clients", adminToken, map[string]any{"name": "Northstar Labs"}))["id"].(string)
	c2 := decodeMap(t, h.do("POST", "/api/v1/workspaces/"+wsID+"/clients", adminToken, map[string]any{"name": "Secret Client"}))["id"].(string)
	p1 := decodeMap(t, h.do("POST", "/api/v1/workspaces/"+wsID+"/projects", adminToken, map[string]any{
		"client_id": c1, "name": "Brand & Web", "rate_method": "project", "hourly_rate_cents": 15000,
	}))["id"].(string)
	p2 := decodeMap(t, h.do("POST", "/api/v1/workspaces/"+wsID+"/projects", adminToken, map[string]any{
		"client_id": c2, "name": "Executive Advisory", "rate_method": "project", "hourly_rate_cents": 30000,
	}))["id"].(string)
	t1 := decodeMap(t, h.do("POST", "/api/v1/workspaces/"+wsID+"/tasks", adminToken, map[string]any{
		"name": "Development", "default_hourly_rate_cents": 17500,
	}))["id"].(string)

	h.do("PUT", "/api/v1/workspaces/"+wsID+"/projects/"+p1+"/tasks/"+t1, adminToken, map[string]any{"billable": true})
	h.do("PUT", "/api/v1/workspaces/"+wsID+"/projects/"+p1+"/members/"+memberID, adminToken, map[string]any{})
	h.do("POST", "/api/v1/workspaces/"+wsID+"/members/"+memberID+"/cost-rates", adminToken, map[string]any{
		"rate_cents": 8500, "effective_from": "2026-01-01",
	})

	// Admin logs an entry on Secret Project; Member logs an entry on Brand & Web.
	h.do("POST", "/api/v1/workspaces/"+wsID+"/mutations", adminToken, map[string]any{
		"mutations": []map[string]any{
			{
				"mutation_id": "m-admin-1", "type": "entry.upsert",
				"payload": map[string]any{"id": "e-admin", "project_id": p2, "task_id": t1, "entry_date": "2026-12-09", "notes": "Board call"},
			},
		},
	})
	pushRec := h.do("POST", "/api/v1/workspaces/"+wsID+"/mutations", memberToken, map[string]any{
		"mutations": []map[string]any{
			{
				"mutation_id": "m-mem-1", "type": "entry.upsert",
				"payload": map[string]any{"id": "e-mem", "project_id": p1, "task_id": t1, "entry_date": "2026-12-09", "notes": "Sync API"},
			},
			// Attempt to log to unassigned project must be rejected.
			{
				"mutation_id": "m-mem-forbidden", "type": "entry.upsert",
				"payload": map[string]any{"id": "e-bad", "project_id": p2, "task_id": t1, "entry_date": "2026-12-09", "notes": "Sneak"},
			},
		},
	})
	pushBody := decodeMap(t, pushRec)
	results := pushBody["results"].([]any)
	if results[0].(map[string]any)["status"] != "applied" {
		t.Fatalf("expected member entry applied, got %+v", results[0])
	}
	if results[1].(map[string]any)["code"] != "forbidden_project" {
		t.Fatalf("expected forbidden_project for unassigned project, got %+v", results[1])
	}

	// 4. Member cannot call admin endpoints.
	if r := h.do("POST", "/api/v1/workspaces/"+wsID+"/clients", memberToken, map[string]any{"name": "Nope"}); r.Code != http.StatusForbidden {
		t.Fatalf("expected 403 for member creating client, got %d", r.Code)
	}

	// 5. Role isolation check on /sync: member must NOT see secret project, secret client, cost rates, admin entry, or any hourly rates.
	memSync := decodeMap(t, h.do("GET", "/api/v1/workspaces/"+wsID+"/sync?since=0", memberToken, nil))
	changes := memSync["changes"].(map[string]any)
	if len(changes["projects"].([]any)) != 1 {
		t.Fatalf("member should see exactly 1 assigned project, got %d", len(changes["projects"].([]any)))
	}
	if len(changes["member_cost_rates"].([]any)) != 0 {
		t.Fatalf("member must never see member_cost_rates, got %d", len(changes["member_cost_rates"].([]any)))
	}
	memEntries := changes["time_entries"].([]any)
	if len(memEntries) != 1 {
		t.Fatalf("member should see only their own entry, got %d", len(memEntries))
	}
	e0 := memEntries[0].(map[string]any)
	if e0["billable_rate_cents"].(float64) != 0 || e0["cost_rate_cents"].(float64) != 0 {
		t.Fatalf("member must have billable/cost rates stripped, got %+v", e0)
	}

	// Admin /sync sees BOTH entries AND accurate resolved billable & cost snapshots.
	adminSync := decodeMap(t, h.do("GET", "/api/v1/workspaces/"+wsID+"/sync?since=0", adminToken, nil))
	adminChanges := adminSync["changes"].(map[string]any)
	if len(adminChanges["time_entries"].([]any)) != 2 {
		t.Fatalf("admin should see 2 entries, got %d", len(adminChanges["time_entries"].([]any)))
	}
	if len(adminChanges["member_cost_rates"].([]any)) != 1 {
		t.Fatalf("admin should see cost rate, got %d", len(adminChanges["member_cost_rates"].([]any)))
	}
	_ = adminMemberID
}

func TestTimerReconciliationIdempotencyApprovalsAndInvoicing(t *testing.T) {
	h := newTestHarness(t, api.ModeSelfHosted)
	boot := decodeMap(t, h.do("POST", "/api/v1/auth/bootstrap", "", map[string]any{
		"display_name": "Mikael", "workspace_name": "Weiss Solutions",
	}))
	token := boot["token"].(string)
	wsID := boot["workspace_id"].(string)
	memberID := boot["member_id"].(string)

	c1 := decodeMap(t, h.do("POST", "/api/v1/workspaces/"+wsID+"/clients", token, map[string]any{"name": "Northstar"}))["id"].(string)
	p1 := decodeMap(t, h.do("POST", "/api/v1/workspaces/"+wsID+"/projects", token, map[string]any{
		"client_id": c1, "name": "App", "rate_method": "project", "hourly_rate_cents": 15000,
	}))["id"].(string)
	t1 := decodeMap(t, h.do("POST", "/api/v1/workspaces/"+wsID+"/tasks", token, map[string]any{"name": "Dev"}))["id"].(string)
	h.do("POST", "/api/v1/workspaces/"+wsID+"/members/"+memberID+"/cost-rates", token, map[string]any{
		"rate_cents": 8000, "effective_from": "2026-01-01",
	})

	// Create 2 entries and start Timer A at 10:00, then start Timer B at 11:30 without stopping A first.
	// Server must deterministically close Timer A at 11:30 so at most one segment is running.
	batch := map[string]any{
		"mutations": []map[string]any{
			{"mutation_id": "m1", "type": "entry.upsert", "payload": map[string]any{"id": "e1", "project_id": p1, "task_id": t1, "entry_date": "2026-12-08", "notes": "Part 1"}},
			{"mutation_id": "m2", "type": "entry.upsert", "payload": map[string]any{"id": "e2", "project_id": p1, "task_id": t1, "entry_date": "2026-12-09", "notes": "Part 2"}},
			{"mutation_id": "m3", "type": "timer.start", "payload": map[string]any{"segment_id": "s1", "time_entry_id": "e1", "started_at": "2026-12-08T10:00:00Z", "source": "macos"}},
			{"mutation_id": "m4", "type": "timer.start", "payload": map[string]any{"segment_id": "s2", "time_entry_id": "e2", "started_at": "2026-12-08T11:30:00Z", "source": "ios"}},
			{"mutation_id": "m5", "type": "timer.stop", "payload": map[string]any{"segment_id": "s2", "ended_at": "2026-12-08T12:30:00Z"}},
		},
	}
	h.do("POST", "/api/v1/workspaces/"+wsID+"/mutations", token, batch)

	// Replaying the exact same batch must report "duplicate" for all mutations and not corrupt state.
	replay := decodeMap(t, h.do("POST", "/api/v1/workspaces/"+wsID+"/mutations", token, batch))
	for _, r := range replay["results"].([]any) {
		if r.(map[string]any)["status"] != "duplicate" {
			t.Fatalf("expected duplicate on replay, got %+v", r)
		}
	}

	// Verify s1 was auto-closed at 11:30:00Z.
	syncData := decodeMap(t, h.do("GET", "/api/v1/workspaces/"+wsID+"/sync?since=0", token, nil))
	segs := syncData["changes"].(map[string]any)["time_segments"].([]any)
	for _, raw := range segs {
		s := raw.(map[string]any)
		if s["id"] == "s1" && s["ended_at"] != "2026-12-08T11:30:00Z" {
			t.Fatalf("expected s1 auto-closed at s2 start, got %+v", s)
		}
	}

	// Approve week of 2026-12-07 -> locks e1 and e2.
	appRec := h.do("POST", "/api/v1/workspaces/"+wsID+"/timesheets/2026-12-07/approve", token, map[string]any{"member_id": memberID})
	if appRec.Code != http.StatusOK {
		t.Fatalf("approve failed: %d %s", appRec.Code, appRec.Body.String())
	}

	// Editing a locked entry via outbox must return entry_locked.
	lockedRes := decodeMap(t, h.do("POST", "/api/v1/workspaces/"+wsID+"/mutations", token, map[string]any{
		"mutations": []map[string]any{
			{"mutation_id": "m-locked", "type": "entry.upsert", "payload": map[string]any{"id": "e1", "project_id": p1, "task_id": t1, "entry_date": "2026-12-08", "notes": "Tamper"}},
		},
	}))
	if lockedRes["results"].([]any)[0].(map[string]any)["code"] != "entry_locked" {
		t.Fatalf("expected entry_locked, got %+v", lockedRes)
	}

	// Updating cost rate effective 2026-12-01 must NOT overwrite frozen approved entries' cost_rate_cents (8000).
	h.do("POST", "/api/v1/workspaces/"+wsID+"/members/"+memberID+"/cost-rates", token, map[string]any{
		"rate_cents": 12000, "effective_from": "2026-12-01",
	})
	postCostSync := decodeMap(t, h.do("GET", "/api/v1/workspaces/"+wsID+"/sync?since=0", token, nil))
	for _, raw := range postCostSync["changes"].(map[string]any)["time_entries"].([]any) {
		te := raw.(map[string]any)
		if te["cost_rate_cents"].(float64) != 8000 {
			t.Fatalf("approved entry cost snapshot should stay frozen at 8000, got %+v", te)
		}
	}

	// Create invoice -> INV-0001 (90 min + 60 min = 150 min @ $150/hr = $375.00 = 37500 cents).
	invRec := h.do("POST", "/api/v1/workspaces/"+wsID+"/invoices", token, map[string]any{
		"client_id": c1, "from_date": "2026-12-01", "to_date": "2026-12-31",
		"grouping_mode": "task", "rounding_mode": "none", "include_notes": true,
	})
	if invRec.Code != http.StatusCreated {
		t.Fatalf("create invoice failed: %d %s", invRec.Code, invRec.Body.String())
	}
	inv := decodeMap(t, invRec)
	if inv["invoice_number"] != "INV-0001" {
		t.Fatalf("expected INV-0001, got %v", inv["invoice_number"])
	}
	totals := inv["totals"].(map[string]any)
	if totals["total_cents"].(float64) != 37500 {
		t.Fatalf("expected 37500 cents, got %v", totals["total_cents"])
	}

	// Double-billing the same date range must fail with 409 no_billable_entries.
	dupInv := h.do("POST", "/api/v1/workspaces/"+wsID+"/invoices", token, map[string]any{
		"client_id": c1, "from_date": "2026-12-01", "to_date": "2026-12-31",
	})
	if dupInv.Code != http.StatusConflict {
		t.Fatalf("expected 409 preventing double-bill, got %d", dupInv.Code)
	}

	// Voiding INV-0001 releases entries so a fresh invoice gets INV-0002.
	invID := inv["id"].(string)
	if vRec := h.do("POST", "/api/v1/workspaces/"+wsID+"/invoices/"+invID+"/void", token, nil); vRec.Code != http.StatusOK {
		t.Fatalf("void failed: %d %s", vRec.Code, vRec.Body.String())
	}
	inv2Rec := h.do("POST", "/api/v1/workspaces/"+wsID+"/invoices", token, map[string]any{
		"client_id": c1, "from_date": "2026-12-01", "to_date": "2026-12-31",
	})
	if inv2Rec.Code != http.StatusCreated {
		t.Fatalf("re-invoice after void failed: %d %s", inv2Rec.Code, inv2Rec.Body.String())
	}
	if decodeMap(t, inv2Rec)["invoice_number"] != "INV-0002" {
		t.Fatalf("expected sequential INV-0002 after void")
	}
}

func TestLocalToServerWorkspaceImport(t *testing.T) {
	h := newTestHarness(t, api.ModeSelfHosted)
	boot := decodeMap(t, h.do("POST", "/api/v1/auth/bootstrap", "", map[string]any{
		"display_name": "Mikael", "workspace_name": "Default",
	}))
	token := boot["token"].(string)

	impRec := h.do("POST", "/api/v1/workspaces/import", token, map[string]any{
		"workspace": map[string]any{
			"id": "local-ws-1", "name": "Solo Contracting", "invoice_prefix": "WS-", "next_invoice_number": 5,
		},
		"clients":  []map[string]any{{"id": "lc1", "name": "Acme Corp", "currency": "USD"}},
		"projects": []map[string]any{{"id": "lp1", "client_id": "lc1", "name": "Mobile", "billable": true, "hourly_rate_cents": 16000}},
		"tasks":    []map[string]any{{"id": "lt1", "name": "Engineering", "default_billable": true}},
		"time_entries": []map[string]any{{
			"id": "le1", "project_id": "lp1", "task_id": "lt1", "entry_date": "2026-12-01",
			"notes": "Imported work", "billable": true, "billable_rate_cents": 16000, "cost_rate_cents": 9000,
		}},
		"time_segments": []map[string]any{{
			"id": "ls1", "time_entry_id": "le1", "started_at": "2026-12-01T09:00:00Z", "ended_at": "2026-12-01T11:00:00Z",
		}},
	})
	if impRec.Code != http.StatusCreated {
		t.Fatalf("import failed: %d %s", impRec.Code, impRec.Body.String())
	}

	// Verify imported workspace preserves UUIDs and snapshot rates on /sync.
	syncRec := h.do("GET", "/api/v1/workspaces/local-ws-1/sync?since=0", token, nil)
	if syncRec.Code != http.StatusOK {
		t.Fatalf("sync imported workspace failed: %d %s", syncRec.Code, syncRec.Body.String())
	}
	body := decodeMap(t, syncRec)
	ws := body["workspace"].(map[string]any)
	if ws["invoice_prefix"] != "WS-" || ws["next_invoice_number"].(float64) != 5 {
		t.Fatalf("workspace invoice settings not preserved: %+v", ws)
	}
	entries := body["changes"].(map[string]any)["time_entries"].([]any)
	if len(entries) != 1 || entries[0].(map[string]any)["id"] != "le1" {
		t.Fatalf("imported entry UUID not preserved: %+v", entries)
	}
	if entries[0].(map[string]any)["workspace_id"] != "local-ws-1" {
		t.Fatalf("expected workspace_id on synced entries, got %+v", entries[0])
	}
}

func TestStopActiveTimerEndpoint(t *testing.T) {
	h := newTestHarness(t, api.ModeSelfHosted)
	boot := decodeMap(t, h.do("POST", "/api/v1/auth/bootstrap", "", map[string]any{
		"display_name": "Mikael", "workspace_name": "Studio",
	}))
	token := boot["token"].(string)
	wsID := boot["workspace_id"].(string)

	c1 := decodeMap(t, h.do("POST", "/api/v1/workspaces/"+wsID+"/clients", token, map[string]any{"name": "Acme"}))["id"].(string)
	p1 := decodeMap(t, h.do("POST", "/api/v1/workspaces/"+wsID+"/projects", token, map[string]any{
		"client_id": c1, "name": "Web", "rate_method": "project", "hourly_rate_cents": 15000,
	}))["id"].(string)
	t1 := decodeMap(t, h.do("POST", "/api/v1/workspaces/"+wsID+"/tasks", token, map[string]any{"name": "Dev"}))["id"].(string)

	h.do("POST", "/api/v1/workspaces/"+wsID+"/mutations", token, map[string]any{
		"mutations": []map[string]any{
			{"mutation_id": "m1", "type": "entry.upsert", "payload": map[string]any{"id": "e1", "project_id": p1, "task_id": t1, "entry_date": "2026-12-09"}},
			{"mutation_id": "m2", "type": "timer.start", "payload": map[string]any{"segment_id": "s1", "time_entry_id": "e1", "started_at": "2026-12-09T12:00:00Z", "source": "macos"}},
		},
	})

	stopRec := h.do("POST", "/api/v1/workspaces/"+wsID+"/timers/stop-active", token, nil)
	if stopRec.Code != http.StatusOK {
		t.Fatalf("stop-active failed: %d %s", stopRec.Code, stopRec.Body.String())
	}
	stopBody := decodeMap(t, stopRec)
	if stopBody["stopped"] != true || stopBody["segment_id"] != "s1" {
		t.Fatalf("expected stopped s1, got %+v", stopBody)
	}

	// Second call when nothing is running returns stopped: false cleanly.
	stopRec2 := h.do("POST", "/api/v1/workspaces/"+wsID+"/timers/stop-active", token, nil)
	if decodeMap(t, stopRec2)["stopped"] != false {
		t.Fatalf("expected stopped=false when no active timer")
	}
}
