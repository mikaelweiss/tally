package api_test

import (
	"fmt"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/mikaelweiss/tally/server/internal/api"
)

func (c *cloud) workspace(token, name, owner string) string {
	c.t.Helper()
	return decodeMap(c.t, c.do("POST", "/api/v1/workspaces", token, map[string]any{"name": name, "owner_name": owner}))["id"].(string)
}

func (c *cloud) join(admin, ws, role, token, name string) string {
	c.t.Helper()
	code := decodeMap(c.t, c.do("POST", "/api/v1/workspaces/"+ws+"/invites", admin, map[string]any{"role": role}))["code"]
	rec := c.do("POST", "/api/v1/auth/invite/redeem", token, map[string]any{"code": code, "display_name": name})
	if rec.Code >= 300 {
		c.t.Fatalf("join: %d %s", rec.Code, rec.Body)
	}
	return decodeMap(c.t, rec)["member_id"].(string)
}

// startTimer gives someone a project in ws and a running timer on it.
func (c *cloud) startTimer(admin, ws, token, memberID, entryID string) {
	c.t.Helper()
	base := "/api/v1/workspaces/" + ws
	client := decodeMap(c.t, c.do("POST", base+"/clients", admin, map[string]any{"name": "Client " + entryID}))["id"]
	project := decodeMap(c.t, c.do("POST", base+"/projects", admin, map[string]any{"client_id": client, "name": "Project"}))["id"].(string)
	task := decodeMap(c.t, c.do("POST", base+"/tasks", admin, map[string]any{"name": "Task " + entryID}))["id"].(string)
	c.do("PUT", base+"/projects/"+project+"/tasks/"+task, admin, map[string]any{"billable": true})
	c.do("PUT", base+"/projects/"+project+"/members/"+memberID, admin, map[string]any{})
	started := c.now.Add(-time.Hour).Format(time.RFC3339)
	rec := c.do("POST", base+"/mutations", token, map[string]any{"mutations": []map[string]any{
		{"mutation_id": "e-" + entryID, "type": "entry.upsert", "payload": map[string]any{
			"id": entryID, "project_id": project, "task_id": task, "entry_date": "2026-12-09", "notes": "Kept work"}},
		{"mutation_id": "s-" + entryID, "type": "timer.start", "payload": map[string]any{
			"segment_id": "segment-" + entryID, "time_entry_id": entryID, "started_at": started, "source": "ios"}},
	}})
	for _, result := range decodeMap(c.t, rec)["results"].([]any) {
		if result.(map[string]any)["status"] != "applied" {
			c.t.Fatalf("start timer: %v", result)
		}
	}
}

// tablesContaining searches every column of every table.
func (c *cloud) tablesContaining(text string) []string {
	c.t.Helper()
	names := c.strings(`SELECT name FROM sqlite_master WHERE type = 'table'`)
	var found []string
	for _, table := range names {
		for _, column := range c.strings(fmt.Sprintf(`SELECT name FROM pragma_table_info('%s')`, table)) {
			var count int
			query := fmt.Sprintf(`SELECT COUNT(*) FROM "%s" WHERE instr(lower(CAST("%s" AS TEXT)), ?) > 0`, table, column)
			if err := c.store.DB.QueryRow(query, strings.ToLower(text)).Scan(&count); err != nil {
				c.t.Fatal(err)
			}
			if count > 0 {
				found = append(found, table+"."+column)
			}
		}
	}
	return found
}

func (c *cloud) strings(query string) []string {
	c.t.Helper()
	rows, err := c.store.DB.Query(query)
	if err != nil {
		c.t.Fatal(err)
	}
	defer rows.Close()
	var all []string
	for rows.Next() {
		var s string
		if err := rows.Scan(&s); err != nil {
			c.t.Fatal(err)
		}
		all = append(all, s)
	}
	return all
}

func TestDeletingAnAccountErasesThePersonAndKeepsTheTeamsHours(t *testing.T) {
	c := newCloud(t)
	boss := c.signIn("boss@example.com")
	team := c.workspace(boss, "Team", "Boss")
	dana := c.signIn("dana@example.com")
	member := c.join(boss, team, "member", dana, "Dana Quill")
	c.startTimer(boss, team, dana, member, "shared")
	own := c.workspace(dana, "Solo", "Dana Quill")
	ownMember := c.strings(`SELECT id FROM workspace_members WHERE workspace_id = '` + own + `'`)[0]
	c.startTimer(dana, own, dana, ownMember, "private")
	c.do("POST", "/api/v1/workspaces/"+team+"/invites", boss, map[string]any{"role": "member", "email": "dana@example.com"})
	c.do("POST", "/api/v1/devices/push", dana, map[string]any{"device_token": "danas-phone", "platform": "ios"})
	before := decodeMap(t, c.do("GET", "/api/v1/workspaces/"+team+"/sync?since=0", boss, nil))["cursor"].(float64)

	if rec := c.do("DELETE", "/api/v1/account", dana, nil); rec.Code != http.StatusOK {
		t.Fatalf("delete account: %d %s", rec.Code, rec.Body)
	}

	for _, trace := range []string{"dana", "quill", own} {
		if found := c.tablesContaining(trace); len(found) > 0 {
			t.Errorf("%q is still in %v", trace, found)
		}
	}
	if got := c.do("GET", "/api/v1/workspaces", dana, nil).Code; got != http.StatusUnauthorized {
		t.Errorf("a deleted account is still signed in: %d", got)
	}
	changes := decodeMap(t, c.do("GET", fmt.Sprintf("/api/v1/workspaces/%s/sync?since=%d", team, int64(before)), boss, nil))["changes"].(map[string]any)
	members, segments := changes["members"].([]any), changes["time_segments"].([]any)
	if len(members) != 1 || members[0].(map[string]any)["id"] != member {
		t.Errorf("the team wasn't told about the former member: %v", members)
	}
	if len(segments) != 1 || segments[0].(map[string]any)["ended_at"] == nil {
		t.Errorf("the former member's timer is still running: %v", segments)
	}
	if kept := c.strings(`SELECT notes FROM time_entries WHERE id = 'shared' AND deleted_at IS NULL`); len(kept) != 1 {
		t.Error("the team lost the former member's hours")
	}

	again := c.signIn("dana@example.com")
	if ws := decodeMap(t, c.do("GET", "/api/v1/workspaces", again, nil))["workspaces"].([]any); len(ws) != 0 {
		t.Errorf("signing in again restored old workspaces: %v", ws)
	}
}

func TestATeamsOnlyAdminCannotDeleteTheirAccount(t *testing.T) {
	c := newCloud(t)
	boss := c.signIn("boss@example.com")
	solo := c.workspace(boss, "Solo", "Boss")
	team := c.workspace(boss, "Team", "Boss")
	dana := c.signIn("dana@example.com")
	member := c.join(boss, team, "member", dana, "Dana")

	if got := c.do("DELETE", "/api/v1/account", boss, nil).Code; got != http.StatusConflict {
		t.Fatalf("the only admin left a team: %d", got)
	}
	if kept := c.strings(`SELECT id FROM workspaces WHERE id = '` + solo + `'`); len(kept) != 1 {
		t.Fatal("a refused deletion still deleted a workspace")
	}

	c.do("PATCH", "/api/v1/workspaces/"+team+"/members/"+member, boss, map[string]any{"role": "admin"})
	if rec := c.do("DELETE", "/api/v1/account", boss, nil); rec.Code != http.StatusOK {
		t.Fatalf("delete after naming another admin: %d %s", rec.Code, rec.Body)
	}
}

func TestTheReviewAccountOpensOnlyWithItsCodeAndStartsFresh(t *testing.T) {
	c := newCloud(t)
	review := api.ReviewAccount{Email: "review@example.com", Code: "482913"}
	c.server = api.NewServer(api.Config{Mode: api.ModeCloud, Store: c.store, EmailSender: c.emails, Review: review, Clock: func() time.Time { return c.now }})

	open := func() (string, string) {
		t.Helper()
		if _, sent := c.requestCode(review.Email); sent != "" {
			t.Fatal("the review code was emailed")
		}
		if status, _ := c.verify(review.Email, wrong(review.Code)); status != http.StatusUnauthorized {
			t.Fatalf("a wrong code was accepted: %d", status)
		}
		status, token := c.verify(review.Email, review.Code)
		if status != http.StatusOK {
			t.Fatalf("the review code was refused: %d", status)
		}
		workspaces := decodeMap(t, c.do("GET", "/api/v1/workspaces", token, nil))["workspaces"].([]any)
		if len(workspaces) != 1 {
			t.Fatalf("expected one sample workspace, got %v", workspaces)
		}
		id := workspaces[0].(map[string]any)["id"].(string)
		changes := decodeMap(t, c.do("GET", "/api/v1/workspaces/"+id+"/sync?since=0", token, nil))["changes"].(map[string]any)
		if len(changes["time_entries"].([]any)) == 0 {
			t.Fatal("the sample workspace has no time")
		}
		return token, id
	}

	token, first := open()
	if _, same := open(); same != first {
		t.Fatal("signing in again the same day replaced the sample workspace")
	}
	if rec := c.do("DELETE", "/api/v1/account", token, nil); rec.Code != http.StatusOK {
		t.Fatalf("delete the review account: %d %s", rec.Code, rec.Body)
	}
	_, second := open()
	c.now = c.now.Add(25 * time.Hour)
	if _, third := open(); third == second {
		t.Fatal("old sample time wasn't replaced")
	}

	if _, sent := c.requestCode("someone@example.com"); sent == review.Code {
		t.Skip("the random code matched the review code")
	}
	if status, _ := c.verify("someone@example.com", review.Code); status == http.StatusOK {
		t.Fatal("the review code opened another account")
	}
}
