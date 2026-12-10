package api_test

import (
	"net/http"
	"strconv"
	"testing"
	"time"

	"github.com/mikaelweiss/tally/server/internal/api"
)

type fixture struct {
	*testHarness
	token, wsID, adminID, clientID, projectID, taskID string
}

func newFixture(t *testing.T) *fixture {
	t.Helper()
	f := &fixture{testHarness: newTestHarness(t, api.ModeSelfHosted)}
	boot := decodeMap(t, f.do("POST", "/api/v1/auth/bootstrap", "", map[string]any{"display_name": "Mikael", "workspace_name": "Studio"}))
	f.token, f.wsID, f.adminID = boot["token"].(string), boot["workspace_id"].(string), boot["member_id"].(string)
	f.clientID = f.must(http.StatusCreated, "POST", "/clients", f.token, map[string]any{"name": "Northstar"})["id"].(string)
	f.projectID = f.must(http.StatusCreated, "POST", "/projects", f.token, map[string]any{"client_id": f.clientID, "name": "App", "hourly_rate_cents": 15000})["id"].(string)
	f.taskID = f.must(http.StatusCreated, "POST", "/tasks", f.token, map[string]any{"name": "Dev"})["id"].(string)
	return f
}

func (f *fixture) must(status int, method, path, token string, body any) map[string]any {
	f.t.Helper()
	rec := f.do(method, "/api/v1/workspaces/"+f.wsID+path, token, body)
	if rec.Code != status {
		f.t.Fatalf("%s %s: got %d, want %d: %s", method, path, rec.Code, status, rec.Body.String())
	}
	return decodeMap(f.t, rec)
}

func (f *fixture) mutate(token, id, kind string, payload map[string]any) map[string]any {
	f.t.Helper()
	res := f.must(http.StatusOK, "POST", "/mutations", token, map[string]any{
		"mutations": []map[string]any{{"mutation_id": id, "type": kind, "payload": payload}},
	})
	return res["results"].([]any)[0].(map[string]any)
}

func (f *fixture) changes(token string, kind string, since string) map[string]map[string]any {
	f.t.Helper()
	out := map[string]map[string]any{}
	for _, raw := range f.must(http.StatusOK, "GET", "/sync?since="+since, token, nil)["changes"].(map[string]any)[kind].([]any) {
		row := raw.(map[string]any)
		out[row["id"].(string)] = row
	}
	return out
}

func (f *fixture) invite(name string) (token, memberID string) {
	f.t.Helper()
	code := f.must(http.StatusCreated, "POST", "/invites", f.token, map[string]any{"role": "member"})["code"].(string)
	rec := f.do("POST", "/api/v1/auth/invite/redeem", "", map[string]any{"code": code, "display_name": name, "device_name": "Mac"})
	joined := decodeMap(f.t, rec)
	return joined["token"].(string), joined["member_id"].(string)
}

func (f *fixture) addEntry(token, id, date string) {
	f.t.Helper()
	if res := f.mutate(token, "create-"+id, "entry.upsert", map[string]any{"id": id, "project_id": f.projectID, "task_id": f.taskID, "entry_date": date}); res["status"] != "applied" {
		f.t.Fatalf("create %s: %+v", id, res)
	}
}

func TestRateChangesReachUnlockedTimeOnly(t *testing.T) {
	f := newFixture(t)
	f.addEntry(f.token, "open", "2026-12-08")
	f.addEntry(f.token, "approved", "2026-12-01")
	f.addEntry(f.token, "waived", "2026-12-08")
	f.mutate(f.token, "waive", "entry.upsert", map[string]any{"id": "waived", "project_id": f.projectID, "task_id": f.taskID, "entry_date": "2026-12-08", "non_billable": true})
	f.must(http.StatusOK, "POST", "/timesheets/2026-11-30/approve", f.token, map[string]any{"member_id": f.adminID})

	f.must(http.StatusOK, "PATCH", "/projects/"+f.projectID, f.token, map[string]any{"hourly_rate_cents": 20000})
	entries := f.changes(f.token, "time_entries", "0")
	for id, want := range map[string]float64{"open": 20000, "approved": 15000, "waived": 0} {
		if got := entries[id]["billable_rate_cents"].(float64); got != want {
			t.Errorf("%s rate = %v, want %v", id, got, want)
		}
	}
	if entries["waived"]["billable"] != false {
		t.Error("a rate change must not make waived time billable")
	}

	f.must(http.StatusOK, "PATCH", "/tasks/"+f.taskID, f.token, map[string]any{"default_billable": false})
	if f.changes(f.token, "time_entries", "0")["open"]["billable"] != false {
		t.Error("time on a task that stops being billable should follow it")
	}
}

func TestEntriesKeepWhenTheyWereMade(t *testing.T) {
	f := newFixture(t)
	const made = "2026-12-08T15:04:05.123Z"
	entry := map[string]any{"id": "offline", "project_id": f.projectID, "task_id": f.taskID, "entry_date": "2026-12-08", "created_at": made}
	f.mutate(f.token, "create", "entry.upsert", entry)
	entry["notes"], entry["created_at"] = "edited", "2026-12-09T09:00:00Z"
	f.mutate(f.token, "edit", "entry.upsert", entry)
	f.addEntry(f.token, "older-app", "2026-12-08")

	entries := f.changes(f.token, "time_entries", "0")
	if got := entries["offline"]["created_at"]; got != made {
		t.Errorf("created_at = %v, want %v", got, made)
	}
	if _, err := time.Parse(time.RFC3339, entries["older-app"]["created_at"].(string)); err != nil {
		t.Errorf("an app that doesn't send created_at should get the server's time: %v", err)
	}
}

func TestACostRateReplacesTheOneStartingTheSameDay(t *testing.T) {
	f := newFixture(t)
	f.addEntry(f.token, "today", "2026-12-09")
	for _, cents := range []int{5000, 6500} {
		f.must(http.StatusCreated, "POST", "/members/"+f.adminID+"/cost-rates", f.token, map[string]any{"rate_cents": cents, "effective_from": "2000-01-01"})
	}
	current := 0
	for _, rate := range f.changes(f.token, "member_cost_rates", "0") {
		if rate["deleted_at"] == nil {
			current++
		}
	}
	if current != 1 {
		t.Errorf("%d rates start on the same day", current)
	}
	if got := f.changes(f.token, "time_entries", "0")["today"]["cost_rate_cents"].(float64); got != 6500 {
		t.Errorf("time costs %v, want the corrected rate", got)
	}
}

func TestFinishedTimeNeverDisturbsTheRunningTimer(t *testing.T) {
	f := newFixture(t)
	f.addEntry(f.token, "running", "2026-12-09")
	f.addEntry(f.token, "past", "2026-12-09")
	f.mutate(f.token, "start", "timer.start", map[string]any{"segment_id": "live", "time_entry_id": "running", "started_at": "2026-12-09T15:00:00Z"})

	span := map[string]any{"segment_id": "span", "time_entry_id": "past", "started_at": "2026-12-09T09:00:00Z", "ended_at": "2026-12-09T10:00:00Z"}
	if res := f.mutate(f.token, "add", "segment.upsert", span); res["status"] != "applied" {
		t.Fatalf("add past time: %+v", res)
	}
	if _, ended := f.changes(f.token, "time_segments", "0")["live"]["ended_at"]; ended {
		t.Fatal("adding past time stopped the running timer")
	}

	span["ended_at"] = "2026-12-09T08:00:00Z"
	if res := f.mutate(f.token, "backwards", "segment.upsert", span); res["code"] != "invalid_timestamp" {
		t.Errorf("time that ends before it starts: %+v", res)
	}
	span["ended_at"], span["time_entry_id"] = "2026-12-09T11:00:00Z", "running"
	if res := f.mutate(f.token, "steal", "segment.upsert", span); res["status"] != "rejected" {
		t.Errorf("moved time to another entry: %+v", res)
	}

	other, _ := f.invite("Dana")
	if res := f.mutate(other, "intrude", "segment.delete", map[string]any{"segment_id": "span"}); res["code"] != "forbidden" {
		t.Errorf("a member removed someone else's time: %+v", res)
	}
	f.must(http.StatusConflict, "POST", "/timesheets/2026-12-07/approve", f.token, map[string]any{"member_id": f.adminID})
	f.mutate(f.token, "stop", "timer.stop", map[string]any{"segment_id": "live", "ended_at": "2026-12-09T16:00:00Z"})
	f.must(http.StatusOK, "POST", "/timesheets/2026-12-07/approve", f.token, map[string]any{"member_id": f.adminID})
	if res := f.mutate(f.token, "late", "segment.delete", map[string]any{"segment_id": "span"}); res["code"] != "entry_locked" {
		t.Errorf("approved time was removed: %+v", res)
	}
}

func TestAWeekStaysEditableUntilItIsApproved(t *testing.T) {
	f := newFixture(t)
	save := func(mutID, id, date, notes string) any {
		res := f.mutate(f.token, mutID, "entry.upsert", map[string]any{"id": id, "project_id": f.projectID, "task_id": f.taskID, "entry_date": date, "notes": notes})
		if res["status"] == "applied" {
			return "applied"
		}
		return res["code"]
	}
	f.addEntry(f.token, "monday", "2026-12-07")
	f.addEntry(f.token, "next-week", "2026-12-14")

	f.must(http.StatusOK, "POST", "/timesheets/2026-12-07/submit", f.token, nil)
	if got := save("m1", "monday", "2026-12-07", "fixed"); got != "applied" {
		t.Errorf("edit a submitted week: %v", got)
	}
	if got := save("m2", "tuesday", "2026-12-08", ""); got != "applied" {
		t.Errorf("add to a submitted week: %v", got)
	}

	f.must(http.StatusOK, "POST", "/timesheets/2026-12-07/approve", f.token, map[string]any{"member_id": f.adminID})
	if got := save("m3", "monday", "2026-12-07", "again"); got != "entry_locked" {
		t.Errorf("edit an approved week: %v", got)
	}
	if got := save("m4", "sunday", "2026-12-13", ""); got != "week_approved" {
		t.Errorf("add to an approved week: %v", got)
	}
	if got := save("m5", "next-week", "2026-12-13", ""); got != "week_approved" {
		t.Errorf("move time into an approved week: %v", got)
	}
	if got := save("m6", "next-week", "2026-12-14", "open"); got != "applied" {
		t.Errorf("edit the week after an approved one: %v", got)
	}

	f.must(http.StatusOK, "POST", "/timesheets/2026-12-07/return", f.token, map[string]any{"member_id": f.adminID})
	if got := save("m7", "sunday", "2026-12-13", ""); got != "applied" {
		t.Errorf("add after approval was withdrawn: %v", got)
	}
}

func TestAssigningSomeoneDeliversTheExistingProject(t *testing.T) {
	f := newFixture(t)
	token, memberID := f.invite("Dana")
	cursor := f.must(http.StatusOK, "GET", "/sync?since=0", token, nil)["cursor"].(float64)
	since := jsonNumber(cursor)
	if len(f.changes(token, "projects", "0")) != 0 {
		t.Fatal("a member received a project they are not on")
	}

	f.must(http.StatusOK, "PUT", "/projects/"+f.projectID+"/members/"+memberID, f.token, map[string]any{})
	project, ok := f.changes(token, "projects", since)[f.projectID]
	if !ok {
		t.Fatal("a newly assigned member did not receive the project")
	}
	if project["hourly_rate_cents"].(float64) != 0 {
		t.Error("a member received a billing rate")
	}
	if _, ok := f.changes(token, "clients", since)[f.clientID]; !ok {
		t.Error("a newly assigned member did not receive the client")
	}

	f.must(http.StatusOK, "DELETE", "/projects/"+f.projectID+"/members/"+memberID, f.token, nil)
	res := f.mutate(token, "after", "entry.upsert", map[string]any{"id": "e", "project_id": f.projectID, "task_id": f.taskID, "entry_date": "2026-12-09"})
	if res["code"] != "forbidden_project" {
		t.Errorf("a removed member tracked time: %+v", res)
	}
}

func TestWorkspaceSettingsAreAdminOnlyAndShared(t *testing.T) {
	f := newFixture(t)
	token, _ := f.invite("Dana")
	f.must(http.StatusForbidden, "PATCH", "", token, map[string]any{"approvals_enabled": true})
	f.must(http.StatusBadRequest, "PATCH", "", f.token, map[string]any{"next_invoice_number": 0})
	f.must(http.StatusOK, "PATCH", "", f.token, map[string]any{"approvals_enabled": true, "invoice_prefix": "WS-"})
	ws := f.must(http.StatusOK, "GET", "/sync?since=0", token, nil)["workspace"].(map[string]any)
	if ws["approvals_enabled"] != true || ws["invoice_prefix"] != "WS-" || ws["week_start_day"].(float64) != 1 {
		t.Errorf("settings did not reach the team, or changed one that was not sent: %+v", ws)
	}
}

func jsonNumber(v float64) string {
	return strconv.FormatInt(int64(v), 10)
}

func TestTurningRemindersOffForgetsOnlyYourDevice(t *testing.T) {
	f := newFixture(t)
	other, _ := f.invite("Dana")
	register := func(token string, minutes int) {
		t.Helper()
		if rec := f.do("POST", "/api/v1/devices/push", token, map[string]any{"device_token": "phone", "forgotten_timer_minutes": minutes}); rec.Code != http.StatusOK {
			t.Fatalf("register: %d %s", rec.Code, rec.Body.String())
		}
	}
	count := func() (n int) {
		t.Helper()
		if err := f.store.DB.QueryRow(`SELECT COUNT(*) FROM push_devices`).Scan(&n); err != nil {
			t.Fatal(err)
		}
		return n
	}
	register(f.token, 120)
	register(other, -1)
	if count() != 1 {
		t.Fatal("someone else turned off this person's reminders")
	}
	register(f.token, -1)
	if count() != 0 {
		t.Error("reminders are still on")
	}
}
