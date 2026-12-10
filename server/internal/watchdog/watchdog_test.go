package watchdog_test

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/mikaelweiss/tally/server/internal/db"
	"github.com/mikaelweiss/tally/server/internal/watchdog"
)

type relay struct {
	*httptest.Server
	answer   int
	received []string
}

func newRelay(t *testing.T) *relay {
	r := &relay{answer: http.StatusOK}
	r.Server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		var push struct {
			Token string `json:"token"`
		}
		if err := json.NewDecoder(req.Body).Decode(&push); err != nil || req.URL.Path != "/v1/push" {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		r.received = append(r.received, push.Token)
		w.WriteHeader(r.answer)
	}))
	t.Cleanup(r.Close)
	return r
}

func TestRemindersGoOutOncePerLongTimer(t *testing.T) {
	store, err := db.Open(":memory:")
	if err != nil {
		t.Fatalf("open db: %v", err)
	}
	defer store.Close()

	base := time.Date(2026, 12, 9, 9, 0, 0, 0, time.UTC)
	exec := func(q string, args ...any) {
		t.Helper()
		if _, err := store.DB.Exec(q, args...); err != nil {
			t.Fatalf("exec %q: %v", q, err)
		}
	}

	ts := base.Format(time.RFC3339Nano)
	exec(`INSERT INTO users (id, display_name, created_at, updated_at) VALUES ('u1', 'Mikael', ?, ?)`, ts, ts)
	exec(`INSERT INTO workspaces (id, name, created_at, updated_at) VALUES ('w1', 'Weiss', ?, ?)`, ts, ts)
	exec(`INSERT INTO workspace_members (id, workspace_id, user_id, display_name, role, updated_at) VALUES ('m1', 'w1', 'u1', 'Mikael', 'admin', ?)`, ts)
	exec(`INSERT INTO clients (id, workspace_id, name, updated_at) VALUES ('c1', 'w1', 'Northstar', ?)`, ts)
	exec(`INSERT INTO projects (id, workspace_id, client_id, name, updated_at) VALUES ('p1', 'w1', 'c1', 'Brand & Web', ?)`, ts)
	exec(`INSERT INTO tasks (id, workspace_id, name, updated_at) VALUES ('t1', 'w1', 'Design', ?)`, ts)
	exec(`INSERT INTO time_entries (id, workspace_id, member_id, project_id, task_id, entry_date, updated_at) VALUES ('e1', 'w1', 'm1', 'p1', 't1', '2026-12-09', ?)`, ts)
	exec(`INSERT INTO time_segments (id, workspace_id, time_entry_id, started_at, ended_at, updated_at) VALUES ('s1', 'w1', 'e1', ?, NULL, ?)`, ts, ts)
	exec(`INSERT INTO push_devices (id, user_id, device_token, platform, forgotten_timer_minutes, updated_at) VALUES ('d1', 'u1', 'token-1', 'ios', 240, ?)`, ts)

	relay := newRelay(t)
	// Every sweep uses a fresh watchdog, as after a server restart.
	sweep := func(elapsed time.Duration, want int, when string) {
		t.Helper()
		relay.received = nil
		wd := watchdog.New(store.DB, watchdog.NewRelay(relay.URL), func() time.Time { return base.Add(elapsed) })
		if _, err := wd.Sweep(context.Background()); err != nil {
			t.Fatal(err)
		}
		if len(relay.received) != want {
			t.Errorf("%s: sent %d, want %d", when, len(relay.received), want)
		}
	}

	sweep(2*time.Hour, 0, "before the chosen time")
	relay.answer = http.StatusInternalServerError
	sweep(4*time.Hour, 1, "while the relay is down")
	relay.answer = http.StatusOK
	sweep(4*time.Hour+time.Minute, 1, "once the relay is back")
	sweep(5*time.Hour, 0, "after it was sent")

	exec(`UPDATE time_segments SET ended_at = ? WHERE id = 's1'`, ts)
	exec(`INSERT INTO time_segments (id, workspace_id, time_entry_id, started_at, ended_at, updated_at) VALUES ('s2', 'w1', 'e1', ?, NULL, ?)`, ts, ts)
	relay.answer = http.StatusGone
	sweep(6*time.Hour, 1, "for the next timer")
	relay.answer = http.StatusOK
	sweep(6*time.Hour+time.Minute, 0, "after Apple dropped the device")

	exec(`INSERT INTO push_devices (id, user_id, device_token, platform, forgotten_timer_minutes, updated_at) VALUES ('d2', 'u1', 'token-2', 'ios', 240, ?)`, ts)
	exec(`UPDATE workspace_members SET active = 0 WHERE id = 'm1'`)
	sweep(7*time.Hour, 0, "after leaving the team")
}
