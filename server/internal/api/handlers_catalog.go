package api

import (
	"context"
	"database/sql"
	"errors"
	"net/http"
	"strings"

	"github.com/mikaelweiss/tally/server/internal/db"
)

// refreshUnlockedRatesTx reapplies the current rate rules to every entry that is not approved or invoiced.
// Empty filters match everything.
func refreshUnlockedRatesTx(ctx context.Context, tx *sql.Tx, workspaceID, projectID, taskID, memberID string, seq int64, now string) error {
	rows, err := tx.QueryContext(ctx, `
		SELECT id, member_id, project_id, task_id, entry_date, non_billable, billable, billable_rate_cents, cost_rate_cents
		FROM time_entries
		WHERE workspace_id = ? AND locked_reason = 'none' AND invoice_id IS NULL AND deleted_at IS NULL
		  AND (? = '' OR project_id = ?) AND (? = '' OR task_id = ?) AND (? = '' OR member_id = ?)
	`, workspaceID, projectID, projectID, taskID, taskID, memberID, memberID)
	if err != nil {
		return err
	}
	type entryRates struct {
		id, memberID, projectID, taskID, date string
		nonBillable, billable                 int
		billRate, costRate                    int64
	}
	var entries []entryRates
	for rows.Next() {
		var e entryRates
		if err := rows.Scan(&e.id, &e.memberID, &e.projectID, &e.taskID, &e.date, &e.nonBillable, &e.billable, &e.billRate, &e.costRate); err != nil {
			rows.Close()
			return err
		}
		entries = append(entries, e)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return err
	}

	for _, e := range entries {
		billable, billRate, costRate, err := resolveEntryRatesTx(ctx, tx, workspaceID, e.memberID, e.projectID, e.taskID, e.date)
		if errors.Is(err, sql.ErrNoRows) {
			continue
		}
		if err != nil {
			return err
		}
		if e.nonBillable == 1 {
			billable, billRate = false, 0
		}
		if boolToInt(billable) == e.billable && billRate == e.billRate && costRate == e.costRate {
			continue
		}
		if _, err := tx.ExecContext(ctx, `
			UPDATE time_entries SET billable = ?, billable_rate_cents = ?, cost_rate_cents = ?, sync_seq = ?, updated_at = ?
			WHERE id = ?
		`, boolToInt(billable), billRate, costRate, seq, now, e.id); err != nil {
			return err
		}
	}
	return nil
}

func (s *Server) handleUpdateWorkspace(w http.ResponseWriter, r *http.Request, mc memberContext) {
	var req struct {
		Name                 *string `json:"name"`
		TimerMode            *string `json:"timer_mode"`
		WeekStartDay         *int    `json:"week_start_day"`
		ApprovalsEnabled     *bool   `json:"approvals_enabled"`
		DefaultCurrency      *string `json:"default_currency"`
		IdleThresholdMinutes *int    `json:"idle_threshold_minutes"`
		InvoicePrefix        *string `json:"invoice_prefix"`
		NextInvoiceNumber    *int64  `json:"next_invoice_number"`
		BusinessProfileJSON  *string `json:"business_profile_json"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "Could not read the settings.")
		return
	}
	if req.Name != nil && strings.TrimSpace(*req.Name) == "" {
		writeError(w, http.StatusBadRequest, "invalid_request", "Enter a business name.")
		return
	}
	if req.TimerMode != nil && *req.TimerMode != "duration" && *req.TimerMode != "start_end" {
		writeError(w, http.StatusBadRequest, "invalid_request", "Choose how to track time.")
		return
	}
	if req.WeekStartDay != nil && *req.WeekStartDay != 0 && *req.WeekStartDay != 1 {
		writeError(w, http.StatusBadRequest, "invalid_request", "Weeks start on Sunday or Monday.")
		return
	}
	if req.IdleThresholdMinutes != nil && *req.IdleThresholdMinutes < 1 {
		writeError(w, http.StatusBadRequest, "invalid_request", "Choose how long to wait before asking if someone is away.")
		return
	}
	if req.NextInvoiceNumber != nil && *req.NextInvoiceNumber < 1 {
		writeError(w, http.StatusBadRequest, "invalid_request", "Invoice numbers start at 1.")
		return
	}

	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save the settings.")
		return
	}
	defer tx.Rollback()

	now := s.nowRFC3339()
	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save the settings.")
		return
	}
	var approvals any
	if req.ApprovalsEnabled != nil {
		approvals = boolToInt(*req.ApprovalsEnabled)
	}
	if _, err := tx.ExecContext(ctx, `
		UPDATE workspaces
		SET name = COALESCE(?, name),
		    timer_mode = COALESCE(?, timer_mode),
		    week_start_day = COALESCE(?, week_start_day),
		    approvals_enabled = COALESCE(?, approvals_enabled),
		    default_currency = COALESCE(?, default_currency),
		    idle_threshold_minutes = COALESCE(?, idle_threshold_minutes),
		    invoice_prefix = COALESCE(?, invoice_prefix),
		    next_invoice_number = COALESCE(?, next_invoice_number),
		    business_profile_json = COALESCE(?, business_profile_json)
		WHERE id = ?
	`, req.Name, req.TimerMode, req.WeekStartDay, approvals, req.DefaultCurrency, req.IdleThresholdMinutes,
		req.InvoicePrefix, req.NextInvoiceNumber, req.BusinessProfileJSON, mc.WorkspaceID); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save the settings.")
		return
	}
	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save the settings.")
		return
	}
	s.hub.Notify(mc.WorkspaceID, seq)
	writeJSON(w, http.StatusOK, map[string]any{"id": mc.WorkspaceID, "sync_seq": seq})
}

func (s *Server) handleUpdateTask(w http.ResponseWriter, r *http.Request, mc memberContext) {
	taskID := r.PathValue("taskID")
	var req struct {
		Name                   *string `json:"name"`
		DefaultBillable        *bool   `json:"default_billable"`
		DefaultHourlyRateCents *int64  `json:"default_hourly_rate_cents"`
		Archived               *bool   `json:"archived"`
	}
	if err := decodeJSON(r, &req); err != nil || (req.Name != nil && strings.TrimSpace(*req.Name) == "") {
		writeError(w, http.StatusBadRequest, "invalid_request", "Enter a task name.")
		return
	}

	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save the task.")
		return
	}
	defer tx.Rollback()

	now := s.nowRFC3339()
	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save the task.")
		return
	}
	var billable, archived any
	if req.DefaultBillable != nil {
		billable = boolToInt(*req.DefaultBillable)
	}
	if req.Archived != nil {
		archived = boolToInt(*req.Archived)
	}
	res, err := tx.ExecContext(ctx, `
		UPDATE tasks
		SET name = COALESCE(?, name),
		    default_billable = COALESCE(?, default_billable),
		    default_hourly_rate_cents = COALESCE(?, default_hourly_rate_cents),
		    archived = COALESCE(?, archived),
		    sync_seq = ?,
		    updated_at = ?
		WHERE id = ? AND workspace_id = ? AND deleted_at IS NULL
	`, req.Name, billable, req.DefaultHourlyRateCents, archived, seq, now, taskID, mc.WorkspaceID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save the task.")
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		writeError(w, http.StatusNotFound, "not_found", "Task not found.")
		return
	}
	if err := refreshUnlockedRatesTx(ctx, tx, mc.WorkspaceID, "", taskID, "", seq, now); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update time for this task.")
		return
	}
	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save the task.")
		return
	}
	s.hub.Notify(mc.WorkspaceID, seq)
	writeJSON(w, http.StatusOK, map[string]any{"id": taskID, "sync_seq": seq})
}

func (s *Server) handleRemoveProjectMember(w http.ResponseWriter, r *http.Request, mc memberContext) {
	projectID, memberID := r.PathValue("projectID"), r.PathValue("memberID")
	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not remove this person from the project.")
		return
	}
	defer tx.Rollback()

	now := s.nowRFC3339()
	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not remove this person from the project.")
		return
	}
	if _, err := tx.ExecContext(ctx, `
		UPDATE project_members SET deleted_at = ?, sync_seq = ?, updated_at = ?
		WHERE workspace_id = ? AND project_id = ? AND member_id = ? AND deleted_at IS NULL
	`, now, seq, now, mc.WorkspaceID, projectID, memberID); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not remove this person from the project.")
		return
	}
	if err := refreshUnlockedRatesTx(ctx, tx, mc.WorkspaceID, projectID, "", memberID, seq, now); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update time for this project.")
		return
	}
	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not remove this person from the project.")
		return
	}
	s.hub.Notify(mc.WorkspaceID, seq)
	writeJSON(w, http.StatusOK, map[string]any{"sync_seq": seq})
}
