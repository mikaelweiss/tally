package watchdog_test

import (
	"context"
	"sync"
	"testing"
	"time"

	"github.com/mikaelweiss/tally/server/internal/db"
	"github.com/mikaelweiss/tally/server/internal/watchdog"
)

type mockSender struct {
	mu     sync.Mutex
	alerts []watchdog.ForgottenTimerAlert
}

func (m *mockSender) SendForgottenTimer(_ context.Context, alert watchdog.ForgottenTimerAlert) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.alerts = append(m.alerts, alert)
	return nil
}

func TestWatchdogAlertsOncePastThreshold(t *testing.T) {
	store, err := db.Open(":memory:")
	if err != nil {
		t.Fatalf("open db: %v", err)
	}
	defer store.Close()

	base := time.Date(2026, 12, 9, 9, 0, 0, 0, time.UTC)
	now := base.Add(2 * time.Hour)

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
	exec(`INSERT INTO push_devices (id, user_id, device_token, platform, forgotten_timer_minutes, updated_at) VALUES ('d1', 'u1', 'apns-token-1', 'ios', 240, ?)`, ts)

	sender := &mockSender{}
	wd := watchdog.New(store.DB, sender, func() time.Time { return now })

	// At 2 hours elapsed (< 4h threshold): zero alerts.
	sent, err := wd.Sweep(context.Background())
	if err != nil || sent != 0 {
		t.Fatalf("expected 0 alerts at 2h, got sent=%d err=%v", sent, err)
	}

	// Advance to 4h15m: must fire exactly 1 alert.
	now = base.Add(4*time.Hour + 15*time.Minute)
	sent, err = wd.Sweep(context.Background())
	if err != nil || sent != 1 {
		t.Fatalf("expected 1 alert at 4h15m, got sent=%d err=%v", sent, err)
	}
	if len(sender.alerts) != 1 || sender.alerts[0].ElapsedMinutes != 255 || sender.alerts[0].ProjectName != "Brand & Web" {
		t.Fatalf("unexpected alert payload: %+v", sender.alerts)
	}

	// Second sweep while still running must NOT duplicate alert.
	now = base.Add(5 * time.Hour)
	sent, err = wd.Sweep(context.Background())
	if err != nil || sent != 0 {
		t.Fatalf("expected 0 duplicate alerts on second sweep, got sent=%d err=%v", sent, err)
	}
}
