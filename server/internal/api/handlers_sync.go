package api

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strconv"
	"time"

	"github.com/mikaelweiss/tally/server/internal/db"
)

type syncWorkspace struct {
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
	SyncSeq              int64  `json:"sync_seq"`
}

type syncMember struct {
	ID                       string  `json:"id"`
	WorkspaceID              string  `json:"workspace_id"`
	UserID                   string  `json:"user_id"`
	DisplayName              string  `json:"display_name"`
	Email                    string  `json:"email"`
	Role                     string  `json:"role"`
	DefaultBillableRateCents int64   `json:"default_billable_rate_cents"`
	Active                   bool    `json:"active"`
	SyncSeq                  int64   `json:"sync_seq"`
	DeletedAt                *string `json:"deleted_at,omitempty"`
}

type syncCostRate struct {
	ID            string  `json:"id"`
	WorkspaceID   string  `json:"workspace_id"`
	MemberID      string  `json:"member_id"`
	RateCents     int64   `json:"rate_cents"`
	EffectiveFrom string  `json:"effective_from"`
	SyncSeq       int64   `json:"sync_seq"`
	DeletedAt     *string `json:"deleted_at,omitempty"`
}

type syncClient struct {
	ID              string  `json:"id"`
	WorkspaceID     string  `json:"workspace_id"`
	Name            string  `json:"name"`
	Address         string  `json:"address"`
	Email           string  `json:"email"`
	Currency        string  `json:"currency"`
	DefaultRounding string  `json:"default_rounding"`
	Archived        bool    `json:"archived"`
	SyncSeq         int64   `json:"sync_seq"`
	DeletedAt       *string `json:"deleted_at,omitempty"`
}

type syncProject struct {
	ID              string  `json:"id"`
	WorkspaceID     string  `json:"workspace_id"`
	ClientID        string  `json:"client_id"`
	Name            string  `json:"name"`
	Code            string  `json:"code"`
	Billable        bool    `json:"billable"`
	RateMethod      string  `json:"rate_method"`
	HourlyRateCents int64   `json:"hourly_rate_cents"`
	BudgetType      string  `json:"budget_type"`
	BudgetValue     int64   `json:"budget_value"`
	Archived        bool    `json:"archived"`
	SyncSeq         int64   `json:"sync_seq"`
	DeletedAt       *string `json:"deleted_at,omitempty"`
}

type syncTask struct {
	ID                     string  `json:"id"`
	WorkspaceID            string  `json:"workspace_id"`
	Name                   string  `json:"name"`
	DefaultBillable        bool    `json:"default_billable"`
	DefaultHourlyRateCents int64   `json:"default_hourly_rate_cents"`
	Archived               bool    `json:"archived"`
	SyncSeq                int64   `json:"sync_seq"`
	DeletedAt              *string `json:"deleted_at,omitempty"`
}

type syncProjectTask struct {
	ID              string  `json:"id"`
	WorkspaceID     string  `json:"workspace_id"`
	ProjectID       string  `json:"project_id"`
	TaskID          string  `json:"task_id"`
	Billable        bool    `json:"billable"`
	HourlyRateCents *int64  `json:"hourly_rate_cents,omitempty"`
	SyncSeq         int64   `json:"sync_seq"`
	DeletedAt       *string `json:"deleted_at,omitempty"`
}

type syncProjectMember struct {
	ID                      string  `json:"id"`
	WorkspaceID             string  `json:"workspace_id"`
	ProjectID               string  `json:"project_id"`
	MemberID                string  `json:"member_id"`
	HourlyRateOverrideCents *int64  `json:"hourly_rate_override_cents,omitempty"`
	SyncSeq                 int64   `json:"sync_seq"`
	DeletedAt               *string `json:"deleted_at,omitempty"`
}

type syncTimeEntry struct {
	ID                string  `json:"id"`
	WorkspaceID       string  `json:"workspace_id"`
	MemberID          string  `json:"member_id"`
	ProjectID         string  `json:"project_id"`
	TaskID            string  `json:"task_id"`
	EntryDate         string  `json:"entry_date"`
	Notes             string  `json:"notes"`
	Billable          bool    `json:"billable"`
	NonBillable       bool    `json:"non_billable"`
	CreatedAt         string  `json:"created_at"`
	BillableRateCents int64   `json:"billable_rate_cents"`
	CostRateCents     int64   `json:"cost_rate_cents"`
	InvoiceID         *string `json:"invoice_id,omitempty"`
	LockedReason      string  `json:"locked_reason"`
	SyncSeq           int64   `json:"sync_seq"`
	DeletedAt         *string `json:"deleted_at,omitempty"`
}

type syncTimeSegment struct {
	ID          string  `json:"id"`
	WorkspaceID string  `json:"workspace_id"`
	TimeEntryID string  `json:"time_entry_id"`
	StartedAt   string  `json:"started_at"`
	EndedAt     *string `json:"ended_at,omitempty"`
	Source      string  `json:"source"`
	SyncSeq     int64   `json:"sync_seq"`
	DeletedAt   *string `json:"deleted_at,omitempty"`
}

type syncTimesheetWeek struct {
	ID            string  `json:"id"`
	WorkspaceID   string  `json:"workspace_id"`
	MemberID      string  `json:"member_id"`
	WeekStartDate string  `json:"week_start_date"`
	Status        string  `json:"status"`
	SubmittedAt   *string `json:"submitted_at,omitempty"`
	ReviewedBy    *string `json:"reviewed_by,omitempty"`
	ReviewedAt    *string `json:"reviewed_at,omitempty"`
	ReturnNote    string  `json:"return_note"`
	SyncSeq       int64   `json:"sync_seq"`
}

type syncInvoice struct {
	ID                 string  `json:"id"`
	WorkspaceID        string  `json:"workspace_id"`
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
	SentAt             *string `json:"sent_at,omitempty"`
	PaidAt             *string `json:"paid_at,omitempty"`
	SyncSeq            int64   `json:"sync_seq"`
	DeletedAt          *string `json:"deleted_at,omitempty"`
}

type syncInvoiceLine struct {
	ID              string `json:"id"`
	WorkspaceID     string `json:"workspace_id"`
	InvoiceID       string `json:"invoice_id"`
	SortOrder       int    `json:"sort_order"`
	Description     string `json:"description"`
	QuantityMinutes int64  `json:"quantity_minutes"`
	UnitRateCents   int64  `json:"unit_rate_cents"`
	AmountCents     int64  `json:"amount_cents"`
	SyncSeq         int64  `json:"sync_seq"`
}

// handleSyncPull returns every entity changed since `since`, strictly filtered by role.
func (s *Server) handleSyncPull(w http.ResponseWriter, r *http.Request, mc memberContext) {
	since := int64(0)
	if q := r.URL.Query().Get("since"); q != "" {
		v, err := strconv.ParseInt(q, 10, 64)
		if err != nil || v < 0 {
			writeError(w, http.StatusBadRequest, "invalid_cursor", "Invalid sync cursor.")
			return
		}
		since = v
	}

	ctx := r.Context()
	isAdmin := mc.Role == "admin"

	var ws syncWorkspace
	var appInt int
	if err := s.store.DB.QueryRowContext(ctx, `
		SELECT id, name, timer_mode, week_start_day, approvals_enabled, default_currency,
		       idle_threshold_minutes, invoice_prefix, next_invoice_number, business_profile_json, sync_seq
		FROM workspaces WHERE id = ?
	`, mc.WorkspaceID).Scan(
		&ws.ID, &ws.Name, &ws.TimerMode, &ws.WeekStartDay, &appInt, &ws.DefaultCurrency,
		&ws.IdleThresholdMinutes, &ws.InvoicePrefix, &ws.NextInvoiceNumber, &ws.BusinessProfileJSON, &ws.SyncSeq,
	); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not load workspace state.")
		return
	}
	ws.ApprovalsEnabled = appInt == 1

	// Determine allowed project IDs for members so unassigned projects never leak.
	assignedProjects := map[string]bool{}
	if !isAdmin {
		rows, err := s.store.DB.QueryContext(ctx, `
			SELECT project_id FROM project_members
			WHERE workspace_id = ? AND member_id = ? AND deleted_at IS NULL
		`, mc.WorkspaceID, mc.MemberID)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "server_error", "Could not load project assignments.")
			return
		}
		for rows.Next() {
			var pid string
			if err := rows.Scan(&pid); err == nil {
				assignedProjects[pid] = true
			}
		}
		rows.Close()
	}

	// Members
	members := make([]syncMember, 0)
	if mRows, err := s.store.DB.QueryContext(ctx, `
		SELECT id, user_id, display_name, email, role, default_billable_rate_cents, active, sync_seq, deleted_at
		FROM workspace_members WHERE workspace_id = ? AND sync_seq > ?
	`, mc.WorkspaceID, since); err == nil {
		for mRows.Next() {
			m := syncMember{WorkspaceID: mc.WorkspaceID}
			var act int
			var del sql.NullString
			if err := mRows.Scan(&m.ID, &m.UserID, &m.DisplayName, &m.Email, &m.Role, &m.DefaultBillableRateCents, &act, &m.SyncSeq, &del); err == nil {
				m.Active = act == 1
				if del.Valid {
					m.DeletedAt = &del.String
				}
				if !isAdmin {
					m.DefaultBillableRateCents = 0
					if m.ID != mc.MemberID {
						continue
					}
				}
				members = append(members, m)
			}
		}
		mRows.Close()
	}

	// Cost rates (Admin only!)
	costRates := make([]syncCostRate, 0)
	if isAdmin {
		if cRows, err := s.store.DB.QueryContext(ctx, `
			SELECT id, member_id, rate_cents, effective_from, sync_seq, deleted_at
			FROM member_cost_rates WHERE workspace_id = ? AND sync_seq > ?
		`, mc.WorkspaceID, since); err == nil {
			for cRows.Next() {
				c := syncCostRate{WorkspaceID: mc.WorkspaceID}
				var del sql.NullString
				if err := cRows.Scan(&c.ID, &c.MemberID, &c.RateCents, &c.EffectiveFrom, &c.SyncSeq, &del); err == nil {
					if del.Valid {
						c.DeletedAt = &del.String
					}
					costRates = append(costRates, c)
				}
			}
			cRows.Close()
		}
	}

	// Projects
	projects := make([]syncProject, 0)
	visibleClients := map[string]bool{}
	if pRows, err := s.store.DB.QueryContext(ctx, `
		SELECT id, client_id, name, code, billable, rate_method, hourly_rate_cents, budget_type, budget_value, archived, sync_seq, deleted_at
		FROM projects WHERE workspace_id = ? AND sync_seq > ?
	`, mc.WorkspaceID, since); err == nil {
		for pRows.Next() {
			p := syncProject{WorkspaceID: mc.WorkspaceID}
			var bill, arch int
			var del sql.NullString
			if err := pRows.Scan(&p.ID, &p.ClientID, &p.Name, &p.Code, &bill, &p.RateMethod, &p.HourlyRateCents, &p.BudgetType, &p.BudgetValue, &arch, &p.SyncSeq, &del); err == nil {
				if !isAdmin && !assignedProjects[p.ID] {
					continue
				}
				p.Billable = bill == 1
				p.Archived = arch == 1
				if del.Valid {
					p.DeletedAt = &del.String
				}
				if !isAdmin {
					p.HourlyRateCents = 0
					p.BudgetValue = 0
				}
				visibleClients[p.ClientID] = true
				projects = append(projects, p)
			}
		}
		pRows.Close()
	}

	// Clients
	clients := make([]syncClient, 0)
	if clRows, err := s.store.DB.QueryContext(ctx, `
		SELECT id, name, address, email, currency, default_rounding, archived, sync_seq, deleted_at
		FROM clients WHERE workspace_id = ? AND sync_seq > ?
	`, mc.WorkspaceID, since); err == nil {
		for clRows.Next() {
			c := syncClient{WorkspaceID: mc.WorkspaceID}
			var arch int
			var del sql.NullString
			if err := clRows.Scan(&c.ID, &c.Name, &c.Address, &c.Email, &c.Currency, &c.DefaultRounding, &arch, &c.SyncSeq, &del); err == nil {
				if !isAdmin && !visibleClients[c.ID] {
					continue
				}
				c.Archived = arch == 1
				if del.Valid {
					c.DeletedAt = &del.String
				}
				if !isAdmin {
					c.Address = ""
					c.Email = ""
				}
				clients = append(clients, c)
			}
		}
		clRows.Close()
	}

	// Tasks
	tasks := make([]syncTask, 0)
	if tRows, err := s.store.DB.QueryContext(ctx, `
		SELECT id, name, default_billable, default_hourly_rate_cents, archived, sync_seq, deleted_at
		FROM tasks WHERE workspace_id = ? AND sync_seq > ?
	`, mc.WorkspaceID, since); err == nil {
		for tRows.Next() {
			t := syncTask{WorkspaceID: mc.WorkspaceID}
			var bill, arch int
			var del sql.NullString
			if err := tRows.Scan(&t.ID, &t.Name, &bill, &t.DefaultHourlyRateCents, &arch, &t.SyncSeq, &del); err == nil {
				t.DefaultBillable = bill == 1
				t.Archived = arch == 1
				if del.Valid {
					t.DeletedAt = &del.String
				}
				if !isAdmin {
					t.DefaultHourlyRateCents = 0
				}
				tasks = append(tasks, t)
			}
		}
		tRows.Close()
	}

	// Project Tasks
	projectTasks := make([]syncProjectTask, 0)
	if ptRows, err := s.store.DB.QueryContext(ctx, `
		SELECT id, project_id, task_id, billable, hourly_rate_cents, sync_seq, deleted_at
		FROM project_tasks WHERE workspace_id = ? AND sync_seq > ?
	`, mc.WorkspaceID, since); err == nil {
		for ptRows.Next() {
			pt := syncProjectTask{WorkspaceID: mc.WorkspaceID}
			var bill int
			var rate sql.NullInt64
			var del sql.NullString
			if err := ptRows.Scan(&pt.ID, &pt.ProjectID, &pt.TaskID, &bill, &rate, &pt.SyncSeq, &del); err == nil {
				if !isAdmin && !assignedProjects[pt.ProjectID] {
					continue
				}
				pt.Billable = bill == 1
				if isAdmin && rate.Valid {
					v := rate.Int64
					pt.HourlyRateCents = &v
				}
				if del.Valid {
					pt.DeletedAt = &del.String
				}
				projectTasks = append(projectTasks, pt)
			}
		}
		ptRows.Close()
	}

	// Project Members
	projectMembers := make([]syncProjectMember, 0)
	if pmRows, err := s.store.DB.QueryContext(ctx, `
		SELECT id, project_id, member_id, hourly_rate_override_cents, sync_seq, deleted_at
		FROM project_members WHERE workspace_id = ? AND sync_seq > ?
	`, mc.WorkspaceID, since); err == nil {
		for pmRows.Next() {
			pm := syncProjectMember{WorkspaceID: mc.WorkspaceID}
			var rate sql.NullInt64
			var del sql.NullString
			if err := pmRows.Scan(&pm.ID, &pm.ProjectID, &pm.MemberID, &rate, &pm.SyncSeq, &del); err == nil {
				if !isAdmin && pm.MemberID != mc.MemberID {
					continue
				}
				if isAdmin && rate.Valid {
					v := rate.Int64
					pm.HourlyRateOverrideCents = &v
				}
				if del.Valid {
					pm.DeletedAt = &del.String
				}
				projectMembers = append(projectMembers, pm)
			}
		}
		pmRows.Close()
	}

	// Time Entries
	entries := make([]syncTimeEntry, 0)
	visibleEntries := map[string]bool{}
	entryQuery := `
		SELECT id, member_id, project_id, task_id, entry_date, notes, billable, non_billable, created_at,
		       billable_rate_cents, cost_rate_cents, invoice_id, locked_reason, sync_seq, deleted_at
		FROM time_entries WHERE workspace_id = ? AND sync_seq > ?`
	entryArgs := []any{mc.WorkspaceID, since}
	if !isAdmin {
		entryQuery += ` AND member_id = ?`
		entryArgs = append(entryArgs, mc.MemberID)
	}
	if eRows, err := s.store.DB.QueryContext(ctx, entryQuery, entryArgs...); err == nil {
		for eRows.Next() {
			e := syncTimeEntry{WorkspaceID: mc.WorkspaceID}
			var bill, nonBill int
			var invID, del sql.NullString
			if err := eRows.Scan(&e.ID, &e.MemberID, &e.ProjectID, &e.TaskID, &e.EntryDate, &e.Notes, &bill, &nonBill, &e.CreatedAt,
				&e.BillableRateCents, &e.CostRateCents, &invID, &e.LockedReason, &e.SyncSeq, &del); err == nil {
				e.Billable = bill == 1
				e.NonBillable = nonBill == 1
				if isAdmin && invID.Valid {
					e.InvoiceID = &invID.String
				}
				if !isAdmin {
					e.BillableRateCents = 0
					e.CostRateCents = 0
				}
				if del.Valid {
					e.DeletedAt = &del.String
				}
				visibleEntries[e.ID] = true
				entries = append(entries, e)
			}
		}
		eRows.Close()
	}

	// Time Segments
	segments := make([]syncTimeSegment, 0)
	segQuery := `
		SELECT ts.id, ts.time_entry_id, ts.started_at, ts.ended_at, ts.source, ts.sync_seq, ts.deleted_at
		FROM time_segments ts
		JOIN time_entries te ON te.id = ts.time_entry_id
		WHERE ts.workspace_id = ? AND ts.sync_seq > ?`
	segArgs := []any{mc.WorkspaceID, since}
	if !isAdmin {
		segQuery += ` AND te.member_id = ?`
		segArgs = append(segArgs, mc.MemberID)
	}
	if sRows, err := s.store.DB.QueryContext(ctx, segQuery, segArgs...); err == nil {
		for sRows.Next() {
			seg := syncTimeSegment{WorkspaceID: mc.WorkspaceID}
			var ended, del sql.NullString
			if err := sRows.Scan(&seg.ID, &seg.TimeEntryID, &seg.StartedAt, &ended, &seg.Source, &seg.SyncSeq, &del); err == nil {
				if ended.Valid {
					seg.EndedAt = &ended.String
				}
				if del.Valid {
					seg.DeletedAt = &del.String
				}
				segments = append(segments, seg)
			}
		}
		sRows.Close()
	}

	// Timesheet Weeks
	weeks := make([]syncTimesheetWeek, 0)
	wkQuery := `
		SELECT id, member_id, week_start_date, status, submitted_at, reviewed_by, reviewed_at, return_note, sync_seq
		FROM timesheet_weeks WHERE workspace_id = ? AND sync_seq > ?`
	wkArgs := []any{mc.WorkspaceID, since}
	if !isAdmin {
		wkQuery += ` AND member_id = ?`
		wkArgs = append(wkArgs, mc.MemberID)
	}
	if wRows, err := s.store.DB.QueryContext(ctx, wkQuery, wkArgs...); err == nil {
		for wRows.Next() {
			wk := syncTimesheetWeek{WorkspaceID: mc.WorkspaceID}
			var sub, revBy, revAt sql.NullString
			if err := wRows.Scan(&wk.ID, &wk.MemberID, &wk.WeekStartDate, &wk.Status, &sub, &revBy, &revAt, &wk.ReturnNote, &wk.SyncSeq); err == nil {
				if sub.Valid {
					wk.SubmittedAt = &sub.String
				}
				if revBy.Valid {
					wk.ReviewedBy = &revBy.String
				}
				if revAt.Valid {
					wk.ReviewedAt = &revAt.String
				}
				weeks = append(weeks, wk)
			}
		}
		wRows.Close()
	}

	// Invoices & line items (Admin only!)
	invoices := make([]syncInvoice, 0)
	invoiceLines := make([]syncInvoiceLine, 0)
	if isAdmin {
		if iRows, err := s.store.DB.QueryContext(ctx, `
			SELECT id, client_id, invoice_number, status, issue_date, due_date, currency,
			       grouping_mode, rounding_mode, tax_percent_bps, discount_percent_bps,
			       subtotal_cents, tax_cents, total_cents, notes, sent_at, paid_at, sync_seq, deleted_at
			FROM invoices WHERE workspace_id = ? AND sync_seq > ?
		`, mc.WorkspaceID, since); err == nil {
			for iRows.Next() {
				inv := syncInvoice{WorkspaceID: mc.WorkspaceID}
				var sent, paid, del sql.NullString
				if err := iRows.Scan(&inv.ID, &inv.ClientID, &inv.InvoiceNumber, &inv.Status, &inv.IssueDate, &inv.DueDate, &inv.Currency,
					&inv.GroupingMode, &inv.RoundingMode, &inv.TaxPercentBps, &inv.DiscountPercentBps,
					&inv.SubtotalCents, &inv.TaxCents, &inv.TotalCents, &inv.Notes, &sent, &paid, &inv.SyncSeq, &del); err == nil {
					if sent.Valid {
						inv.SentAt = &sent.String
					}
					if paid.Valid {
						inv.PaidAt = &paid.String
					}
					if del.Valid {
						inv.DeletedAt = &del.String
					}
					invoices = append(invoices, inv)
				}
			}
			iRows.Close()
		}
		if ilRows, err := s.store.DB.QueryContext(ctx, `
			SELECT id, invoice_id, sort_order, description, quantity_minutes, unit_rate_cents, amount_cents, sync_seq
			FROM invoice_line_items WHERE workspace_id = ? AND sync_seq > ?
		`, mc.WorkspaceID, since); err == nil {
			for ilRows.Next() {
				li := syncInvoiceLine{WorkspaceID: mc.WorkspaceID}
				if err := ilRows.Scan(&li.ID, &li.InvoiceID, &li.SortOrder, &li.Description, &li.QuantityMinutes, &li.UnitRateCents, &li.AmountCents, &li.SyncSeq); err == nil {
					invoiceLines = append(invoiceLines, li)
				}
			}
			ilRows.Close()
		}
	}

	writeJSON(w, http.StatusOK, map[string]any{
		"cursor":    ws.SyncSeq,
		"workspace": ws,
		"changes": map[string]any{
			"members":            members,
			"member_cost_rates":  costRates,
			"clients":            clients,
			"projects":           projects,
			"tasks":              tasks,
			"project_tasks":      projectTasks,
			"project_members":    projectMembers,
			"time_entries":       entries,
			"time_segments":      segments,
			"timesheet_weeks":    weeks,
			"invoices":           invoices,
			"invoice_line_items": invoiceLines,
		},
	})
}

type outboxMutation struct {
	MutationID string          `json:"mutation_id"`
	Type       string          `json:"type"`
	Payload    json.RawMessage `json:"payload"`
}

type mutationResult struct {
	MutationID string `json:"mutation_id"`
	Status     string `json:"status"` // "applied" | "duplicate" | "rejected"
	Code       string `json:"code,omitempty"`
	Message    string `json:"message,omitempty"`
	SyncSeq    int64  `json:"sync_seq,omitempty"`
}

// handlePushMutations drains a client's offline FIFO outbox idempotently.
func (s *Server) handlePushMutations(w http.ResponseWriter, r *http.Request, mc memberContext) {
	var req struct {
		Mutations []outboxMutation `json:"mutations"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "Could not read sync changes.")
		return
	}

	ctx := r.Context()
	results := make([]mutationResult, 0, len(req.Mutations))
	var maxSeq int64

	for _, m := range req.Mutations {
		res := s.applySingleMutation(ctx, mc, m)
		if res.SyncSeq > maxSeq {
			maxSeq = res.SyncSeq
		}
		results = append(results, res)
	}

	if maxSeq > 0 {
		s.hub.Notify(mc.WorkspaceID, maxSeq)
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"results": results,
		"cursor":  maxSeq,
	})
}

func (s *Server) applySingleMutation(ctx context.Context, mc memberContext, m outboxMutation) mutationResult {
	if m.MutationID == "" {
		return mutationResult{MutationID: m.MutationID, Status: "rejected", Code: "missing_id", Message: "Mutation ID is required."}
	}

	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		return mutationResult{MutationID: m.MutationID, Status: "rejected", Code: "server_error", Message: "Could not apply change."}
	}
	defer tx.Rollback()

	// Strict idempotency: if this mutation_id was already processed, return stored result without re-running.
	var cachedJSON string
	err = tx.QueryRowContext(ctx, `
		SELECT result_json FROM processed_mutations WHERE workspace_id = ? AND mutation_id = ?
	`, mc.WorkspaceID, m.MutationID).Scan(&cachedJSON)
	if err == nil {
		var prev mutationResult
		if json.Unmarshal([]byte(cachedJSON), &prev) == nil {
			prev.Status = "duplicate"
			return prev
		}
	}

	now := s.nowRFC3339()
	var res mutationResult

	switch m.Type {
	case "entry.upsert":
		res = s.applyEntryUpsert(ctx, tx, mc, m.MutationID, m.Payload, now)
	case "entry.delete":
		res = s.applyEntryDelete(ctx, tx, mc, m.MutationID, m.Payload, now)
	case "timer.start":
		res = s.applyTimerStart(ctx, tx, mc, m.MutationID, m.Payload, now)
	case "timer.stop":
		res = s.applyTimerStop(ctx, tx, mc, m.MutationID, m.Payload, now)
	case "segment.upsert":
		res = s.applySegmentUpsert(ctx, tx, mc, m.MutationID, m.Payload, now)
	case "segment.delete":
		res = s.applySegmentDelete(ctx, tx, mc, m.MutationID, m.Payload, now)
	default:
		res = mutationResult{MutationID: m.MutationID, Status: "rejected", Code: "unknown_mutation", Message: "Unsupported sync action."}
	}

	rawRes, _ := json.Marshal(res)
	_, _ = tx.ExecContext(ctx, `
		INSERT OR IGNORE INTO processed_mutations (workspace_id, mutation_id, result_json, created_at)
		VALUES (?, ?, ?, ?)
	`, mc.WorkspaceID, m.MutationID, string(rawRes), now)

	if err := tx.Commit(); err != nil {
		return mutationResult{MutationID: m.MutationID, Status: "rejected", Code: "server_error", Message: "Could not save change."}
	}
	return res
}

func (s *Server) ensureProjectAccessTx(ctx context.Context, tx *sql.Tx, mc memberContext, projectID string) error {
	if mc.Role == "admin" {
		var exists int
		if err := tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM projects WHERE id = ? AND workspace_id = ? AND deleted_at IS NULL`, projectID, mc.WorkspaceID).Scan(&exists); err != nil || exists == 0 {
			return errors.New("project not found")
		}
		return nil
	}
	var assigned int
	if err := tx.QueryRowContext(ctx, `
		SELECT COUNT(*) FROM project_members
		WHERE workspace_id = ? AND project_id = ? AND member_id = ? AND deleted_at IS NULL
	`, mc.WorkspaceID, projectID, mc.MemberID).Scan(&assigned); err != nil || assigned == 0 {
		return errors.New("not assigned to project")
	}
	return nil
}

// weekApprovedTx reports whether a date falls in a week that was approved for the member. Approval locks all seven days, including the empty ones.
func weekApprovedTx(ctx context.Context, tx *sql.Tx, workspaceID, memberID, date string) (bool, error) {
	var approved bool
	err := tx.QueryRowContext(ctx, `
		SELECT EXISTS (
			SELECT 1 FROM timesheet_weeks
			WHERE workspace_id = ? AND member_id = ? AND status = 'approved'
			  AND ? BETWEEN week_start_date AND date(week_start_date, '+6 days')
		)
	`, workspaceID, memberID, date).Scan(&approved)
	return approved, err
}

// createdAt is when a device says it made an entry, which can be long before it syncs.
func createdAt(claimed, now string) string {
	if _, err := time.Parse(time.RFC3339, claimed); err != nil {
		return now
	}
	return claimed
}

func (s *Server) applyEntryUpsert(ctx context.Context, tx *sql.Tx, mc memberContext, mutID string, raw json.RawMessage, now string) mutationResult {
	var p struct {
		ID          string `json:"id"`
		ProjectID   string `json:"project_id"`
		TaskID      string `json:"task_id"`
		EntryDate   string `json:"entry_date"`
		Notes       string `json:"notes"`
		NonBillable *bool  `json:"non_billable"`
		CreatedAt   string `json:"created_at"`
	}
	if err := json.Unmarshal(raw, &p); err != nil || p.ID == "" || p.ProjectID == "" || p.TaskID == "" || len(p.EntryDate) != 10 {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "invalid_payload", Message: "Entry is missing required fields."}
	}
	if err := s.ensureProjectAccessTx(ctx, tx, mc, p.ProjectID); err != nil {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "forbidden_project", Message: "You are not assigned to this project."}
	}

	var existingMember, existingDate, lockedReason string
	var existingNonBillable int
	var invoiceID, deletedAt sql.NullString
	err := tx.QueryRowContext(ctx, `
		SELECT member_id, entry_date, locked_reason, invoice_id, non_billable, deleted_at FROM time_entries WHERE id = ? AND workspace_id = ?
	`, p.ID, mc.WorkspaceID).Scan(&existingMember, &existingDate, &lockedReason, &invoiceID, &existingNonBillable, &deletedAt)
	targetMemberID := mc.MemberID
	if err == nil {
		if existingMember != mc.MemberID && mc.Role != "admin" {
			return mutationResult{MutationID: mutID, Status: "rejected", Code: "forbidden", Message: "You can only edit your own time entries."}
		}
		if lockedReason != "none" || invoiceID.Valid {
			return mutationResult{MutationID: mutID, Status: "rejected", Code: "entry_locked", Message: "This entry is locked because it was already approved or invoiced."}
		}
		targetMemberID = existingMember
	} else if !errors.Is(err, sql.ErrNoRows) {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "server_error", Message: "Could not read entry."}
	}

	// An entry an admin unlocked stays editable in its approved week, so only time arriving in the week is checked.
	if deletedAt.Valid || existingDate != p.EntryDate {
		approved, err := weekApprovedTx(ctx, tx, mc.WorkspaceID, targetMemberID, p.EntryDate)
		if err != nil {
			return mutationResult{MutationID: mutID, Status: "rejected", Code: "server_error", Message: "Could not save entry."}
		}
		if approved {
			return mutationResult{MutationID: mutID, Status: "rejected", Code: "week_approved", Message: "That week was already approved. An admin can withdraw the approval."}
		}
	}

	billable, billRate, costRate, err := resolveEntryRatesTx(ctx, tx, mc.WorkspaceID, targetMemberID, p.ProjectID, p.TaskID, p.EntryDate)
	if err != nil {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "invalid_references", Message: "Check that the project and task still exist."}
	}
	nonBillable := existingNonBillable == 1
	if p.NonBillable != nil {
		nonBillable = *p.NonBillable
	}
	if nonBillable {
		billable, billRate = false, 0
	}

	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "server_error", Message: "Could not save entry."}
	}

	_, err = tx.ExecContext(ctx, `
		INSERT INTO time_entries (id, workspace_id, member_id, project_id, task_id, entry_date, notes, billable, non_billable, billable_rate_cents, cost_rate_cents, sync_seq, created_at, updated_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
		ON CONFLICT(id) DO UPDATE SET
			project_id = excluded.project_id,
			task_id = excluded.task_id,
			entry_date = excluded.entry_date,
			notes = excluded.notes,
			billable = excluded.billable,
			non_billable = excluded.non_billable,
			billable_rate_cents = excluded.billable_rate_cents,
			cost_rate_cents = excluded.cost_rate_cents,
			deleted_at = NULL,
			sync_seq = excluded.sync_seq,
			updated_at = excluded.updated_at
	`, p.ID, mc.WorkspaceID, targetMemberID, p.ProjectID, p.TaskID, p.EntryDate, p.Notes, boolToInt(billable), boolToInt(nonBillable), billRate, costRate, seq, createdAt(p.CreatedAt, now), now)
	if err != nil {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "server_error", Message: "Could not save entry."}
	}
	return mutationResult{MutationID: mutID, Status: "applied", SyncSeq: seq}
}

func (s *Server) applyEntryDelete(ctx context.Context, tx *sql.Tx, mc memberContext, mutID string, raw json.RawMessage, now string) mutationResult {
	var p struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal(raw, &p); err != nil || p.ID == "" {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "invalid_payload", Message: "Missing entry ID."}
	}

	var memberID, lockedReason string
	var invoiceID sql.NullString
	err := tx.QueryRowContext(ctx, `
		SELECT member_id, locked_reason, invoice_id FROM time_entries WHERE id = ? AND workspace_id = ? AND deleted_at IS NULL
	`, p.ID, mc.WorkspaceID).Scan(&memberID, &lockedReason, &invoiceID)
	if errors.Is(err, sql.ErrNoRows) {
		return mutationResult{MutationID: mutID, Status: "applied"}
	}
	if err != nil {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "server_error", Message: "Could not read entry."}
	}
	if memberID != mc.MemberID && mc.Role != "admin" {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "forbidden", Message: "You can only delete your own time entries."}
	}
	if lockedReason != "none" || invoiceID.Valid {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "entry_locked", Message: "This entry is locked because it was already approved or invoiced."}
	}

	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "server_error", Message: "Could not delete entry."}
	}
	if _, err := tx.ExecContext(ctx, `UPDATE time_entries SET deleted_at = ?, sync_seq = ?, updated_at = ? WHERE id = ?`, now, seq, now, p.ID); err != nil {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "server_error", Message: "Could not delete entry."}
	}
	_, _ = tx.ExecContext(ctx, `UPDATE time_segments SET deleted_at = ?, sync_seq = ?, updated_at = ? WHERE time_entry_id = ? AND deleted_at IS NULL`, now, seq, now, p.ID)
	return mutationResult{MutationID: mutID, Status: "applied", SyncSeq: seq}
}

// applyTimerStart enforces at most one open segment per member by deterministically closing any earlier open segment.
func (s *Server) applyTimerStart(ctx context.Context, tx *sql.Tx, mc memberContext, mutID string, raw json.RawMessage, now string) mutationResult {
	var p struct {
		SegmentID   string `json:"segment_id"`
		TimeEntryID string `json:"time_entry_id"`
		StartedAt   string `json:"started_at"`
		Source      string `json:"source"`
	}
	if err := json.Unmarshal(raw, &p); err != nil || p.SegmentID == "" || p.TimeEntryID == "" || p.StartedAt == "" {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "invalid_payload", Message: "Timer start is missing required fields."}
	}
	startTime, err := time.Parse(time.RFC3339Nano, p.StartedAt)
	if err != nil {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "invalid_timestamp", Message: "Invalid start timestamp."}
	}
	if p.Source == "" {
		p.Source = "macos"
	}

	var memberID, lockedReason string
	var invoiceID sql.NullString
	err = tx.QueryRowContext(ctx, `
		SELECT member_id, locked_reason, invoice_id FROM time_entries WHERE id = ? AND workspace_id = ? AND deleted_at IS NULL
	`, p.TimeEntryID, mc.WorkspaceID).Scan(&memberID, &lockedReason, &invoiceID)
	if err != nil {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "entry_not_found", Message: "Time entry not found."}
	}
	if memberID != mc.MemberID && mc.Role != "admin" {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "forbidden", Message: "You can only start your own timers."}
	}
	if lockedReason != "none" || invoiceID.Valid {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "entry_locked", Message: "This entry is locked because it was already approved or invoiced."}
	}

	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "server_error", Message: "Could not start timer."}
	}

	// Deterministic single-active-timer reconciliation: close any currently running segment for this member.
	openRows, err := tx.QueryContext(ctx, `
		SELECT ts.id, ts.started_at
		FROM time_segments ts
		JOIN time_entries te ON te.id = ts.time_entry_id
		WHERE ts.workspace_id = ? AND te.member_id = ? AND ts.ended_at IS NULL AND ts.deleted_at IS NULL AND ts.id != ?
	`, mc.WorkspaceID, memberID, p.SegmentID)
	if err != nil {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "server_error", Message: "Could not reconcile active timer."}
	}
	type openSeg struct {
		id, startedAt string
	}
	var toClose []openSeg
	for openRows.Next() {
		var os openSeg
		if err := openRows.Scan(&os.id, &os.startedAt); err == nil {
			toClose = append(toClose, os)
		}
	}
	openRows.Close()

	for _, os := range toClose {
		closeAt := p.StartedAt
		if prevStart, err := time.Parse(time.RFC3339Nano, os.startedAt); err == nil && startTime.Before(prevStart) {
			closeAt = os.startedAt
		}
		if _, err := tx.ExecContext(ctx, `
			UPDATE time_segments SET ended_at = ?, sync_seq = ?, updated_at = ? WHERE id = ?
		`, closeAt, seq, now, os.id); err != nil {
			return mutationResult{MutationID: mutID, Status: "rejected", Code: "server_error", Message: "Could not stop previous timer."}
		}
	}

	if _, err := tx.ExecContext(ctx, `
		INSERT INTO time_segments (id, workspace_id, time_entry_id, started_at, ended_at, source, sync_seq, updated_at)
		VALUES (?, ?, ?, ?, NULL, ?, ?, ?)
		ON CONFLICT(id) DO UPDATE SET
			started_at = excluded.started_at,
			source = excluded.source,
			deleted_at = NULL,
			sync_seq = excluded.sync_seq,
			updated_at = excluded.updated_at
	`, p.SegmentID, mc.WorkspaceID, p.TimeEntryID, p.StartedAt, p.Source, seq, now); err != nil {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "server_error", Message: "Could not start timer."}
	}

	return mutationResult{MutationID: mutID, Status: "applied", SyncSeq: seq}
}

func (s *Server) applyTimerStop(ctx context.Context, tx *sql.Tx, mc memberContext, mutID string, raw json.RawMessage, now string) mutationResult {
	var p struct {
		SegmentID string `json:"segment_id"`
		EndedAt   string `json:"ended_at"`
	}
	if err := json.Unmarshal(raw, &p); err != nil || p.SegmentID == "" || p.EndedAt == "" {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "invalid_payload", Message: "Timer stop is missing required fields."}
	}
	endTime, err := time.Parse(time.RFC3339Nano, p.EndedAt)
	if err != nil {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "invalid_timestamp", Message: "Invalid stop timestamp."}
	}

	var memberID, startedAt, lockedReason string
	var invoiceID sql.NullString
	err = tx.QueryRowContext(ctx, `
		SELECT te.member_id, ts.started_at, te.locked_reason, te.invoice_id
		FROM time_segments ts
		JOIN time_entries te ON te.id = ts.time_entry_id
		WHERE ts.id = ? AND ts.workspace_id = ? AND ts.deleted_at IS NULL
	`, p.SegmentID, mc.WorkspaceID).Scan(&memberID, &startedAt, &lockedReason, &invoiceID)
	if err != nil {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "segment_not_found", Message: "Running timer not found."}
	}
	if memberID != mc.MemberID && mc.Role != "admin" {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "forbidden", Message: "You can only stop your own timers."}
	}
	if lockedReason != "none" || invoiceID.Valid {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "entry_locked", Message: "This entry is locked because it was already approved or invoiced."}
	}

	closeAt := p.EndedAt
	if st, err := time.Parse(time.RFC3339Nano, startedAt); err == nil && endTime.Before(st) {
		closeAt = startedAt
	}

	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "server_error", Message: "Could not stop timer."}
	}
	if _, err := tx.ExecContext(ctx, `
		UPDATE time_segments SET ended_at = ?, sync_seq = ?, updated_at = ? WHERE id = ?
	`, closeAt, seq, now, p.SegmentID); err != nil {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "server_error", Message: "Could not stop timer."}
	}
	return mutationResult{MutationID: mutID, Status: "applied", SyncSeq: seq}
}

// editableEntryTx reports why the caller cannot change time on an entry, or nil when they can.
func editableEntryTx(ctx context.Context, tx *sql.Tx, mc memberContext, mutID, entryID string) *mutationResult {
	var memberID, lockedReason string
	var invoiceID sql.NullString
	if err := tx.QueryRowContext(ctx, `
		SELECT member_id, locked_reason, invoice_id FROM time_entries WHERE id = ? AND workspace_id = ? AND deleted_at IS NULL
	`, entryID, mc.WorkspaceID).Scan(&memberID, &lockedReason, &invoiceID); err != nil {
		return &mutationResult{MutationID: mutID, Status: "rejected", Code: "entry_not_found", Message: "Time entry not found."}
	}
	if memberID != mc.MemberID && mc.Role != "admin" {
		return &mutationResult{MutationID: mutID, Status: "rejected", Code: "forbidden", Message: "You can only edit your own time entries."}
	}
	if lockedReason != "none" || invoiceID.Valid {
		return &mutationResult{MutationID: mutID, Status: "rejected", Code: "entry_locked", Message: "This entry is locked because it was already approved or invoiced."}
	}
	return nil
}

// applySegmentUpsert records a finished span of time. Open spans only come from timer.start, which keeps one per member.
func (s *Server) applySegmentUpsert(ctx context.Context, tx *sql.Tx, mc memberContext, mutID string, raw json.RawMessage, now string) mutationResult {
	var p struct {
		SegmentID   string `json:"segment_id"`
		TimeEntryID string `json:"time_entry_id"`
		StartedAt   string `json:"started_at"`
		EndedAt     string `json:"ended_at"`
		Source      string `json:"source"`
	}
	if err := json.Unmarshal(raw, &p); err != nil || p.SegmentID == "" || p.TimeEntryID == "" {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "invalid_payload", Message: "Time is missing required fields."}
	}
	start, startErr := time.Parse(time.RFC3339Nano, p.StartedAt)
	end, endErr := time.Parse(time.RFC3339Nano, p.EndedAt)
	if startErr != nil || endErr != nil || end.Before(start) {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "invalid_timestamp", Message: "The end time must be after the start time."}
	}
	if p.Source == "" {
		p.Source = "manual"
	}
	if blocked := editableEntryTx(ctx, tx, mc, mutID, p.TimeEntryID); blocked != nil {
		return *blocked
	}
	var existingEntry string
	err := tx.QueryRowContext(ctx, `SELECT time_entry_id FROM time_segments WHERE id = ?`, p.SegmentID).Scan(&existingEntry)
	if err == nil && existingEntry != p.TimeEntryID {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "invalid_payload", Message: "That time belongs to a different entry."}
	}
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "server_error", Message: "Could not save time."}
	}

	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "server_error", Message: "Could not save time."}
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO time_segments (id, workspace_id, time_entry_id, started_at, ended_at, source, sync_seq, updated_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?)
		ON CONFLICT(id) DO UPDATE SET
			started_at = excluded.started_at,
			ended_at = excluded.ended_at,
			deleted_at = NULL,
			sync_seq = excluded.sync_seq,
			updated_at = excluded.updated_at
	`, p.SegmentID, mc.WorkspaceID, p.TimeEntryID, p.StartedAt, p.EndedAt, p.Source, seq, now); err != nil {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "server_error", Message: "Could not save time."}
	}
	return mutationResult{MutationID: mutID, Status: "applied", SyncSeq: seq}
}

func (s *Server) applySegmentDelete(ctx context.Context, tx *sql.Tx, mc memberContext, mutID string, raw json.RawMessage, now string) mutationResult {
	var p struct {
		SegmentID string `json:"segment_id"`
	}
	if err := json.Unmarshal(raw, &p); err != nil || p.SegmentID == "" {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "invalid_payload", Message: "Time is missing required fields."}
	}
	var entryID string
	err := tx.QueryRowContext(ctx, `
		SELECT time_entry_id FROM time_segments WHERE id = ? AND workspace_id = ? AND deleted_at IS NULL
	`, p.SegmentID, mc.WorkspaceID).Scan(&entryID)
	if errors.Is(err, sql.ErrNoRows) {
		return mutationResult{MutationID: mutID, Status: "applied"}
	}
	if err != nil {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "server_error", Message: "Could not remove time."}
	}
	if blocked := editableEntryTx(ctx, tx, mc, mutID, entryID); blocked != nil {
		return *blocked
	}
	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "server_error", Message: "Could not remove time."}
	}
	if _, err := tx.ExecContext(ctx, `
		UPDATE time_segments SET deleted_at = ?, sync_seq = ?, updated_at = ? WHERE id = ?
	`, now, seq, now, p.SegmentID); err != nil {
		return mutationResult{MutationID: mutID, Status: "rejected", Code: "server_error", Message: "Could not remove time."}
	}
	return mutationResult{MutationID: mutID, Status: "applied", SyncSeq: seq}
}

// handleStopActiveTimer stops the caller's currently running segment (used by iOS push notification actions).
func (s *Server) handleStopActiveTimer(w http.ResponseWriter, r *http.Request, mc memberContext) {
	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not stop the active timer.")
		return
	}
	defer tx.Rollback()

	now := s.nowRFC3339()
	var segID string
	err = tx.QueryRowContext(ctx, `
		SELECT ts.id
		FROM time_segments ts
		JOIN time_entries te ON te.id = ts.time_entry_id
		WHERE ts.workspace_id = ? AND te.member_id = ? AND ts.ended_at IS NULL AND ts.deleted_at IS NULL
		LIMIT 1
	`, mc.WorkspaceID, mc.MemberID).Scan(&segID)
	if errors.Is(err, sql.ErrNoRows) {
		writeJSON(w, http.StatusOK, map[string]any{"stopped": false})
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not find the active timer.")
		return
	}

	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not stop the active timer.")
		return
	}
	if _, err := tx.ExecContext(ctx, `
		UPDATE time_segments SET ended_at = ?, sync_seq = ?, updated_at = ? WHERE id = ?
	`, now, seq, now, segID); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not stop the active timer.")
		return
	}
	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not stop the active timer.")
		return
	}
	s.hub.Notify(mc.WorkspaceID, seq)
	writeJSON(w, http.StatusOK, map[string]any{"stopped": true, "segment_id": segID, "sync_seq": seq})
}

// handleEvents streams lightweight {"seq": N} wake-up pings over SSE.
func (s *Server) handleEvents(w http.ResponseWriter, r *http.Request, mc memberContext) {
	flusher, ok := w.(http.Flusher)
	if !ok {
		writeError(w, http.StatusInternalServerError, "streaming_unsupported", "Live sync is unavailable on this connection.")
		return
	}
	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("Connection", "keep-alive")

	ch, cancel := s.hub.Subscribe(mc.WorkspaceID)
	defer cancel()

	var currentSeq int64
	_ = s.store.DB.QueryRowContext(r.Context(), `SELECT sync_seq FROM workspaces WHERE id = ?`, mc.WorkspaceID).Scan(&currentSeq)
	_, _ = fmt.Fprintf(w, "event: sync\ndata: {\"seq\":%d}\n\n", currentSeq)
	flusher.Flush()

	keepalive := time.NewTicker(25 * time.Second)
	defer keepalive.Stop()

	for {
		select {
		case <-r.Context().Done():
			return
		case seq := <-ch:
			_, _ = fmt.Fprintf(w, "event: sync\ndata: {\"seq\":%d}\n\n", seq)
			flusher.Flush()
		case <-keepalive.C:
			_, _ = fmt.Fprint(w, ": ping\n\n")
			flusher.Flush()
		}
	}
}
