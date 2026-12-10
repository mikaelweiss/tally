package api

import (
	"context"
	"database/sql"
	"errors"
	"time"
)

// ReviewAccount lets App Review sign in without reading our email. Its code is fixed, and it only ever holds sample data.
type ReviewAccount struct {
	Email string
	Code  string
}

func (a ReviewAccount) matches(email string) bool {
	return a.Email != "" && a.Code != "" && a.Email == email
}

// resetReviewAccountTx clears a review account more than a day old, so each review starts with recent sample time.
func (s *Server) resetReviewAccountTx(ctx context.Context, tx *sql.Tx) error {
	var userID, createdAt string
	err := tx.QueryRowContext(ctx, `SELECT id, created_at FROM users WHERE email = ?`, s.review.Email).Scan(&userID, &createdAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil
	}
	if err != nil {
		return err
	}
	created, err := time.Parse(time.RFC3339Nano, createdAt)
	if err != nil || s.clock().Sub(created) < 24*time.Hour {
		return err
	}
	workspaces, err := accountWorkspaces(ctx, tx, userID)
	if err != nil {
		return err
	}
	_, err = deleteAccountTx(ctx, tx, userID, s.review.Email, workspaces, s.nowRFC3339())
	return err
}

type sampleEntry struct {
	daysAgo, project, task int
	minutes                int
	notes                  string
}

var sampleProjects = []struct {
	client, name string
	rateCents    int64
}{
	{"Northstar Coffee", "Website", 12500},
	{"Northstar Coffee", "Packaging", 11000},
	{"Harbor Dental", "Brand Refresh", 14000},
	{"Juniper Homes", "Spring Catalog", 9500},
}

var sampleTasks = []string{"Design", "Development", "Meetings", "Research"}

var sampleEntries = []sampleEntry{
	{0, 0, 0, 95, "Menu page layout"},
	{0, 2, 2, 30, "Weekly call"},
	{1, 0, 1, 150, "Online ordering form"},
	{1, 2, 0, 110, "Logo options"},
	{1, 3, 3, 45, "Photo selection"},
	{2, 1, 0, 135, "Holiday bag artwork"},
	{2, 0, 1, 175, "Store locator"},
	{3, 2, 0, 160, "Color palette"},
	{3, 3, 0, 120, "Cover concepts"},
	{4, 0, 2, 45, "Launch planning"},
	{4, 1, 0, 190, "Label revisions"},
	{5, 3, 0, 145, "Inside pages"},
	{6, 2, 3, 80, "Signage examples"},
	{7, 0, 0, 165, "Home page layout"},
	{8, 2, 0, 125, "First sketches"},
	{9, 3, 2, 60, "Kickoff"},
	{10, 1, 0, 140, "Label sketches"},
}

func (s *Server) addSampleWorkspaceTx(ctx context.Context, tx *sql.Tx, userID string) error {
	now := s.clock().UTC()
	stamp := now.Format(time.RFC3339Nano)
	var failed error
	insert := func(query string, args ...any) {
		if failed == nil {
			_, failed = tx.ExecContext(ctx, query, args...)
		}
	}

	workspaceID, memberID := newID(), newID()
	insert(`INSERT INTO workspaces (id, name, sync_seq, created_at, updated_at) VALUES (?, 'Alder Studio', 1, ?, ?)`, workspaceID, stamp, stamp)
	insert(`INSERT INTO workspace_members (id, workspace_id, user_id, display_name, email, role, sync_seq, updated_at)
		VALUES (?, ?, ?, 'Alex Morgan', ?, 'admin', 1, ?)`, memberID, workspaceID, userID, s.review.Email, stamp)

	taskIDs := make([]string, len(sampleTasks))
	for i, name := range sampleTasks {
		taskIDs[i] = newID()
		insert(`INSERT INTO tasks (id, workspace_id, name, sync_seq, updated_at) VALUES (?, ?, ?, 1, ?)`, taskIDs[i], workspaceID, name, stamp)
	}
	clientIDs := map[string]string{}
	projectIDs := make([]string, len(sampleProjects))
	for i, project := range sampleProjects {
		clientID, known := clientIDs[project.client]
		if !known {
			clientID = newID()
			clientIDs[project.client] = clientID
			insert(`INSERT INTO clients (id, workspace_id, name, sync_seq, updated_at) VALUES (?, ?, ?, 1, ?)`, clientID, workspaceID, project.client, stamp)
		}
		projectIDs[i] = newID()
		insert(`INSERT INTO projects (id, workspace_id, client_id, name, hourly_rate_cents, sync_seq, updated_at) VALUES (?, ?, ?, ?, ?, 1, ?)`,
			projectIDs[i], workspaceID, clientID, project.name, project.rateCents, stamp)
		insert(`INSERT INTO project_members (id, workspace_id, project_id, member_id, sync_seq, updated_at) VALUES (?, ?, ?, ?, 1, ?)`,
			newID(), workspaceID, projectIDs[i], memberID, stamp)
		for _, taskID := range taskIDs {
			insert(`INSERT INTO project_tasks (id, workspace_id, project_id, task_id, sync_seq, updated_at) VALUES (?, ?, ?, ?, 1, ?)`,
				newID(), workspaceID, projectIDs[i], taskID, stamp)
		}
	}

	// App Review is in California.
	california := time.FixedZone("PST", -8*60*60)
	for i, entry := range sampleEntries {
		day := now.In(california).AddDate(0, 0, -entry.daysAgo)
		started := time.Date(day.Year(), day.Month(), day.Day(), 0, 5*i, 0, 0, california)
		if entry.daysAgo > 0 {
			started = started.Add(9 * time.Hour)
		}
		startedAt := started.UTC().Format(time.RFC3339Nano)
		endedAt := started.Add(time.Duration(entry.minutes) * time.Minute).UTC().Format(time.RFC3339Nano)
		entryID := newID()
		insert(`INSERT INTO time_entries (id, workspace_id, member_id, project_id, task_id, entry_date, notes, billable_rate_cents, sync_seq, created_at, updated_at)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?, 1, ?, ?)`,
			entryID, workspaceID, memberID, projectIDs[entry.project], taskIDs[entry.task], day.Format(time.DateOnly), entry.notes,
			sampleProjects[entry.project].rateCents, startedAt, stamp)
		insert(`INSERT INTO time_segments (id, workspace_id, time_entry_id, started_at, ended_at, source, sync_seq, updated_at)
			VALUES (?, ?, ?, ?, ?, 'ios', 1, ?)`, newID(), workspaceID, entryID, startedAt, endedAt, stamp)
	}
	return failed
}
