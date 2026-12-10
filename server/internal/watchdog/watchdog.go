package watchdog

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"net/http"
	"sync"
	"time"
)

// ForgottenTimerAlert represents an actionable APNs push payload for a long-running timer.
type ForgottenTimerAlert struct {
	DeviceToken    string `json:"device_token"`
	WorkspaceID    string `json:"workspace_id"`
	SegmentID      string `json:"segment_id"`
	ProjectName    string `json:"project_name"`
	TaskName       string `json:"task_name"`
	ElapsedMinutes int    `json:"elapsed_minutes"`
	Category       string `json:"category"`
}

// PushSender forwards forgotten-timer alerts to Apple APNs (typically via the stateless Cloudflare Worker relay).
type PushSender interface {
	SendForgottenTimer(ctx context.Context, alert ForgottenTimerAlert) error
}

// RelayPushSender forwards alerts to the stateless Cloudflare Worker APNs push relay.
type RelayPushSender struct {
	RelayURL   string
	Secret     string
	HTTPClient *http.Client
}

func NewRelayPushSender(relayURL, secret string) *RelayPushSender {
	return &RelayPushSender{
		RelayURL:   relayURL,
		Secret:     secret,
		HTTPClient: &http.Client{Timeout: 10 * time.Second},
	}
}

func (r *RelayPushSender) SendForgottenTimer(ctx context.Context, alert ForgottenTimerAlert) error {
	body, err := json.Marshal(alert)
	if err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, r.RelayURL, bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	if r.Secret != "" {
		req.Header.Set("Authorization", "Bearer "+r.Secret)
	}
	resp, err := r.HTTPClient.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("push relay status %d", resp.StatusCode)
	}
	return nil
}

// Watchdog scans running timer segments and alerts iOS devices once a segment exceeds its threshold.
type Watchdog struct {
	db     *sql.DB
	sender PushSender
	clock  func() time.Time

	mu      sync.Mutex
	alerted map[string]struct{} // key: segment_id + ":" + device_token
}

func New(db *sql.DB, sender PushSender, clock func() time.Time) *Watchdog {
	if clock == nil {
		clock = func() time.Time { return time.Now().UTC() }
	}
	return &Watchdog{
		db:      db,
		sender:  sender,
		clock:   clock,
		alerted: make(map[string]struct{}),
	}
}

// Sweep inspects open segments once and returns how many alerts were sent.
func (w *Watchdog) Sweep(ctx context.Context) (int, error) {
	if w.sender == nil {
		return 0, nil
	}
	rows, err := w.db.QueryContext(ctx, `
		SELECT ts.id, ts.workspace_id, ts.started_at, p.name, t.name,
		       pd.device_token, pd.forgotten_timer_minutes
		FROM time_segments ts
		JOIN time_entries te ON te.id = ts.time_entry_id
		JOIN workspace_members wm ON wm.id = te.member_id
		JOIN projects p ON p.id = te.project_id
		JOIN tasks t ON t.id = te.task_id
		JOIN push_devices pd ON pd.user_id = wm.user_id
		WHERE ts.ended_at IS NULL AND ts.deleted_at IS NULL AND te.deleted_at IS NULL
	`)
	if err != nil {
		return 0, err
	}

	type candidate struct {
		alert     ForgottenTimerAlert
		startedAt string
		threshold int
	}
	var candidates []candidate
	for rows.Next() {
		var c candidate
		c.alert.Category = "FORGOTTEN_TIMER"
		if err := rows.Scan(
			&c.alert.SegmentID, &c.alert.WorkspaceID, &c.startedAt,
			&c.alert.ProjectName, &c.alert.TaskName,
			&c.alert.DeviceToken, &c.threshold,
		); err != nil {
			rows.Close()
			return 0, err
		}
		candidates = append(candidates, c)
	}
	rows.Close()

	now := w.clock().UTC()
	activeKeys := make(map[string]struct{}, len(candidates))
	sent := 0

	for _, c := range candidates {
		st, err := time.Parse(time.RFC3339Nano, c.startedAt)
		if err != nil {
			continue
		}
		elapsed := int(now.Sub(st).Minutes())
		if elapsed < c.threshold {
			continue
		}
		key := c.alert.SegmentID + ":" + c.alert.DeviceToken
		activeKeys[key] = struct{}{}

		w.mu.Lock()
		_, already := w.alerted[key]
		w.mu.Unlock()
		if already {
			continue
		}

		c.alert.ElapsedMinutes = elapsed
		if err := w.sender.SendForgottenTimer(ctx, c.alert); err != nil {
			continue
		}
		w.mu.Lock()
		w.alerted[key] = struct{}{}
		w.mu.Unlock()
		sent++
	}

	// Prune stopped segments so memory stays bounded.
	w.mu.Lock()
	for k := range w.alerted {
		if _, stillActive := activeKeys[k]; !stillActive {
			delete(w.alerted, k)
		}
	}
	w.mu.Unlock()

	return sent, nil
}

// Run polls every interval until ctx is cancelled.
func (w *Watchdog) Run(ctx context.Context, interval time.Duration) {
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			_, _ = w.Sweep(ctx)
		}
	}
}
