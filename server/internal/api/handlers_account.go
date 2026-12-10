package api

import (
	"context"
	"database/sql"
	"fmt"
	"net/http"

	"github.com/mikaelweiss/tally/server/internal/db"
)

const formerMember = "Former member"

// What deleting an account does to each workspace it's in.
const (
	workspaceDeleted    = "deleted"
	workspaceKept       = "kept"
	workspaceNeedsAdmin = "needs_admin"
)

type accountWorkspace struct {
	ID      string `json:"id"`
	Name    string `json:"name"`
	Outcome string `json:"outcome"`
}

func accountWorkspaces(ctx context.Context, tx *sql.Tx, userID string) ([]accountWorkspace, error) {
	rows, err := tx.QueryContext(ctx, `
		SELECT w.id, w.name, me.role = 'admin', COUNT(other.id), COALESCE(SUM(other.role = 'admin'), 0)
		FROM workspace_members me
		JOIN workspaces w ON w.id = me.workspace_id
		LEFT JOIN workspace_members other
			ON other.workspace_id = w.id AND other.id <> me.id AND other.active = 1 AND other.deleted_at IS NULL
		WHERE me.user_id = ? AND me.active = 1 AND me.deleted_at IS NULL
		GROUP BY w.id
		ORDER BY w.name
	`, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	workspaces := []accountWorkspace{}
	for rows.Next() {
		var ws accountWorkspace
		var isAdmin bool
		var others, otherAdmins int
		if err := rows.Scan(&ws.ID, &ws.Name, &isAdmin, &others, &otherAdmins); err != nil {
			return nil, err
		}
		switch {
		case others == 0:
			ws.Outcome = workspaceDeleted
		case isAdmin && otherAdmins == 0:
			ws.Outcome = workspaceNeedsAdmin
		default:
			ws.Outcome = workspaceKept
		}
		workspaces = append(workspaces, ws)
	}
	return workspaces, rows.Err()
}

func (s *Server) handleAccount(w http.ResponseWriter, r *http.Request, auth authContext) {
	tx, err := s.store.DB.BeginTx(r.Context(), nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not load your account.")
		return
	}
	defer tx.Rollback()
	workspaces, err := accountWorkspaces(r.Context(), tx, auth.UserID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not load your account.")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"email": auth.Email, "workspaces": workspaces})
}

func (s *Server) handleDeleteAccount(w http.ResponseWriter, r *http.Request, auth authContext) {
	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not delete your account. Please try again.")
		return
	}
	defer tx.Rollback()

	workspaces, err := accountWorkspaces(ctx, tx, auth.UserID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not delete your account. Please try again.")
		return
	}
	for _, ws := range workspaces {
		if ws.Outcome == workspaceNeedsAdmin {
			writeError(w, http.StatusConflict, "needs_admin", fmt.Sprintf("You’re the only admin of “%s”. Make someone else an admin first.", ws.Name))
			return
		}
	}
	changed, err := deleteAccountTx(ctx, tx, auth.UserID, auth.Email, workspaces, s.nowRFC3339())
	if err == nil {
		err = tx.Commit()
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not delete your account. Please try again.")
		return
	}
	for id, seq := range changed {
		s.hub.Notify(id, seq)
	}
	writeJSON(w, http.StatusOK, map[string]any{"deleted": true})
}

// deleteAccountTx erases a person. Workspaces nobody else uses are erased with them. Teams keep the hours
// without the name. It returns the new sync_seq of each workspace that changed.
func deleteAccountTx(ctx context.Context, tx *sql.Tx, userID, email string, workspaces []accountWorkspace, now string) (map[string]int64, error) {
	for _, ws := range workspaces {
		if ws.Outcome != workspaceDeleted {
			continue
		}
		if _, err := tx.ExecContext(ctx, `DELETE FROM workspaces WHERE id = ?`, ws.ID); err != nil {
			return nil, err
		}
	}

	memberships, err := membershipsTx(ctx, tx, userID)
	if err != nil {
		return nil, err
	}
	changed := map[string]int64{}
	for memberID, workspaceID := range memberships {
		seq, err := db.NextSyncSeq(ctx, tx, workspaceID, now)
		if err != nil {
			return nil, err
		}
		if _, err := tx.ExecContext(ctx, `
			UPDATE workspace_members SET display_name = ?, email = '', active = 0, sync_seq = ?, updated_at = ? WHERE id = ?
		`, formerMember, seq, now, memberID); err != nil {
			return nil, err
		}
		if _, err := tx.ExecContext(ctx, `
			UPDATE time_segments SET ended_at = ?, sync_seq = ?, updated_at = ?
			WHERE ended_at IS NULL AND time_entry_id IN (SELECT id FROM time_entries WHERE member_id = ?)
		`, now, seq, now, memberID); err != nil {
			return nil, err
		}
		changed[workspaceID] = seq
	}

	if email != "" {
		if _, err := tx.ExecContext(ctx, `DELETE FROM auth_otps WHERE email = ?`, email); err != nil {
			return nil, err
		}
		if _, err := tx.ExecContext(ctx, `UPDATE invite_codes SET email = NULL WHERE email = ?`, email); err != nil {
			return nil, err
		}
	}
	if len(memberships) == 0 {
		_, err := tx.ExecContext(ctx, `DELETE FROM users WHERE id = ?`, userID)
		return changed, err
	}
	for _, statement := range []string{
		`DELETE FROM sessions WHERE user_id = ?`,
		`DELETE FROM push_devices WHERE user_id = ?`,
		`UPDATE users SET email = NULL, display_name = '` + formerMember + `' WHERE id = ?`,
	} {
		if _, err := tx.ExecContext(ctx, statement, userID); err != nil {
			return nil, err
		}
	}
	return changed, nil
}

// membershipsTx maps every member ID a person has ever had to its workspace.
func membershipsTx(ctx context.Context, tx *sql.Tx, userID string) (map[string]string, error) {
	rows, err := tx.QueryContext(ctx, `SELECT id, workspace_id FROM workspace_members WHERE user_id = ?`, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	memberships := map[string]string{}
	for rows.Next() {
		var memberID, workspaceID string
		if err := rows.Scan(&memberID, &workspaceID); err != nil {
			return nil, err
		}
		memberships[memberID] = workspaceID
	}
	return memberships, rows.Err()
}
