package api

import (
	"crypto/rand"
	"database/sql"
	"errors"
	"fmt"
	"math/big"
	"net/http"
	"strings"
	"time"

	"github.com/mikaelweiss/tally/server/internal/db"
)

const (
	maxCodeAttempts    = 5
	maxCodesPerHour    = 5
	signInCodeLifetime = 15 * time.Minute
)

func (s *Server) handleHealth(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":      true,
		"version": s.version,
		"mode":    s.mode,
	})
}

// handleBootstrap initializes the first Admin user and workspace on a fresh self-hosted server.
func (s *Server) handleBootstrap(w http.ResponseWriter, r *http.Request) {
	if s.mode != ModeSelfHosted {
		writeError(w, http.StatusBadRequest, "bootstrap_unavailable", "Sign in with your email to set up a workspace.")
		return
	}
	var req struct {
		DisplayName   string `json:"display_name"`
		WorkspaceName string `json:"workspace_name"`
		Email         string `json:"email"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "Could not read your setup details.")
		return
	}
	req.DisplayName = strings.TrimSpace(req.DisplayName)
	req.WorkspaceName = strings.TrimSpace(req.WorkspaceName)
	if req.DisplayName == "" || req.WorkspaceName == "" {
		writeError(w, http.StatusBadRequest, "missing_fields", "Enter your name and a workspace name to continue.")
		return
	}

	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not start setup. Please try again.")
		return
	}
	defer tx.Rollback()

	var userCount int
	if err := tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM users`).Scan(&userCount); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not check server state.")
		return
	}
	if userCount > 0 {
		writeError(w, http.StatusConflict, "already_initialized", "This server is already set up. Ask an admin for an invite link to join.")
		return
	}

	now := s.nowRFC3339()
	userID := newID()
	wsID := newID()
	memberID := newID()

	var emailVal any
	if e := strings.ToLower(strings.TrimSpace(req.Email)); e != "" {
		emailVal = e
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO users (id, email, display_name, created_at, updated_at)
		VALUES (?, ?, ?, ?, ?)
	`, userID, emailVal, req.DisplayName, now, now); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not create your account.")
		return
	}

	if _, err := tx.ExecContext(ctx, `
		INSERT INTO workspaces (id, name, sync_seq, created_at, updated_at)
		VALUES (?, ?, 1, ?, ?)
	`, wsID, req.WorkspaceName, now, now); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not create your workspace.")
		return
	}

	if _, err := tx.ExecContext(ctx, `
		INSERT INTO workspace_members (id, workspace_id, user_id, display_name, email, role, active, sync_seq, updated_at)
		VALUES (?, ?, ?, ?, ?, 'admin', 1, 1, ?)
	`, memberID, wsID, userID, req.DisplayName, strings.ToLower(strings.TrimSpace(req.Email)), now); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not add you to the workspace.")
		return
	}

	token, err := randomToken(32)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not create a session.")
		return
	}
	expiresAt := s.clock().Add(365 * 24 * time.Hour).Format(time.RFC3339Nano)
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO sessions (token_hash, user_id, device_name, created_at, expires_at)
		VALUES (?, ?, 'primary', ?, ?)
	`, hashSecret(token), userID, now, expiresAt); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save your session.")
		return
	}

	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not complete setup.")
		return
	}

	writeJSON(w, http.StatusCreated, map[string]any{
		"token":        token,
		"user_id":      userID,
		"workspace_id": wsID,
		"member_id":    memberID,
		"role":         "admin",
	})
}

func (s *Server) handleOTPRequest(w http.ResponseWriter, r *http.Request) {
	if s.mode != ModeCloud {
		writeError(w, http.StatusBadRequest, "otp_unavailable", "Email sign-in is only available on Hosted Cloud. Use an invite link on self-hosted servers.")
		return
	}
	var req struct {
		Email string `json:"email"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "Enter a valid email address.")
		return
	}
	email := strings.ToLower(strings.TrimSpace(req.Email))
	if !strings.Contains(email, "@") || !strings.Contains(email, ".") {
		writeError(w, http.StatusBadRequest, "invalid_email", "Enter a valid email address.")
		return
	}

	var recent int
	hourAgo := s.clock().UTC().Add(-time.Hour).Format(time.RFC3339Nano)
	if err := s.store.DB.QueryRowContext(r.Context(), `SELECT COUNT(*) FROM auth_otps WHERE email = ? AND created_at > ?`, email, hourAgo).Scan(&recent); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not create a sign-in code.")
		return
	}
	if recent >= maxCodesPerHour {
		writeError(w, http.StatusTooManyRequests, "too_many_codes", "Too many codes were sent to this email. Try again in an hour.")
		return
	}

	dayAgo := s.clock().UTC().Add(-24 * time.Hour).Format(time.RFC3339Nano)
	if _, err := s.store.DB.ExecContext(r.Context(), `DELETE FROM auth_otps WHERE created_at < ?`, dayAgo); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not create a sign-in code.")
		return
	}
	if !s.codeLimit.allow(visitor(r), s.clock()) {
		writeError(w, http.StatusTooManyRequests, "too_many_codes", "Too many codes were requested. Try again in an hour.")
		return
	}

	n, err := rand.Int(rand.Reader, big.NewInt(1000000))
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not generate a sign-in code.")
		return
	}
	code := fmt.Sprintf("%06d", n.Int64())
	isReview := s.review.matches(email)
	if isReview {
		code = s.review.Code
	}
	now := s.nowRFC3339()
	exp := s.clock().Add(signInCodeLifetime).Format(time.RFC3339Nano)

	if _, err := s.store.DB.ExecContext(r.Context(), `
		INSERT INTO auth_otps (id, email, code_hash, expires_at, created_at)
		VALUES (?, ?, ?, ?, ?)
	`, newID(), email, hashSecret(code), exp, now); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not create a sign-in code.")
		return
	}
	if s.emailSender != nil && !isReview {
		if err := s.emailSender.SendOTP(r.Context(), email, code); err != nil {
			// Cloudflare replaces the body of a 502, which would hide this message.
			writeError(w, http.StatusServiceUnavailable, "email_failed", "Could not send the sign-in email. Please try again.")
			return
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"sent": true})
}

func (s *Server) handleOTPVerify(w http.ResponseWriter, r *http.Request) {
	if s.mode != ModeCloud {
		writeError(w, http.StatusBadRequest, "otp_unavailable", "Email sign-in is only available on Hosted Cloud.")
		return
	}
	var req struct {
		Email       string `json:"email"`
		Code        string `json:"code"`
		DisplayName string `json:"display_name"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "Enter your email and 6-digit code.")
		return
	}
	email := strings.ToLower(strings.TrimSpace(req.Email))
	code := strings.TrimSpace(req.Code)
	if email == "" || code == "" {
		writeError(w, http.StatusBadRequest, "missing_fields", "Enter your email and 6-digit code.")
		return
	}

	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not verify your code.")
		return
	}
	defer tx.Rollback()

	// Only the newest code works, so asking for more codes never gives someone more to guess at.
	var otpID, codeHash, expiresAt string
	var consumedAt sql.NullString
	err = tx.QueryRowContext(ctx, `
		SELECT id, code_hash, expires_at, consumed_at
		FROM auth_otps
		WHERE email = ?
		ORDER BY created_at DESC, rowid DESC LIMIT 1
	`, email).Scan(&otpID, &codeHash, &expiresAt, &consumedAt)
	if errors.Is(err, sql.ErrNoRows) || (err == nil && consumedAt.Valid) {
		writeError(w, http.StatusUnauthorized, "invalid_code", "That sign-in code is invalid or expired. Request a new code.")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not verify your code.")
		return
	}
	if exp, err := time.Parse(time.RFC3339Nano, expiresAt); err == nil && s.clock().After(exp) {
		writeError(w, http.StatusUnauthorized, "expired_code", "That sign-in code has expired. Request a new code.")
		return
	}

	// The attempt is counted before the code is compared, so guesses sent at the same time can't share one attempt.
	counted, err := tx.ExecContext(ctx, `UPDATE auth_otps SET attempts = attempts + 1 WHERE id = ? AND attempts < ?`, otpID, maxCodeAttempts)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not verify your code.")
		return
	}
	if n, _ := counted.RowsAffected(); n == 0 {
		writeError(w, http.StatusTooManyRequests, "too_many_attempts", "That code was entered wrong too many times. Request a new code.")
		return
	}
	if codeHash != hashSecret(code) {
		if err := tx.Commit(); err != nil {
			writeError(w, http.StatusInternalServerError, "server_error", "Could not verify your code.")
			return
		}
		writeError(w, http.StatusUnauthorized, "invalid_code", "That sign-in code is invalid or expired. Request a new code.")
		return
	}

	now := s.nowRFC3339()
	if _, err := tx.ExecContext(ctx, `UPDATE auth_otps SET consumed_at = ? WHERE id = ?`, now, otpID); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not verify your code.")
		return
	}

	isReview := s.review.matches(email)
	if isReview {
		if err := s.resetReviewAccountTx(ctx, tx); err != nil {
			writeError(w, http.StatusInternalServerError, "server_error", "Could not load your account.")
			return
		}
	}

	var userID, displayName string
	err = tx.QueryRowContext(ctx, `SELECT id, display_name FROM users WHERE email = ?`, email).Scan(&userID, &displayName)
	if errors.Is(err, sql.ErrNoRows) {
		userID = newID()
		displayName = strings.TrimSpace(req.DisplayName)
		if displayName == "" {
			displayName = strings.Split(email, "@")[0]
		}
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO users (id, email, display_name, created_at, updated_at)
			VALUES (?, ?, ?, ?, ?)
		`, userID, email, displayName, now, now); err != nil {
			writeError(w, http.StatusInternalServerError, "server_error", "Could not create your account.")
			return
		}
		if isReview {
			if err := s.addSampleWorkspaceTx(ctx, tx, userID); err != nil {
				writeError(w, http.StatusInternalServerError, "server_error", "Could not create your account.")
				return
			}
		}
	} else if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not load your account.")
		return
	}

	token, err := randomToken(32)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not create a session.")
		return
	}
	sessExp := s.clock().Add(365 * 24 * time.Hour).Format(time.RFC3339Nano)
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO sessions (token_hash, user_id, device_name, created_at, expires_at)
		VALUES (?, ?, 'cloud', ?, ?)
	`, hashSecret(token), userID, now, sessExp); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save your session.")
		return
	}

	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not sign you in.")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"token":        token,
		"user_id":      userID,
		"display_name": displayName,
		"email":        email,
	})
}

func (s *Server) handleCreateInvite(w http.ResponseWriter, r *http.Request, mc memberContext) {
	var req struct {
		Role        string `json:"role"`
		Email       string `json:"email"`
		TTLHours    int    `json:"ttl_hours"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "Could not read invite settings.")
		return
	}
	if req.Role == "" {
		req.Role = "member"
	}
	if req.Role != "admin" && req.Role != "member" {
		writeError(w, http.StatusBadRequest, "invalid_role", "Choose Admin or Member for the invite role.")
		return
	}
	if req.TTLHours <= 0 || req.TTLHours > 24*30 {
		req.TTLHours = 72
	}

	rawCode, err := randomToken(16)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not generate an invite code.")
		return
	}
	now := s.nowRFC3339()
	exp := s.clock().Add(time.Duration(req.TTLHours) * time.Hour).Format(time.RFC3339Nano)
	var emailVal any
	if e := strings.ToLower(strings.TrimSpace(req.Email)); e != "" {
		emailVal = e
	}

	inviteID := newID()
	if _, err := s.store.DB.ExecContext(r.Context(), `
		INSERT INTO invite_codes (id, workspace_id, code_hash, role, email, created_by, expires_at, created_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?)
	`, inviteID, mc.WorkspaceID, hashSecret(rawCode), req.Role, emailVal, mc.Auth.UserID, exp, now); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not create the invite.")
		return
	}

	writeJSON(w, http.StatusCreated, map[string]any{
		"id":         inviteID,
		"code":       rawCode,
		"role":       req.Role,
		"expires_at": exp,
	})
}

// handleInviteRedeem joins a workspace using a one-time invite code (works with zero SMTP on self-hosted).
func (s *Server) handleInviteRedeem(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Code        string `json:"code"`
		DisplayName string `json:"display_name"`
		DeviceName  string `json:"device_name"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "Could not read the invite code.")
		return
	}
	req.Code = strings.TrimSpace(req.Code)
	req.DisplayName = strings.TrimSpace(req.DisplayName)
	if req.Code == "" || req.DisplayName == "" {
		writeError(w, http.StatusBadRequest, "missing_fields", "Enter the invite code and your name.")
		return
	}

	auth, authErr := s.authenticate(r)
	signedIn := authErr == nil

	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not redeem the invite.")
		return
	}
	defer tx.Rollback()

	var inviteID, wsID, role, expiresAt string
	var redeemedAt sql.NullString
	err = tx.QueryRowContext(ctx, `
		SELECT id, workspace_id, role, expires_at, redeemed_at
		FROM invite_codes
		WHERE code_hash = ?
	`, hashSecret(req.Code)).Scan(&inviteID, &wsID, &role, &expiresAt, &redeemedAt)
	if errors.Is(err, sql.ErrNoRows) {
		writeError(w, http.StatusNotFound, "invalid_invite", "That invite code is invalid. Ask an admin for a fresh invite link.")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not check the invite.")
		return
	}
	if redeemedAt.Valid {
		writeError(w, http.StatusConflict, "invite_used", "That invite link has already been used. Ask an admin for a new one.")
		return
	}
	if exp, err := time.Parse(time.RFC3339Nano, expiresAt); err == nil && s.clock().After(exp) {
		writeError(w, http.StatusGone, "invite_expired", "That invite link has expired. Ask an admin for a new one.")
		return
	}

	now := s.nowRFC3339()
	userID := newID()
	email := ""

	// Only a session proves who someone is. An invite never signs anyone in to an existing account.
	if signedIn {
		userID, email = auth.UserID, auth.Email
	} else {
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO users (id, email, display_name, created_at, updated_at)
			VALUES (?, NULL, ?, ?, ?)
		`, userID, req.DisplayName, now, now); err != nil {
			writeError(w, http.StatusInternalServerError, "server_error", "Could not create your account.")
			return
		}
	}

	seq, err := db.NextSyncSeq(ctx, tx, wsID, now)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not join the workspace.")
		return
	}

	var memberID string
	var isCurrent bool
	err = tx.QueryRowContext(ctx, `
		SELECT id, active = 1 AND deleted_at IS NULL FROM workspace_members WHERE workspace_id = ? AND user_id = ?
	`, wsID, userID).Scan(&memberID, &isCurrent)
	if err == nil && isCurrent {
		writeError(w, http.StatusConflict, "already_member", "You’re already in this workspace. Send this link to the person you want to invite.")
		return
	}
	if errors.Is(err, sql.ErrNoRows) {
		memberID = newID()
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO workspace_members (id, workspace_id, user_id, display_name, email, role, active, sync_seq, updated_at)
			VALUES (?, ?, ?, ?, ?, ?, 1, ?, ?)
		`, memberID, wsID, userID, req.DisplayName, email, role, seq, now); err != nil {
			writeError(w, http.StatusInternalServerError, "server_error", "Could not add you to the workspace.")
			return
		}
	} else if err == nil {
		if _, err := tx.ExecContext(ctx, `
			UPDATE workspace_members SET active = 1, deleted_at = NULL, role = ?, sync_seq = ?, updated_at = ?
			WHERE id = ?
		`, role, seq, now, memberID); err != nil {
			writeError(w, http.StatusInternalServerError, "server_error", "Could not update your membership.")
			return
		}
	} else {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not check membership.")
		return
	}

	if _, err := tx.ExecContext(ctx, `
		UPDATE invite_codes SET redeemed_at = ?, redeemed_by = ? WHERE id = ?
	`, now, userID, inviteID); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not complete the invite.")
		return
	}

	token, err := randomToken(32)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not create a session.")
		return
	}
	sessExp := s.clock().Add(365 * 24 * time.Hour).Format(time.RFC3339Nano)
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO sessions (token_hash, user_id, device_name, created_at, expires_at)
		VALUES (?, ?, ?, ?, ?)
	`, hashSecret(token), userID, req.DeviceName, now, sessExp); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save your session.")
		return
	}

	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not finish joining.")
		return
	}

	s.hub.Notify(wsID, seq)
	writeJSON(w, http.StatusOK, map[string]any{
		"token":        token,
		"user_id":      userID,
		"workspace_id": wsID,
		"member_id":    memberID,
		"role":         role,
	})
}

func (s *Server) handleListWorkspaces(w http.ResponseWriter, r *http.Request, auth authContext) {
	rows, err := s.store.DB.QueryContext(r.Context(), `
		SELECT w.id, w.name, w.timer_mode, w.week_start_day, w.approvals_enabled, w.default_currency, wm.id, wm.role
		FROM workspaces w
		JOIN workspace_members wm ON wm.workspace_id = w.id
		WHERE wm.user_id = ? AND wm.active = 1 AND wm.deleted_at IS NULL
		ORDER BY w.created_at ASC
	`, auth.UserID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not load your workspaces.")
		return
	}
	defer rows.Close()

	type wsRow struct {
		ID               string `json:"id"`
		Name             string `json:"name"`
		TimerMode        string `json:"timer_mode"`
		WeekStartDay     int    `json:"week_start_day"`
		ApprovalsEnabled bool   `json:"approvals_enabled"`
		DefaultCurrency  string `json:"default_currency"`
		MemberID         string `json:"member_id"`
		Role             string `json:"role"`
	}
	out := make([]wsRow, 0)
	for rows.Next() {
		var row wsRow
		var appInt int
		if err := rows.Scan(&row.ID, &row.Name, &row.TimerMode, &row.WeekStartDay, &appInt, &row.DefaultCurrency, &row.MemberID, &row.Role); err != nil {
			writeError(w, http.StatusInternalServerError, "server_error", "Could not read workspace details.")
			return
		}
		row.ApprovalsEnabled = appInt == 1
		out = append(out, row)
	}
	writeJSON(w, http.StatusOK, map[string]any{"workspaces": out})
}

func (s *Server) handleCreateWorkspace(w http.ResponseWriter, r *http.Request, auth authContext) {
	var req struct {
		Name             string `json:"name"`
		OwnerName        string `json:"owner_name"`
		TimerMode        string `json:"timer_mode"`
		WeekStartDay     *int   `json:"week_start_day"`
		ApprovalsEnabled bool   `json:"approvals_enabled"`
		DefaultCurrency  string `json:"default_currency"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "Could not read workspace settings.")
		return
	}
	req.Name = strings.TrimSpace(req.Name)
	if req.Name == "" {
		writeError(w, http.StatusBadRequest, "missing_name", "Enter a name for the workspace.")
		return
	}
	ownerName := strings.TrimSpace(req.OwnerName)
	if ownerName == "" {
		ownerName = auth.DisplayName
	}
	if req.TimerMode == "" {
		req.TimerMode = "duration"
	}
	weekStart := 1
	if req.WeekStartDay != nil {
		weekStart = *req.WeekStartDay
	}
	if req.DefaultCurrency == "" {
		req.DefaultCurrency = "USD"
	}

	ctx := r.Context()
	tx, err := s.store.DB.BeginTx(ctx, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not create the workspace.")
		return
	}
	defer tx.Rollback()

	now := s.nowRFC3339()
	wsID := newID()
	memberID := newID()
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO workspaces (id, name, timer_mode, week_start_day, approvals_enabled, default_currency, sync_seq, created_at, updated_at)
		VALUES (?, ?, ?, ?, ?, ?, 1, ?, ?)
	`, wsID, req.Name, req.TimerMode, weekStart, boolToInt(req.ApprovalsEnabled), req.DefaultCurrency, now, now); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save the workspace.")
		return
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO workspace_members (id, workspace_id, user_id, display_name, email, role, active, sync_seq, updated_at)
		VALUES (?, ?, ?, ?, ?, 'admin', 1, 1, ?)
	`, memberID, wsID, auth.UserID, ownerName, auth.Email, now); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not add you to the workspace.")
		return
	}
	if err := tx.Commit(); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not finish creating the workspace.")
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{
		"id":        wsID,
		"member_id": memberID,
		"role":      "admin",
	})
}

func (s *Server) handleRegisterPushDevice(w http.ResponseWriter, r *http.Request, auth authContext) {
	var req struct {
		DeviceToken           string `json:"device_token"`
		Platform              string `json:"platform"`
		ForgottenTimerMinutes int    `json:"forgotten_timer_minutes"`
	}
	if err := decodeJSON(r, &req); err != nil || strings.TrimSpace(req.DeviceToken) == "" {
		writeError(w, http.StatusBadRequest, "invalid_request", "Missing push device token.")
		return
	}
	if req.Platform == "" {
		req.Platform = "ios"
	}
	if req.ForgottenTimerMinutes < 0 {
		if _, err := s.store.DB.ExecContext(r.Context(), `DELETE FROM push_devices WHERE device_token = ? AND user_id = ?`, req.DeviceToken, auth.UserID); err != nil {
			writeError(w, http.StatusInternalServerError, "server_error", "Could not save notification preferences.")
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"registered": false})
		return
	}
	if req.ForgottenTimerMinutes == 0 {
		req.ForgottenTimerMinutes = 240
	}
	now := s.nowRFC3339()
	if _, err := s.store.DB.ExecContext(r.Context(), `
		INSERT INTO push_devices (id, user_id, device_token, platform, forgotten_timer_minutes, updated_at)
		VALUES (?, ?, ?, ?, ?, ?)
		ON CONFLICT(device_token) DO UPDATE SET
			user_id = excluded.user_id,
			forgotten_timer_minutes = excluded.forgotten_timer_minutes,
			updated_at = excluded.updated_at
	`, newID(), auth.UserID, req.DeviceToken, req.Platform, req.ForgottenTimerMinutes, now); err != nil {
		writeError(w, http.StatusInternalServerError, "server_error", "Could not save notification preferences.")
		return
	}
	// An iPhone schedules its own reminders when the server sends none.
	writeJSON(w, http.StatusOK, map[string]any{"registered": s.sendsPush})
}
