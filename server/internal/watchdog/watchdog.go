package watchdog

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"strings"
	"time"
)

// DefaultRelayURL is the relay that holds the Tally app's push key, so self-hosted servers need none.
const DefaultRelayURL = "https://tally-push.campingmikael.workers.dev"

const bundleID = "org.weisssolutions.tally"

// ErrDeviceGone means Apple no longer delivers to a device.
var ErrDeviceGone = errors.New("device no longer accepts notifications")

// Reminder tells someone their timer has been running for a while.
type Reminder struct {
	DeviceToken string
	WorkspaceID string
	SegmentID   string
	ProjectName string
	Elapsed     time.Duration
}

type Sender interface {
	Send(ctx context.Context, reminder Reminder) error
}

// Relay sends reminders through the Cloudflare Worker in push-relay.
type Relay struct {
	url  string
	http *http.Client
}

func NewRelay(url string) *Relay {
	return &Relay{url: strings.TrimRight(url, "/") + "/v1/push", http: &http.Client{Timeout: 15 * time.Second}}
}

func (r *Relay) Send(ctx context.Context, reminder Reminder) error {
	hours := "1 hour"
	if h := int(reminder.Elapsed.Hours()); h != 1 {
		hours = fmt.Sprintf("%d hours", h)
	}
	body, err := json.Marshal(map[string]any{
		"token": reminder.DeviceToken,
		"headers": map[string]string{
			"apns-topic":       bundleID,
			"apns-push-type":   "alert",
			"apns-priority":    "10",
			"apns-collapse-id": reminder.SegmentID,
		},
		"payload": map[string]any{
			"aps": map[string]any{
				"alert": map[string]string{
					"title": fmt.Sprintf("Still working on %s?", reminder.ProjectName),
					"body":  fmt.Sprintf("Your timer has been running for %s.", hours),
				},
				"sound":    "default",
				"category": "FORGOTTEN_TIMER",
			},
			"workspace_id": reminder.WorkspaceID,
		},
	})
	if err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, r.url, bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	resp, err := r.http.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusOK {
		return nil
	}
	var answer struct {
		Reason string `json:"reason"`
	}
	_ = json.NewDecoder(resp.Body).Decode(&answer)
	if resp.StatusCode == http.StatusGone || answer.Reason == "BadDeviceToken" || answer.Reason == "DeviceTokenNotForTopic" {
		return ErrDeviceGone
	}
	return fmt.Errorf("push relay: %d %s", resp.StatusCode, answer.Reason)
}

// Watchdog reminds people about timers that have run past the time they chose.
type Watchdog struct {
	db     *sql.DB
	sender Sender
	clock  func() time.Time
}

func New(db *sql.DB, sender Sender, clock func() time.Time) *Watchdog {
	return &Watchdog{db: db, sender: sender, clock: clock}
}

// Sweep sends every reminder that is due and returns how many were sent.
func (w *Watchdog) Sweep(ctx context.Context) (int, error) {
	if _, err := w.db.ExecContext(ctx, `
		DELETE FROM sent_reminders WHERE segment_id NOT IN (
			SELECT id FROM time_segments WHERE ended_at IS NULL AND deleted_at IS NULL
		)
	`); err != nil {
		return 0, err
	}
	due, err := w.due(ctx)
	if err != nil {
		return 0, err
	}
	sent := 0
	for _, reminder := range due {
		err := w.sender.Send(ctx, reminder)
		if errors.Is(err, ErrDeviceGone) {
			if _, err := w.db.ExecContext(ctx, `DELETE FROM push_devices WHERE device_token = ?`, reminder.DeviceToken); err != nil {
				return sent, err
			}
			continue
		}
		if err != nil {
			log.Printf("send reminder: %v", err)
			continue
		}
		if _, err := w.db.ExecContext(ctx, `
			INSERT OR IGNORE INTO sent_reminders (segment_id, device_token) VALUES (?, ?)
		`, reminder.SegmentID, reminder.DeviceToken); err != nil {
			return sent, err
		}
		sent++
	}
	return sent, nil
}

func (w *Watchdog) due(ctx context.Context) ([]Reminder, error) {
	rows, err := w.db.QueryContext(ctx, `
		SELECT ts.id, ts.workspace_id, ts.started_at, p.name, pd.device_token, pd.forgotten_timer_minutes
		FROM time_segments ts
		JOIN time_entries te ON te.id = ts.time_entry_id
		JOIN workspace_members wm ON wm.id = te.member_id
		JOIN projects p ON p.id = te.project_id
		JOIN push_devices pd ON pd.user_id = wm.user_id
		WHERE ts.ended_at IS NULL AND ts.deleted_at IS NULL AND te.deleted_at IS NULL
		  AND wm.active = 1 AND wm.deleted_at IS NULL
		  AND NOT EXISTS (
			SELECT 1 FROM sent_reminders sr WHERE sr.segment_id = ts.id AND sr.device_token = pd.device_token
		  )
	`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var due []Reminder
	for rows.Next() {
		var reminder Reminder
		var startedAt string
		var minutes int
		if err := rows.Scan(&reminder.SegmentID, &reminder.WorkspaceID, &startedAt, &reminder.ProjectName, &reminder.DeviceToken, &minutes); err != nil {
			return nil, err
		}
		started, err := time.Parse(time.RFC3339Nano, startedAt)
		if err != nil {
			continue
		}
		reminder.Elapsed = w.clock().Sub(started)
		if reminder.Elapsed >= time.Duration(minutes)*time.Minute {
			due = append(due, reminder)
		}
	}
	return due, rows.Err()
}

// Run sweeps every interval until ctx is cancelled.
func (w *Watchdog) Run(ctx context.Context, interval time.Duration) {
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			if _, err := w.Sweep(ctx); err != nil && ctx.Err() == nil {
				log.Printf("check long timers: %v", err)
			}
		}
	}
}
