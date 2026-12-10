package api

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"math"
	"net/http"
	"time"

	"github.com/mikaelweiss/tally/server/internal/db"
	"github.com/mikaelweiss/tally/server/internal/domain"
)

func weekEndDate(weekStart string) (string, error) {
	t, err := time.Parse("2006-01-02", weekStart)
	if err != nil {
		return "", err
	}
	return t.AddDate(0, 0, 6).Format("2006-01-02"), nil
}

func (s *Server) handleSubmitTimesheet(w http.ResponseWriter, r *http.Request, mc memberContext) {
	weekStart := r.PathValue("weekStart")
	if _, err := weekEndDate(weekStart); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_week", "Use YYYY-MM-DD for the week start date.")
		return
	}

	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not submit timesheet.")
		return
	}
	defer tx.Rollback()

	now := s.nowRFC3339()
	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not submit timesheet.")
		return
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO timesheet_weeks (id, workspace_id, member_id, week_start_date, status, submitted_at, return_note, sync_seq, updated_at)
		VALUES (?, ?, ?, ?, 'submitted', ?, '', ?, ?)
		ON CONFLICT(workspace_id, member_id, week_start_date) DO UPDATE SET
			status = CASE WHEN timesheet_weeks.status = 'approved' THEN 'approved' ELSE 'submitted' END,
			submitted_at = excluded.submitted_at,
			return_note = '',
			sync_seq = excluded.sync_seq,
			updated_at = excluded.updated_at
	`, newID(), mc.WorkspaceID, mc.MemberID, weekStart, now, seq, now); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not submit timesheet.")
		return
	}
	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not submit timesheet.")
		return
	}
	s.hub.Notify(mc.WorkspaceID, seq)
	writeJSON(w, http.StatusOK, map[string]any{"status": "submitted", "sync_seq": seq})
}

func (s *Server) handleApproveTimesheet(w http.ResponseWriter, r *http.Request, mc memberContext) {
	weekStart := r.PathValue("weekStart")
	weekEnd, err := weekEndDate(weekStart)
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid_week", "Use YYYY-MM-DD for the week start date.")
		return
	}
	var req struct {
		MemberID string `json:"member_id"`
	}
	if err := decodeJSON(r, &req); err != nil || req.MemberID == "" {
		writeError(w, http.StatusBadRequest, "invalid_request", "Select a team member to approve.")
		return
	}

	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not approve timesheet.")
		return
	}
	defer tx.Rollback()

	// Approving locks every entry, and a locked entry's timer could never be stopped.
	var running int
	if err := tx.QueryRowContext(ctx, `
		SELECT COUNT(*) FROM time_segments ts
		JOIN time_entries te ON te.id = ts.time_entry_id
		WHERE te.workspace_id = ? AND te.member_id = ? AND te.entry_date >= ? AND te.entry_date <= ?
		  AND te.deleted_at IS NULL AND ts.ended_at IS NULL AND ts.deleted_at IS NULL
	`, mc.WorkspaceID, req.MemberID, weekStart, weekEnd).Scan(&running); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not approve timesheet.")
		return
	}
	if running > 0 {
		writeError(w, http.StatusConflict, "timer_running", "A timer is still running in this week. Approve it after the timer stops.")
		return
	}

	now := s.nowRFC3339()
	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not approve timesheet.")
		return
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO timesheet_weeks (id, workspace_id, member_id, week_start_date, status, reviewed_by, reviewed_at, return_note, sync_seq, updated_at)
		VALUES (?, ?, ?, ?, 'approved', ?, ?, '', ?, ?)
		ON CONFLICT(workspace_id, member_id, week_start_date) DO UPDATE SET
			status = 'approved',
			reviewed_by = excluded.reviewed_by,
			reviewed_at = excluded.reviewed_at,
			return_note = '',
			sync_seq = excluded.sync_seq,
			updated_at = excluded.updated_at
	`, newID(), mc.WorkspaceID, req.MemberID, weekStart, mc.MemberID, now, seq, now); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not approve timesheet.")
		return
	}

	// Lock all non-invoiced entries for that member in the approved week.
	if _, err := tx.ExecContext(ctx, `
		UPDATE time_entries
		SET locked_reason = 'approved', sync_seq = ?, updated_at = ?
		WHERE workspace_id = ? AND member_id = ? AND entry_date >= ? AND entry_date <= ?
		  AND invoice_id IS NULL AND deleted_at IS NULL
	`, seq, now, mc.WorkspaceID, req.MemberID, weekStart, weekEnd); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not lock approved entries.")
		return
	}
	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not approve timesheet.")
		return
	}
	s.hub.Notify(mc.WorkspaceID, seq)
	writeJSON(w, http.StatusOK, map[string]any{"status": "approved", "sync_seq": seq})
}

func (s *Server) handleReturnTimesheet(w http.ResponseWriter, r *http.Request, mc memberContext) {
	weekStart := r.PathValue("weekStart")
	weekEnd, err := weekEndDate(weekStart)
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid_week", "Use YYYY-MM-DD for the week start date.")
		return
	}
	var req struct {
		MemberID string `json:"member_id"`
		Note     string `json:"note"`
	}
	if err := decodeJSON(r, &req); err != nil || req.MemberID == "" {
		writeError(w, http.StatusBadRequest, "invalid_request", "Select a team member to return the timesheet to.")
		return
	}

	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not return timesheet.")
		return
	}
	defer tx.Rollback()

	now := s.nowRFC3339()
	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not return timesheet.")
		return
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO timesheet_weeks (id, workspace_id, member_id, week_start_date, status, reviewed_by, reviewed_at, return_note, sync_seq, updated_at)
		VALUES (?, ?, ?, ?, 'open', ?, ?, ?, ?, ?)
		ON CONFLICT(workspace_id, member_id, week_start_date) DO UPDATE SET
			status = 'open',
			reviewed_by = excluded.reviewed_by,
			reviewed_at = excluded.reviewed_at,
			return_note = excluded.return_note,
			sync_seq = excluded.sync_seq,
			updated_at = excluded.updated_at
	`, newID(), mc.WorkspaceID, req.MemberID, weekStart, mc.MemberID, now, req.Note, seq, now); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not return timesheet.")
		return
	}
	if _, err := tx.ExecContext(ctx, `
		UPDATE time_entries
		SET locked_reason = 'none', sync_seq = ?, updated_at = ?
		WHERE workspace_id = ? AND member_id = ? AND entry_date >= ? AND entry_date <= ?
		  AND locked_reason = 'approved' AND invoice_id IS NULL AND deleted_at IS NULL
	`, seq, now, mc.WorkspaceID, req.MemberID, weekStart, weekEnd); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not unlock returned entries.")
		return
	}
	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not return timesheet.")
		return
	}
	s.hub.Notify(mc.WorkspaceID, seq)
	writeJSON(w, http.StatusOK, map[string]any{"status": "open", "sync_seq": seq})
}

func (s *Server) handleUnlockEntry(w http.ResponseWriter, r *http.Request, mc memberContext) {
	entryID := r.PathValue("entryID")
	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not unlock entry.")
		return
	}
	defer tx.Rollback()

	var invoiceID sql.NullString
	err = tx.QueryRowContext(ctx, `SELECT invoice_id FROM time_entries WHERE id = ? AND workspace_id = ? AND deleted_at IS NULL`, entryID, mc.WorkspaceID).Scan(&invoiceID)
	if errors.Is(err, sql.ErrNoRows) {
		writeError(w, http.StatusNotFound, "not_found", "Time entry not found.")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not load entry.")
		return
	}
	if invoiceID.Valid {
		writeError(w, http.StatusConflict, "entry_invoiced", "Void the invoice before unlocking this entry.")
		return
	}

	now := s.nowRFC3339()
	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not unlock entry.")
		return
	}
	if _, err := tx.ExecContext(ctx, `UPDATE time_entries SET locked_reason = 'none', sync_seq = ?, updated_at = ? WHERE id = ?`, seq, now, entryID); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not unlock entry.")
		return
	}
	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not unlock entry.")
		return
	}
	s.hub.Notify(mc.WorkspaceID, seq)
	writeJSON(w, http.StatusOK, map[string]any{"unlocked": true, "sync_seq": seq})
}

type invoiceBuildReq struct {
	ClientID           string `json:"client_id"`
	FromDate           string `json:"from_date"`
	ToDate             string `json:"to_date"`
	IssueDate          string `json:"issue_date"`
	DueDate            string `json:"due_date"`
	GroupingMode       string `json:"grouping_mode"`
	RoundingMode       string `json:"rounding_mode"`
	IncludeNotes       bool   `json:"include_notes"`
	TaxPercentBps      int64  `json:"tax_percent_bps"`
	DiscountPercentBps int64  `json:"discount_percent_bps"`
	Notes              string `json:"notes"`
}

func (s *Server) queryUninvoicedBillableEntriesTx(ctx context.Context, tx *sql.Tx, workspaceID, clientID, fromDate, toDate string) ([]domain.BillableEntry, error) {
	rows, err := tx.QueryContext(ctx, `
		SELECT te.id, te.entry_date, te.project_id, p.name, te.task_id, t.name,
		       te.member_id, wm.display_name, te.notes, te.billable_rate_cents
		FROM time_entries te
		JOIN projects p ON p.id = te.project_id
		JOIN tasks t ON t.id = te.task_id
		JOIN workspace_members wm ON wm.id = te.member_id
		WHERE te.workspace_id = ? AND p.client_id = ?
		  AND te.billable = 1 AND te.invoice_id IS NULL AND te.deleted_at IS NULL
		  AND te.entry_date >= ? AND te.entry_date <= ?
		  AND NOT EXISTS (
		    SELECT 1 FROM time_segments ts
		    WHERE ts.time_entry_id = te.id AND ts.ended_at IS NULL AND ts.deleted_at IS NULL
		  )
		ORDER BY te.entry_date ASC, te.id ASC
	`, workspaceID, clientID, fromDate, toDate)
	if err != nil {
		return nil, err
	}
	var entries []domain.BillableEntry
	for rows.Next() {
		var e domain.BillableEntry
		if err := rows.Scan(&e.ID, &e.EntryDate, &e.ProjectID, &e.ProjectName, &e.TaskID, &e.TaskName,
			&e.MemberID, &e.MemberName, &e.Notes, &e.BillableRateCents); err != nil {
			rows.Close()
			return nil, err
		}
		entries = append(entries, e)
	}
	rows.Close()

	now := s.clock().UTC()
	for i := range entries {
		segRows, err := tx.QueryContext(ctx, `
			SELECT started_at, ended_at FROM time_segments
			WHERE time_entry_id = ? AND deleted_at IS NULL
		`, entries[i].ID)
		if err != nil {
			return nil, err
		}
		var totalSecs float64
		for segRows.Next() {
			var stStr string
			var endStr sql.NullString
			if err := segRows.Scan(&stStr, &endStr); err == nil {
				st, err1 := time.Parse(time.RFC3339Nano, stStr)
				if err1 != nil {
					continue
				}
				et := now
				if endStr.Valid {
					if parsed, err2 := time.Parse(time.RFC3339Nano, endStr.String); err2 == nil {
						et = parsed
					}
				}
				if et.After(st) {
					totalSecs += et.Sub(st).Seconds()
				}
			}
		}
		segRows.Close()
		entries[i].DurationMinutes = int64(math.Round(totalSecs / 60.0))
	}
	return entries, nil
}

func (s *Server) handlePreviewInvoice(w http.ResponseWriter, r *http.Request, mc memberContext) {
	var req invoiceBuildReq
	if err := decodeJSON(r, &req); err != nil || req.ClientID == "" || len(req.FromDate) != 10 || len(req.ToDate) != 10 {
		writeError(w, http.StatusBadRequest, "invalid_request", "Choose a client and valid date range.")
		return
	}
	if req.GroupingMode == "" {
		req.GroupingMode = string(domain.GroupByTask)
	}
	if req.RoundingMode == "" {
		req.RoundingMode = string(domain.RoundingNone)
	}

	tx, err := s.store.DB.BeginTx(r.Context(), nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not preview invoice.")
		return
	}
	defer tx.Rollback()

	entries, err := s.queryUninvoicedBillableEntriesTx(r.Context(), tx, mc.WorkspaceID, req.ClientID, req.FromDate, req.ToDate)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not load uninvoiced entries.")
		return
	}
	totals := domain.BuildInvoiceLines(entries, domain.GroupingMode(req.GroupingMode), domain.RoundingMode(req.RoundingMode), req.DiscountPercentBps, req.TaxPercentBps, req.IncludeNotes)
	writeJSON(w, http.StatusOK, map[string]any{
		"entry_count": len(entries),
		"totals":      totals,
	})
}

func (s *Server) handleCreateInvoice(w http.ResponseWriter, r *http.Request, mc memberContext) {
	var req invoiceBuildReq
	if err := decodeJSON(r, &req); err != nil || req.ClientID == "" || len(req.FromDate) != 10 || len(req.ToDate) != 10 {
		writeError(w, http.StatusBadRequest, "invalid_request", "Choose a client and valid date range.")
		return
	}
	if req.GroupingMode == "" {
		req.GroupingMode = string(domain.GroupByTask)
	}
	if req.RoundingMode == "" {
		req.RoundingMode = string(domain.RoundingNone)
	}
	if req.IssueDate == "" {
		req.IssueDate = s.clock().Format("2006-01-02")
	}
	if req.DueDate == "" {
		req.DueDate = s.clock().AddDate(0, 0, 30).Format("2006-01-02")
	}

	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not create invoice.")
		return
	}
	defer tx.Rollback()

	var currency string
	if err := tx.QueryRowContext(ctx, `SELECT currency FROM clients WHERE id = ? AND workspace_id = ? AND deleted_at IS NULL`, req.ClientID, mc.WorkspaceID).Scan(&currency); err != nil {
		writeError(w, http.StatusNotFound, "client_not_found", "Client not found.")
		return
	}

	entries, err := s.queryUninvoicedBillableEntriesTx(ctx, tx, mc.WorkspaceID, req.ClientID, req.FromDate, req.ToDate)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not load uninvoiced entries.")
		return
	}
	if len(entries) == 0 {
		writeError(w, http.StatusConflict, "no_billable_entries", "There are no uninvoiced billable entries in that date range.")
		return
	}

	totals := domain.BuildInvoiceLines(entries, domain.GroupingMode(req.GroupingMode), domain.RoundingMode(req.RoundingMode), req.DiscountPercentBps, req.TaxPercentBps, req.IncludeNotes)

	now := s.nowRFC3339()
	var prefix string
	var nextNum int64
	var businessJSON string
	var seq int64
	if err := tx.QueryRowContext(ctx, `
		UPDATE workspaces
		SET next_invoice_number = next_invoice_number + 1,
		    sync_seq = sync_seq + 1,
		    updated_at = ?
		WHERE id = ?
		RETURNING invoice_prefix, next_invoice_number - 1, business_profile_json, sync_seq
	`, now, mc.WorkspaceID).Scan(&prefix, &nextNum, &businessJSON, &seq); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not allocate invoice number.")
		return
	}

	invoiceID := newID()
	invoiceNumber := fmt.Sprintf("%s%04d", prefix, nextNum)

	if _, err := tx.ExecContext(ctx, `
		INSERT INTO invoices (
			id, workspace_id, client_id, invoice_number, status, issue_date, due_date, currency,
			grouping_mode, rounding_mode, tax_percent_bps, discount_percent_bps,
			subtotal_cents, tax_cents, total_cents, notes, business_snapshot_json, sync_seq, updated_at
		) VALUES (?, ?, ?, ?, 'draft', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
	`, invoiceID, mc.WorkspaceID, req.ClientID, invoiceNumber, req.IssueDate, req.DueDate, currency,
		req.GroupingMode, req.RoundingMode, req.TaxPercentBps, req.DiscountPercentBps,
		totals.SubtotalCents, totals.TaxCents, totals.TotalCents, req.Notes, businessJSON, seq, now); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save invoice.")
		return
	}

	for idx, li := range totals.Lines {
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO invoice_line_items (id, workspace_id, invoice_id, sort_order, description, quantity_minutes, unit_rate_cents, amount_cents, sync_seq)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
		`, newID(), mc.WorkspaceID, invoiceID, idx, li.Description, li.QuantityMinutes, li.UnitRateCents, li.AmountCents, seq); err != nil {
			writeError(w, http.StatusInternalServerError, "server_error", "Could not save invoice lines.")
			return
		}
	}

	// Atomically lock every included entry so it can never be double-billed.
	for _, e := range entries {
		res, err := tx.ExecContext(ctx, `
			UPDATE time_entries
			SET invoice_id = ?, locked_reason = 'invoiced', sync_seq = ?, updated_at = ?
			WHERE id = ? AND invoice_id IS NULL
		`, invoiceID, seq, now, e.ID)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "server_error", "Could not lock billed entries.")
			return
		}
		if n, _ := res.RowsAffected(); n != 1 {
			writeError(w, http.StatusConflict, "entry_already_invoiced", "One or more entries were already invoiced. Refresh and try again.")
			return
		}
	}

	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not finish creating invoice.")
		return
	}
	s.hub.Notify(mc.WorkspaceID, seq)
	writeJSON(w, http.StatusCreated, map[string]any{
		"id":             invoiceID,
		"invoice_number": invoiceNumber,
		"status":         "draft",
		"entry_count":    len(entries),
		"totals":         totals,
		"sync_seq":       seq,
	})
}

func (s *Server) handleUpdateInvoice(w http.ResponseWriter, r *http.Request, mc memberContext) {
	invoiceID := r.PathValue("invoiceID")
	var req struct {
		Status  *string `json:"status"`
		DueDate *string `json:"due_date"`
		Notes   *string `json:"notes"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "Could not read invoice updates.")
		return
	}
	if req.Status != nil && *req.Status != "draft" && *req.Status != "sent" && *req.Status != "paid" {
		writeError(w, http.StatusBadRequest, "invalid_status", "Use Draft, Sent, or Paid (or void the invoice separately).")
		return
	}

	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update invoice.")
		return
	}
	defer tx.Rollback()

	now := s.nowRFC3339()
	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update invoice.")
		return
	}
	var sentAt, paidAt any
	if req.Status != nil && *req.Status == "sent" {
		sentAt = now
	}
	if req.Status != nil && *req.Status == "paid" {
		paidAt = now
	}
	res, err := tx.ExecContext(ctx, `
		UPDATE invoices
		SET status = COALESCE(?, status),
		    due_date = COALESCE(?, due_date),
		    notes = COALESCE(?, notes),
		    sent_at = COALESCE(?, sent_at),
		    paid_at = COALESCE(?, paid_at),
		    sync_seq = ?,
		    updated_at = ?
		WHERE id = ? AND workspace_id = ? AND status != 'void' AND deleted_at IS NULL
	`, req.Status, req.DueDate, req.Notes, sentAt, paidAt, seq, now, invoiceID, mc.WorkspaceID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update invoice.")
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		writeError(w, http.StatusNotFound, "not_found", "Invoice not found or already voided.")
		return
	}
	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update invoice.")
		return
	}
	s.hub.Notify(mc.WorkspaceID, seq)
	writeJSON(w, http.StatusOK, map[string]any{"id": invoiceID, "sync_seq": seq})
}

func (s *Server) handleVoidInvoice(w http.ResponseWriter, r *http.Request, mc memberContext) {
	invoiceID := r.PathValue("invoiceID")
	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not void invoice.")
		return
	}
	defer tx.Rollback()

	now := s.nowRFC3339()
	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not void invoice.")
		return
	}
	res, err := tx.ExecContext(ctx, `
		UPDATE invoices SET status = 'void', sync_seq = ?, updated_at = ?
		WHERE id = ? AND workspace_id = ? AND status != 'void' AND deleted_at IS NULL
	`, seq, now, invoiceID, mc.WorkspaceID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not void invoice.")
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		writeError(w, http.StatusNotFound, "not_found", "Invoice not found or already voided.")
		return
	}

	// Release invoiced entries back to uninvoiced so they can be billed again.
	if _, err := tx.ExecContext(ctx, `
		UPDATE time_entries
		SET invoice_id = NULL, locked_reason = 'none', sync_seq = ?, updated_at = ?
		WHERE workspace_id = ? AND invoice_id = ?
	`, seq, now, mc.WorkspaceID, invoiceID); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not release invoiced entries.")
		return
	}
	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not void invoice.")
		return
	}
	s.hub.Notify(mc.WorkspaceID, seq)
	writeJSON(w, http.StatusOK, map[string]any{"status": "void", "sync_seq": seq})
}

// handleImportWorkspace migrates a Local solo SQLite workspace snapshot to a server workspace atomically.
func (s *Server) handleImportWorkspace(w http.ResponseWriter, r *http.Request, auth authContext) {
	var req struct {
		Workspace struct {
			ID                   string `json:"id"`
			Name                 string `json:"name"`
			TimerMode            string `json:"timer_mode"`
			WeekStartDay         int    `json:"week_start_day"`
			ApprovalsEnabled     bool   `json:"approvals_enabled"`
			DefaultCurrency      string `json:"default_currency"`
			IdleThresholdMinutes int    `json:"idle_threshold_minutes"`
			InvoicePrefix        string `json:"invoice_prefix"`
			NextInvoiceNumber    int64  `json:"next_invoice_number"`
			BusinessProfileJSON  string `json:"business_profile_json"`
		} `json:"workspace"`
		Clients []struct {
			ID              string `json:"id"`
			Name            string `json:"name"`
			Address         string `json:"address"`
			Email           string `json:"email"`
			Currency        string `json:"currency"`
			DefaultRounding string `json:"default_rounding"`
			Archived        bool   `json:"archived"`
		} `json:"clients"`
		Projects []struct {
			ID              string `json:"id"`
			ClientID        string `json:"client_id"`
			Name            string `json:"name"`
			Code            string `json:"code"`
			Billable        bool   `json:"billable"`
			RateMethod      string `json:"rate_method"`
			HourlyRateCents int64  `json:"hourly_rate_cents"`
			Archived        bool   `json:"archived"`
		} `json:"projects"`
		Tasks []struct {
			ID                     string `json:"id"`
			Name                   string `json:"name"`
			DefaultBillable        bool   `json:"default_billable"`
			DefaultHourlyRateCents int64  `json:"default_hourly_rate_cents"`
			Archived               bool   `json:"archived"`
		} `json:"tasks"`
		ProjectTasks []struct {
			ProjectID       string `json:"project_id"`
			TaskID          string `json:"task_id"`
			Billable        bool   `json:"billable"`
			HourlyRateCents *int64 `json:"hourly_rate_cents"`
		} `json:"project_tasks"`
		Member struct {
			DefaultBillableRateCents int64 `json:"default_billable_rate_cents"`
		} `json:"member"`
		CostRates []struct {
			RateCents     int64  `json:"rate_cents"`
			EffectiveFrom string `json:"effective_from"`
		} `json:"member_cost_rates"`
		Invoices []struct {
			ID                 string  `json:"id"`
			ClientID           string  `json:"client_id"`
			InvoiceNumber      string  `json:"invoice_number"`
			Status             string  `json:"status"`
			IssueDate          string  `json:"issue_date"`
			DueDate            string  `json:"due_date"`
			Currency           string  `json:"currency"`
			GroupingMode       string  `json:"grouping_mode"`
			RoundingMode       string  `json:"rounding_mode"`
			TaxPercentBps      int64   `json:"tax_percent_bps"`
			DiscountPercentBps int64   `json:"discount_percent_bps"`
			SubtotalCents      int64   `json:"subtotal_cents"`
			TaxCents           int64   `json:"tax_cents"`
			TotalCents         int64   `json:"total_cents"`
			Notes              string  `json:"notes"`
			SentAt             *string `json:"sent_at"`
			PaidAt             *string `json:"paid_at"`
		} `json:"invoices"`
		InvoiceLines []struct {
			ID              string `json:"id"`
			InvoiceID       string `json:"invoice_id"`
			SortOrder       int    `json:"sort_order"`
			Description     string `json:"description"`
			QuantityMinutes int64  `json:"quantity_minutes"`
			UnitRateCents   int64  `json:"unit_rate_cents"`
			AmountCents     int64  `json:"amount_cents"`
		} `json:"invoice_line_items"`
		TimeEntries []struct {
			ID                string  `json:"id"`
			ProjectID         string  `json:"project_id"`
			TaskID            string  `json:"task_id"`
			EntryDate         string  `json:"entry_date"`
			Notes             string  `json:"notes"`
			Billable          bool    `json:"billable"`
			NonBillable       bool    `json:"non_billable"`
			CreatedAt         string  `json:"created_at"`
			BillableRateCents int64   `json:"billable_rate_cents"`
			CostRateCents     int64   `json:"cost_rate_cents"`
			InvoiceID         *string `json:"invoice_id"`
			LockedReason      string  `json:"locked_reason"`
		} `json:"time_entries"`
		TimeSegments []struct {
			ID          string  `json:"id"`
			TimeEntryID string  `json:"time_entry_id"`
			StartedAt   string  `json:"started_at"`
			EndedAt     *string `json:"ended_at"`
			Source      string  `json:"source"`
		} `json:"time_segments"`
	}
	if err := decodeJSON(r, &req); err != nil || req.Workspace.Name == "" {
		writeError(w, http.StatusBadRequest, "invalid_request", "Invalid workspace import data.")
		return
	}

	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not start migration.")
		return
	}
	defer tx.Rollback()

	now := s.nowRFC3339()
	wsID := req.Workspace.ID
	if wsID == "" {
		wsID = newID()
	}
	if req.Workspace.TimerMode == "" {
		req.Workspace.TimerMode = "duration"
	}
	if req.Workspace.DefaultCurrency == "" {
		req.Workspace.DefaultCurrency = "USD"
	}
	if req.Workspace.IdleThresholdMinutes <= 0 {
		req.Workspace.IdleThresholdMinutes = 15
	}
	if req.Workspace.InvoicePrefix == "" {
		req.Workspace.InvoicePrefix = "INV-"
	}
	if req.Workspace.NextInvoiceNumber <= 0 {
		req.Workspace.NextInvoiceNumber = 1
	}
	if req.Workspace.BusinessProfileJSON == "" {
		req.Workspace.BusinessProfileJSON = "{}"
	}

	const seq = int64(1)
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO workspaces (id, name, timer_mode, week_start_day, approvals_enabled, default_currency, idle_threshold_minutes,
		                        invoice_prefix, next_invoice_number, business_profile_json, sync_seq, created_at, updated_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
	`, wsID, req.Workspace.Name, req.Workspace.TimerMode, req.Workspace.WeekStartDay, boolToInt(req.Workspace.ApprovalsEnabled), req.Workspace.DefaultCurrency,
		req.Workspace.IdleThresholdMinutes, req.Workspace.InvoicePrefix, req.Workspace.NextInvoiceNumber,
		req.Workspace.BusinessProfileJSON, seq, now, now); err != nil {
		writeError(w, http.StatusConflict, "workspace_exists", "This workspace has already been migrated to the server.")
		return
	}

	memberID := newID()
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO workspace_members (id, workspace_id, user_id, display_name, email, role, default_billable_rate_cents, active, sync_seq, updated_at)
		VALUES (?, ?, ?, ?, ?, 'admin', ?, 1, ?, ?)
	`, memberID, wsID, auth.UserID, auth.DisplayName, auth.Email, req.Member.DefaultBillableRateCents, seq, now); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not add you as workspace admin.")
		return
	}
	for _, cr := range req.CostRates {
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO member_cost_rates (id, workspace_id, member_id, rate_cents, effective_from, sync_seq, updated_at)
			VALUES (?, ?, ?, ?, ?, ?, ?)
		`, newID(), wsID, memberID, cr.RateCents, cr.EffectiveFrom, seq, now); err != nil {
			writeError(w, http.StatusBadRequest, "import_failed", "Could not import cost rates.")
			return
		}
	}

	for _, c := range req.Clients {
		if c.Currency == "" {
			c.Currency = req.Workspace.DefaultCurrency
		}
		if c.DefaultRounding == "" {
			c.DefaultRounding = "none"
		}
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO clients (id, workspace_id, name, address, email, currency, default_rounding, archived, sync_seq, updated_at)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
		`, c.ID, wsID, c.Name, c.Address, c.Email, c.Currency, c.DefaultRounding, boolToInt(c.Archived), seq, now); err != nil {
			writeError(w, http.StatusBadRequest, "import_failed", "Could not import clients.")
			return
		}
	}
	for _, p := range req.Projects {
		if p.RateMethod == "" {
			p.RateMethod = "project"
		}
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO projects (id, workspace_id, client_id, name, code, billable, rate_method, hourly_rate_cents, archived, sync_seq, updated_at)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
		`, p.ID, wsID, p.ClientID, p.Name, p.Code, boolToInt(p.Billable), p.RateMethod, p.HourlyRateCents, boolToInt(p.Archived), seq, now); err != nil {
			writeError(w, http.StatusBadRequest, "import_failed", "Could not import projects.")
			return
		}
	}
	for _, t := range req.Tasks {
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO tasks (id, workspace_id, name, default_billable, default_hourly_rate_cents, archived, sync_seq, updated_at)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?)
		`, t.ID, wsID, t.Name, boolToInt(t.DefaultBillable), t.DefaultHourlyRateCents, boolToInt(t.Archived), seq, now); err != nil {
			writeError(w, http.StatusBadRequest, "import_failed", "Could not import tasks.")
			return
		}
	}
	for _, pt := range req.ProjectTasks {
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO project_tasks (id, workspace_id, project_id, task_id, billable, hourly_rate_cents, sync_seq, updated_at)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?)
		`, newID(), wsID, pt.ProjectID, pt.TaskID, boolToInt(pt.Billable), pt.HourlyRateCents, seq, now); err != nil {
			writeError(w, http.StatusBadRequest, "import_failed", "Could not import project tasks.")
			return
		}
	}
	for _, inv := range req.Invoices {
		if inv.Currency == "" {
			inv.Currency = req.Workspace.DefaultCurrency
		}
		if inv.GroupingMode == "" {
			inv.GroupingMode = "task"
		}
		if inv.RoundingMode == "" {
			inv.RoundingMode = "none"
		}
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO invoices (id, workspace_id, client_id, invoice_number, status, issue_date, due_date, currency,
			                      grouping_mode, rounding_mode, tax_percent_bps, discount_percent_bps,
			                      subtotal_cents, tax_cents, total_cents, notes, sent_at, paid_at, sync_seq, updated_at)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
		`, inv.ID, wsID, inv.ClientID, inv.InvoiceNumber, inv.Status, inv.IssueDate, inv.DueDate, inv.Currency,
			inv.GroupingMode, inv.RoundingMode, inv.TaxPercentBps, inv.DiscountPercentBps,
			inv.SubtotalCents, inv.TaxCents, inv.TotalCents, inv.Notes, inv.SentAt, inv.PaidAt, seq, now); err != nil {
			writeError(w, http.StatusBadRequest, "import_failed", "Could not import invoices.")
			return
		}
	}
	for _, li := range req.InvoiceLines {
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO invoice_line_items (id, workspace_id, invoice_id, sort_order, description, quantity_minutes, unit_rate_cents, amount_cents, sync_seq)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
		`, li.ID, wsID, li.InvoiceID, li.SortOrder, li.Description, li.QuantityMinutes, li.UnitRateCents, li.AmountCents, seq); err != nil {
			writeError(w, http.StatusBadRequest, "import_failed", "Could not import invoices.")
			return
		}
	}
	for _, te := range req.TimeEntries {
		if te.LockedReason == "" {
			te.LockedReason = "none"
		}
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO time_entries (id, workspace_id, member_id, project_id, task_id, entry_date, notes, billable, non_billable,
			                          billable_rate_cents, cost_rate_cents, invoice_id, locked_reason, sync_seq, created_at, updated_at)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
		`, te.ID, wsID, memberID, te.ProjectID, te.TaskID, te.EntryDate, te.Notes, boolToInt(te.Billable), boolToInt(te.NonBillable),
			te.BillableRateCents, te.CostRateCents, te.InvoiceID, te.LockedReason, seq, createdAt(te.CreatedAt, now), now); err != nil {
			writeError(w, http.StatusBadRequest, "import_failed", "Could not import time entries.")
			return
		}
	}
	for _, seg := range req.TimeSegments {
		if seg.Source == "" {
			seg.Source = "macos"
		}
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO time_segments (id, workspace_id, time_entry_id, started_at, ended_at, source, sync_seq, updated_at)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?)
		`, seg.ID, wsID, seg.TimeEntryID, seg.StartedAt, seg.EndedAt, seg.Source, seq, now); err != nil {
			writeError(w, http.StatusBadRequest, "import_failed", "Could not import timer segments.")
			return
		}
	}

	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not finish migration.")
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{
		"workspace_id": wsID,
		"member_id":    memberID,
		"sync_seq":     seq,
	})
}
