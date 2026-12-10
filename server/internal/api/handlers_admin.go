package api

import (
	"net/http"
	"strings"

	"github.com/mikaelweiss/tally/server/internal/db"
)

func (s *Server) handleCreateClient(w http.ResponseWriter, r *http.Request, mc memberContext) {
	var req struct {
		ID              string `json:"id"`
		Name            string `json:"name"`
		Address         string `json:"address"`
		Email           string `json:"email"`
		Currency        string `json:"currency"`
		DefaultRounding string `json:"default_rounding"`
	}
	if err := decodeJSON(r, &req); err != nil || strings.TrimSpace(req.Name) == "" {
		writeError(w, http.StatusBadRequest, "invalid_request", "Enter a client name.")
		return
	}
	if req.ID == "" {
		req.ID = newID()
	}
	if req.Currency == "" {
		req.Currency = "USD"
	}
	if req.DefaultRounding == "" {
		req.DefaultRounding = "none"
	}

	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not create client.")
		return
	}
	defer tx.Rollback()

	now := s.nowRFC3339()
	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not create client.")
		return
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO clients (id, workspace_id, name, address, email, currency, default_rounding, sync_seq, updated_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
	`, req.ID, mc.WorkspaceID, strings.TrimSpace(req.Name), req.Address, req.Email, req.Currency, req.DefaultRounding, seq, now); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save client.")
		return
	}
	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save client.")
		return
	}
	s.hub.Notify(mc.WorkspaceID, seq)
	writeJSON(w, http.StatusCreated, map[string]any{"id": req.ID, "sync_seq": seq})
}

func (s *Server) handleUpdateClient(w http.ResponseWriter, r *http.Request, mc memberContext) {
	clientID := r.PathValue("clientID")
	var req struct {
		Name            *string `json:"name"`
		Address         *string `json:"address"`
		Email           *string `json:"email"`
		Currency        *string `json:"currency"`
		DefaultRounding *string `json:"default_rounding"`
		Archived        *bool   `json:"archived"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "Could not read client updates.")
		return
	}

	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update client.")
		return
	}
	defer tx.Rollback()

	now := s.nowRFC3339()
	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update client.")
		return
	}
	var archVal any
	if req.Archived != nil {
		archVal = boolToInt(*req.Archived)
	}
	res, err := tx.ExecContext(ctx, `
		UPDATE clients
		SET name = COALESCE(?, name),
		    address = COALESCE(?, address),
		    email = COALESCE(?, email),
		    currency = COALESCE(?, currency),
		    default_rounding = COALESCE(?, default_rounding),
		    archived = COALESCE(?, archived),
		    sync_seq = ?,
		    updated_at = ?
		WHERE id = ? AND workspace_id = ? AND deleted_at IS NULL
	`, req.Name, req.Address, req.Email, req.Currency, req.DefaultRounding, archVal, seq, now, clientID, mc.WorkspaceID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update client.")
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		writeError(w, http.StatusNotFound, "not_found", "Client not found.")
		return
	}
	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update client.")
		return
	}
	s.hub.Notify(mc.WorkspaceID, seq)
	writeJSON(w, http.StatusOK, map[string]any{"id": clientID, "sync_seq": seq})
}

func (s *Server) handleCreateProject(w http.ResponseWriter, r *http.Request, mc memberContext) {
	var req struct {
		ID              string `json:"id"`
		ClientID        string `json:"client_id"`
		Name            string `json:"name"`
		Code            string `json:"code"`
		Billable        *bool  `json:"billable"`
		RateMethod      string `json:"rate_method"`
		HourlyRateCents int64  `json:"hourly_rate_cents"`
		BudgetType      string `json:"budget_type"`
		BudgetValue     int64  `json:"budget_value"`
	}
	if err := decodeJSON(r, &req); err != nil || strings.TrimSpace(req.Name) == "" || req.ClientID == "" {
		writeError(w, http.StatusBadRequest, "invalid_request", "Select a client and enter a project name.")
		return
	}
	if req.ID == "" {
		req.ID = newID()
	}
	billable := true
	if req.Billable != nil {
		billable = *req.Billable
	}
	if req.RateMethod == "" {
		req.RateMethod = "project"
	}
	if req.BudgetType == "" {
		req.BudgetType = "none"
	}

	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not create project.")
		return
	}
	defer tx.Rollback()

	now := s.nowRFC3339()
	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not create project.")
		return
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO projects (id, workspace_id, client_id, name, code, billable, rate_method, hourly_rate_cents, budget_type, budget_value, sync_seq, updated_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
	`, req.ID, mc.WorkspaceID, req.ClientID, strings.TrimSpace(req.Name), req.Code, boolToInt(billable), req.RateMethod, req.HourlyRateCents, req.BudgetType, req.BudgetValue, seq, now); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_project", "Could not save project. Check that the client exists.")
		return
	}
	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save project.")
		return
	}
	s.hub.Notify(mc.WorkspaceID, seq)
	writeJSON(w, http.StatusCreated, map[string]any{"id": req.ID, "sync_seq": seq})
}

func (s *Server) handleUpdateProject(w http.ResponseWriter, r *http.Request, mc memberContext) {
	projectID := r.PathValue("projectID")
	var req struct {
		Name            *string `json:"name"`
		Billable        *bool   `json:"billable"`
		RateMethod      *string `json:"rate_method"`
		HourlyRateCents *int64  `json:"hourly_rate_cents"`
		Archived        *bool   `json:"archived"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "Could not read project updates.")
		return
	}

	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update project.")
		return
	}
	defer tx.Rollback()

	now := s.nowRFC3339()
	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update project.")
		return
	}
	var billVal, archVal any
	if req.Billable != nil {
		billVal = boolToInt(*req.Billable)
	}
	if req.Archived != nil {
		archVal = boolToInt(*req.Archived)
	}
	res, err := tx.ExecContext(ctx, `
		UPDATE projects
		SET name = COALESCE(?, name),
		    billable = COALESCE(?, billable),
		    rate_method = COALESCE(?, rate_method),
		    hourly_rate_cents = COALESCE(?, hourly_rate_cents),
		    archived = COALESCE(?, archived),
		    sync_seq = ?,
		    updated_at = ?
		WHERE id = ? AND workspace_id = ? AND deleted_at IS NULL
	`, req.Name, billVal, req.RateMethod, req.HourlyRateCents, archVal, seq, now, projectID, mc.WorkspaceID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update project.")
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		writeError(w, http.StatusNotFound, "not_found", "Project not found.")
		return
	}
	if err := refreshUnlockedRatesTx(ctx, tx, mc.WorkspaceID, projectID, "", "", seq, now); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update time for this project.")
		return
	}
	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update project.")
		return
	}
	s.hub.Notify(mc.WorkspaceID, seq)
	writeJSON(w, http.StatusOK, map[string]any{"id": projectID, "sync_seq": seq})
}

func (s *Server) handleCreateTask(w http.ResponseWriter, r *http.Request, mc memberContext) {
	var req struct {
		ID                     string `json:"id"`
		Name                   string `json:"name"`
		DefaultBillable        *bool  `json:"default_billable"`
		DefaultHourlyRateCents int64  `json:"default_hourly_rate_cents"`
	}
	if err := decodeJSON(r, &req); err != nil || strings.TrimSpace(req.Name) == "" {
		writeError(w, http.StatusBadRequest, "invalid_request", "Enter a task name.")
		return
	}
	if req.ID == "" {
		req.ID = newID()
	}
	billable := true
	if req.DefaultBillable != nil {
		billable = *req.DefaultBillable
	}

	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not create task.")
		return
	}
	defer tx.Rollback()

	now := s.nowRFC3339()
	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not create task.")
		return
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO tasks (id, workspace_id, name, default_billable, default_hourly_rate_cents, sync_seq, updated_at)
		VALUES (?, ?, ?, ?, ?, ?, ?)
	`, req.ID, mc.WorkspaceID, strings.TrimSpace(req.Name), boolToInt(billable), req.DefaultHourlyRateCents, seq, now); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save task.")
		return
	}
	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save task.")
		return
	}
	s.hub.Notify(mc.WorkspaceID, seq)
	writeJSON(w, http.StatusCreated, map[string]any{"id": req.ID, "sync_seq": seq})
}

func (s *Server) handleUpsertProjectTask(w http.ResponseWriter, r *http.Request, mc memberContext) {
	projectID := r.PathValue("projectID")
	taskID := r.PathValue("taskID")
	var req struct {
		Billable        *bool  `json:"billable"`
		HourlyRateCents *int64 `json:"hourly_rate_cents"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "Could not read task settings.")
		return
	}
	billable := true
	if req.Billable != nil {
		billable = *req.Billable
	}

	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not assign task.")
		return
	}
	defer tx.Rollback()

	now := s.nowRFC3339()
	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not assign task.")
		return
	}
	var rateVal any
	if req.HourlyRateCents != nil {
		rateVal = *req.HourlyRateCents
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO project_tasks (id, workspace_id, project_id, task_id, billable, hourly_rate_cents, sync_seq, updated_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?)
		ON CONFLICT(project_id, task_id) DO UPDATE SET
			billable = excluded.billable,
			hourly_rate_cents = excluded.hourly_rate_cents,
			deleted_at = NULL,
			sync_seq = excluded.sync_seq,
			updated_at = excluded.updated_at
	`, newID(), mc.WorkspaceID, projectID, taskID, boolToInt(billable), rateVal, seq, now); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_assignment", "Could not assign task to project.")
		return
	}
	if err := refreshUnlockedRatesTx(ctx, tx, mc.WorkspaceID, projectID, taskID, "", seq, now); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update time for this project.")
		return
	}
	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not assign task.")
		return
	}
	s.hub.Notify(mc.WorkspaceID, seq)
	writeJSON(w, http.StatusOK, map[string]any{"sync_seq": seq})
}

func (s *Server) handleUpsertProjectMember(w http.ResponseWriter, r *http.Request, mc memberContext) {
	projectID := r.PathValue("projectID")
	memberID := r.PathValue("memberID")
	var req struct {
		HourlyRateOverrideCents *int64 `json:"hourly_rate_override_cents"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "Could not read member assignment.")
		return
	}

	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not assign member.")
		return
	}
	defer tx.Rollback()

	now := s.nowRFC3339()
	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not assign member.")
		return
	}
	var overrideVal any
	if req.HourlyRateOverrideCents != nil {
		overrideVal = *req.HourlyRateOverrideCents
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO project_members (id, workspace_id, project_id, member_id, hourly_rate_override_cents, sync_seq, updated_at)
		VALUES (?, ?, ?, ?, ?, ?, ?)
		ON CONFLICT(project_id, member_id) DO UPDATE SET
			hourly_rate_override_cents = excluded.hourly_rate_override_cents,
			deleted_at = NULL,
			sync_seq = excluded.sync_seq,
			updated_at = excluded.updated_at
	`, newID(), mc.WorkspaceID, projectID, memberID, overrideVal, seq, now); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_assignment", "Could not assign member to project.")
		return
	}
	// A newly assigned member's cursor is already past these rows, so they need a fresh sync_seq to be delivered.
	for _, stmt := range []string{
		`UPDATE projects SET sync_seq = ? WHERE id = ? AND workspace_id = ?`,
		`UPDATE clients SET sync_seq = ? WHERE id = (SELECT client_id FROM projects WHERE id = ?) AND workspace_id = ?`,
		`UPDATE project_tasks SET sync_seq = ? WHERE project_id = ? AND workspace_id = ?`,
	} {
		if _, err := tx.ExecContext(ctx, stmt, seq, projectID, mc.WorkspaceID); err != nil {
			writeError(w, http.StatusInternalServerError, "server_error", "Could not assign member.")
			return
		}
	}
	if err := refreshUnlockedRatesTx(ctx, tx, mc.WorkspaceID, projectID, "", memberID, seq, now); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update time for this project.")
		return
	}
	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not assign member.")
		return
	}
	s.hub.Notify(mc.WorkspaceID, seq)
	writeJSON(w, http.StatusOK, map[string]any{"sync_seq": seq})
}

func (s *Server) handleUpdateMember(w http.ResponseWriter, r *http.Request, mc memberContext) {
	memberID := r.PathValue("memberID")
	var req struct {
		DisplayName              *string `json:"display_name"`
		Role                     *string `json:"role"`
		DefaultBillableRateCents *int64  `json:"default_billable_rate_cents"`
		Active                   *bool   `json:"active"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "Could not read member changes.")
		return
	}
	if req.Role != nil && *req.Role != "admin" && *req.Role != "member" {
		writeError(w, http.StatusBadRequest, "invalid_role", "Role must be Admin or Member.")
		return
	}
	if req.DisplayName != nil {
		*req.DisplayName = strings.TrimSpace(*req.DisplayName)
		if *req.DisplayName == "" {
			writeError(w, http.StatusBadRequest, "missing_name", "Enter a name.")
			return
		}
	}

	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update member.")
		return
	}
	defer tx.Rollback()

	now := s.nowRFC3339()
	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update member.")
		return
	}
	var actVal any
	if req.Active != nil {
		actVal = boolToInt(*req.Active)
	}
	res, err := tx.ExecContext(ctx, `
		UPDATE workspace_members
		SET display_name = COALESCE(?, display_name),
		    role = COALESCE(?, role),
		    default_billable_rate_cents = COALESCE(?, default_billable_rate_cents),
		    active = COALESCE(?, active),
		    sync_seq = ?,
		    updated_at = ?
		WHERE id = ? AND workspace_id = ? AND deleted_at IS NULL
	`, req.DisplayName, req.Role, req.DefaultBillableRateCents, actVal, seq, now, memberID, mc.WorkspaceID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update member.")
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		writeError(w, http.StatusNotFound, "not_found", "Team member not found.")
		return
	}
	if err := refreshUnlockedRatesTx(ctx, tx, mc.WorkspaceID, "", "", memberID, seq, now); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update this person's time.")
		return
	}
	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update member.")
		return
	}
	s.hub.Notify(mc.WorkspaceID, seq)
	writeJSON(w, http.StatusOK, map[string]any{"id": memberID, "sync_seq": seq})
}

// handleAddCostRate adds an effective-dated internal cost rate and applies it to unlocked entries.
func (s *Server) handleAddCostRate(w http.ResponseWriter, r *http.Request, mc memberContext) {
	memberID := r.PathValue("memberID")
	var req struct {
		RateCents     int64  `json:"rate_cents"`
		EffectiveFrom string `json:"effective_from"`
	}
	if err := decodeJSON(r, &req); err != nil || len(req.EffectiveFrom) != 10 {
		writeError(w, http.StatusBadRequest, "invalid_request", "Enter a valid cost rate and YYYY-MM-DD effective date.")
		return
	}

	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save cost rate.")
		return
	}
	defer tx.Rollback()

	now := s.nowRFC3339()
	seq, err := db.NextSyncSeq(ctx, tx, mc.WorkspaceID, now)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save cost rate.")
		return
	}
	if _, err := tx.ExecContext(ctx, `
		UPDATE member_cost_rates SET deleted_at = ?, sync_seq = ?, updated_at = ?
		WHERE workspace_id = ? AND member_id = ? AND effective_from = ? AND deleted_at IS NULL
	`, now, seq, now, mc.WorkspaceID, memberID, req.EffectiveFrom); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save cost rate.")
		return
	}
	rateID := newID()
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO member_cost_rates (id, workspace_id, member_id, rate_cents, effective_from, sync_seq, updated_at)
		VALUES (?, ?, ?, ?, ?, ?, ?)
	`, rateID, mc.WorkspaceID, memberID, req.RateCents, req.EffectiveFrom, seq, now); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_member", "Team member not found.")
		return
	}

	if err := refreshUnlockedRatesTx(ctx, tx, mc.WorkspaceID, "", "", memberID, seq, now); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not update this person's time.")
		return
	}

	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save cost rate.")
		return
	}
	s.hub.Notify(mc.WorkspaceID, seq)
	writeJSON(w, http.StatusCreated, map[string]any{"id": rateID, "sync_seq": seq})
}
