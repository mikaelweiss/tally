package api

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io/fs"
	"net/http"
	"strings"
	"time"

	"github.com/google/uuid"
	"github.com/mikaelweiss/tally/server/internal/db"
	"github.com/mikaelweiss/tally/server/internal/domain"
	tallysync "github.com/mikaelweiss/tally/server/internal/sync"
)

// Mode distinguishes self-hosted single/team installs from the free hosted cloud.
type Mode string

const (
	ModeSelfHosted Mode = "self-hosted"
	ModeCloud      Mode = "cloud"
)

// EmailSender delivers login codes in cloud mode. Self-hosted mode never uses email.
type EmailSender interface {
	SendOTP(ctx context.Context, email, code string) error
}

// Config configures a Tally API server.
type Config struct {
	Mode        Mode
	Version     string
	Store       *db.Store
	EmailSender EmailSender
	LandingFS   fs.FS
	SendsPush   bool
	Review      ReviewAccount
	Clock       func() time.Time
}

// Server serves the Tally REST API, SSE sync wake-up stream, and optional cloud landing page.
type Server struct {
	mode        Mode
	version     string
	store       *db.Store
	hub         *tallysync.Hub
	emailSender EmailSender
	landingFS   fs.FS
	sendsPush   bool
	review      ReviewAccount
	clock       func() time.Time
	mux         *http.ServeMux
	codeLimit   visitorLimit
}

// NewServer builds an HTTP handler wired to a real SQLite store.
func NewServer(cfg Config) *Server {
	if cfg.Mode == "" {
		cfg.Mode = ModeSelfHosted
	}
	if cfg.Version == "" {
		cfg.Version = "0.1.0-dev"
	}
	if cfg.Clock == nil {
		cfg.Clock = func() time.Time { return time.Now().UTC() }
	}
	s := &Server{
		mode:        cfg.Mode,
		version:     cfg.Version,
		store:       cfg.Store,
		hub:         tallysync.NewHub(),
		emailSender: cfg.EmailSender,
		landingFS:   cfg.LandingFS,
		sendsPush:   cfg.SendsPush,
		review:      cfg.Review,
		clock:       cfg.Clock,
		mux:         http.NewServeMux(),
	}
	s.registerRoutes()
	return s
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	s.mux.ServeHTTP(w, r)
}

func (s *Server) registerRoutes() {
	// Health & Auth
	s.mux.HandleFunc("GET /api/v1/health", s.handleHealth)
	s.mux.HandleFunc("POST /api/v1/auth/bootstrap", s.handleBootstrap)
	s.mux.HandleFunc("POST /api/v1/auth/otp/request", s.handleOTPRequest)
	s.mux.HandleFunc("POST /api/v1/auth/otp/verify", s.handleOTPVerify)
	s.mux.HandleFunc("POST /api/v1/auth/invite/redeem", s.handleInviteRedeem)

	s.mux.HandleFunc("GET /api/v1/account", s.requireAuth(s.handleAccount))
	s.mux.HandleFunc("DELETE /api/v1/account", s.requireAuth(s.handleDeleteAccount))

	// Workspaces & Import
	s.mux.HandleFunc("GET /api/v1/workspaces", s.requireAuth(s.handleListWorkspaces))
	s.mux.HandleFunc("POST /api/v1/workspaces", s.requireAuth(s.handleCreateWorkspace))
	s.mux.HandleFunc("POST /api/v1/workspaces/import", s.requireAuth(s.handleImportWorkspace))

	s.mux.HandleFunc("PATCH /api/v1/workspaces/{workspaceID}", s.requireAdmin(s.handleUpdateWorkspace))

	// Invites
	s.mux.HandleFunc("POST /api/v1/workspaces/{workspaceID}/invites", s.requireAdmin(s.handleCreateInvite))

	// Admin catalog & team management (online-only)
	s.mux.HandleFunc("POST /api/v1/workspaces/{workspaceID}/clients", s.requireAdmin(s.handleCreateClient))
	s.mux.HandleFunc("PATCH /api/v1/workspaces/{workspaceID}/clients/{clientID}", s.requireAdmin(s.handleUpdateClient))
	s.mux.HandleFunc("POST /api/v1/workspaces/{workspaceID}/projects", s.requireAdmin(s.handleCreateProject))
	s.mux.HandleFunc("PATCH /api/v1/workspaces/{workspaceID}/projects/{projectID}", s.requireAdmin(s.handleUpdateProject))
	s.mux.HandleFunc("POST /api/v1/workspaces/{workspaceID}/tasks", s.requireAdmin(s.handleCreateTask))
	s.mux.HandleFunc("PATCH /api/v1/workspaces/{workspaceID}/tasks/{taskID}", s.requireAdmin(s.handleUpdateTask))
	s.mux.HandleFunc("PUT /api/v1/workspaces/{workspaceID}/projects/{projectID}/tasks/{taskID}", s.requireAdmin(s.handleUpsertProjectTask))
	s.mux.HandleFunc("PUT /api/v1/workspaces/{workspaceID}/projects/{projectID}/members/{memberID}", s.requireAdmin(s.handleUpsertProjectMember))
	s.mux.HandleFunc("DELETE /api/v1/workspaces/{workspaceID}/projects/{projectID}/members/{memberID}", s.requireAdmin(s.handleRemoveProjectMember))
	s.mux.HandleFunc("PATCH /api/v1/workspaces/{workspaceID}/members/{memberID}", s.requireAdmin(s.handleUpdateMember))
	s.mux.HandleFunc("POST /api/v1/workspaces/{workspaceID}/members/{memberID}/cost-rates", s.requireAdmin(s.handleAddCostRate))

	// Sync & SSE
	s.mux.HandleFunc("GET /api/v1/workspaces/{workspaceID}/sync", s.requireMember(s.handleSyncPull))
	s.mux.HandleFunc("POST /api/v1/workspaces/{workspaceID}/mutations", s.requireMember(s.handlePushMutations))
	s.mux.HandleFunc("POST /api/v1/workspaces/{workspaceID}/timers/stop-active", s.requireMember(s.handleStopActiveTimer))
	s.mux.HandleFunc("GET /api/v1/workspaces/{workspaceID}/events", s.requireMember(s.handleEvents))

	// Timesheet approvals
	s.mux.HandleFunc("POST /api/v1/workspaces/{workspaceID}/timesheets/{weekStart}/submit", s.requireMember(s.handleSubmitTimesheet))
	s.mux.HandleFunc("POST /api/v1/workspaces/{workspaceID}/timesheets/{weekStart}/approve", s.requireAdmin(s.handleApproveTimesheet))
	s.mux.HandleFunc("POST /api/v1/workspaces/{workspaceID}/timesheets/{weekStart}/return", s.requireAdmin(s.handleReturnTimesheet))
	s.mux.HandleFunc("POST /api/v1/workspaces/{workspaceID}/entries/{entryID}/unlock", s.requireAdmin(s.handleUnlockEntry))

	// Invoicing (Admin-only)
	s.mux.HandleFunc("POST /api/v1/workspaces/{workspaceID}/invoices/preview", s.requireAdmin(s.handlePreviewInvoice))
	s.mux.HandleFunc("POST /api/v1/workspaces/{workspaceID}/invoices", s.requireAdmin(s.handleCreateInvoice))
	s.mux.HandleFunc("PATCH /api/v1/workspaces/{workspaceID}/invoices/{invoiceID}", s.requireAdmin(s.handleUpdateInvoice))
	s.mux.HandleFunc("POST /api/v1/workspaces/{workspaceID}/invoices/{invoiceID}/void", s.requireAdmin(s.handleVoidInvoice))

	// Push device registration
	s.mux.HandleFunc("POST /api/v1/devices/push", s.requireAuth(s.handleRegisterPushDevice))

	// Minimal landing page in cloud mode
	if s.landingFS != nil {
		fileServer := http.FileServer(http.FS(s.landingFS))
		s.mux.Handle("/", fileServer)
	}
}

type authContext struct {
	UserID      string
	Email       string
	DisplayName string
}

type memberContext struct {
	Auth        authContext
	WorkspaceID string
	MemberID    string
	Role        string
}

func (s *Server) requireAuth(next func(http.ResponseWriter, *http.Request, authContext)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		auth, err := s.authenticate(r)
		if err != nil {
			writeError(w, http.StatusUnauthorized, "unauthorized", "Please sign in to continue.")
			return
		}
		next(w, r, auth)
	}
}

func (s *Server) requireMember(next func(http.ResponseWriter, *http.Request, memberContext)) http.HandlerFunc {
	return s.requireAuth(func(w http.ResponseWriter, r *http.Request, auth authContext) {
		wsID := r.PathValue("workspaceID")
		mc, err := s.lookupMembership(r.Context(), wsID, auth)
		if err != nil {
			writeError(w, http.StatusForbidden, "forbidden", "You do not have access to this workspace.")
			return
		}
		next(w, r, mc)
	})
}

func (s *Server) requireAdmin(next func(http.ResponseWriter, *http.Request, memberContext)) http.HandlerFunc {
	return s.requireMember(func(w http.ResponseWriter, r *http.Request, mc memberContext) {
		if mc.Role != "admin" {
			writeError(w, http.StatusForbidden, "admin_required", "Only workspace admins can make this change.")
			return
		}
		next(w, r, mc)
	})
}

func (s *Server) authenticate(r *http.Request) (authContext, error) {
	header := strings.TrimSpace(r.Header.Get("Authorization"))
	if !strings.HasPrefix(header, "Bearer ") {
		return authContext{}, errors.New("missing bearer token")
	}
	token := strings.TrimSpace(strings.TrimPrefix(header, "Bearer "))
	if token == "" {
		return authContext{}, errors.New("empty token")
	}
	tokenHash := hashSecret(token)
	var auth authContext
	var email sql.NullString
	var expiresAt string
	err := s.store.DB.QueryRowContext(r.Context(), `
		SELECT u.id, u.email, u.display_name, s.expires_at
		FROM sessions s
		JOIN users u ON u.id = s.user_id
		WHERE s.token_hash = ?
	`, tokenHash).Scan(&auth.UserID, &email, &auth.DisplayName, &expiresAt)
	if err != nil {
		return authContext{}, err
	}
	if exp, err := time.Parse(time.RFC3339Nano, expiresAt); err == nil && s.clock().After(exp) {
		return authContext{}, errors.New("session expired")
	}
	auth.Email = email.String
	return auth, nil
}

func (s *Server) lookupMembership(ctx context.Context, workspaceID string, auth authContext) (memberContext, error) {
	var mc memberContext
	mc.Auth = auth
	mc.WorkspaceID = workspaceID
	err := s.store.DB.QueryRowContext(ctx, `
		SELECT id, role
		FROM workspace_members
		WHERE workspace_id = ? AND user_id = ? AND active = 1 AND deleted_at IS NULL
	`, workspaceID, auth.UserID).Scan(&mc.MemberID, &mc.Role)
	return mc, err
}

func (s *Server) nowRFC3339() string {
	return s.clock().UTC().Format(time.RFC3339Nano)
}

func newID() string {
	id, err := uuid.NewV7()
	if err != nil {
		return uuid.NewString()
	}
	return id.String()
}

func randomToken(nBytes int) (string, error) {
	b := make([]byte, nBytes)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return hex.EncodeToString(b), nil
}

func hashSecret(secret string) string {
	sum := sha256.Sum256([]byte(secret))
	return hex.EncodeToString(sum[:])
}

func writeJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}

func writeError(w http.ResponseWriter, status int, code, message string) {
	writeJSON(w, status, map[string]string{
		"code":    code,
		"message": message,
	})
}

func decodeJSON(r *http.Request, dst any) error {
	dec := json.NewDecoder(http.MaxBytesReader(nil, r.Body, 4<<20))
	return dec.Decode(dst)
}

func boolToInt(v bool) int {
	if v {
		return 1
	}
	return 0
}

// resolveEntryRatesTx resolves billable flag, billable hourly rate, and effective-dated cost rate inside tx.
func resolveEntryRatesTx(ctx context.Context, tx *sql.Tx, workspaceID, memberID, projectID, taskID, entryDate string) (bool, int64, int64, error) {
	var projBillable int
	var rateMethod string
	var projRate int64
	if err := tx.QueryRowContext(ctx, `
		SELECT billable, rate_method, hourly_rate_cents
		FROM projects
		WHERE id = ? AND workspace_id = ? AND deleted_at IS NULL
	`, projectID, workspaceID).Scan(&projBillable, &rateMethod, &projRate); err != nil {
		return false, 0, 0, err
	}

	var taskDefaultBillable int
	var taskDefaultRate int64
	if err := tx.QueryRowContext(ctx, `
		SELECT default_billable, default_hourly_rate_cents
		FROM tasks
		WHERE id = ? AND workspace_id = ? AND deleted_at IS NULL
	`, taskID, workspaceID).Scan(&taskDefaultBillable, &taskDefaultRate); err != nil {
		return false, 0, 0, err
	}

	ptBillable := taskDefaultBillable == 1
	var ptRatePtr *int64
	var ptBillInt int
	var ptRateNull sql.NullInt64
	err := tx.QueryRowContext(ctx, `
		SELECT billable, hourly_rate_cents
		FROM project_tasks
		WHERE project_id = ? AND task_id = ? AND deleted_at IS NULL
	`, projectID, taskID).Scan(&ptBillInt, &ptRateNull)
	if err == nil {
		ptBillable = ptBillInt == 1
		if ptRateNull.Valid {
			v := ptRateNull.Int64
			ptRatePtr = &v
		}
	} else if !errors.Is(err, sql.ErrNoRows) {
		return false, 0, 0, err
	}

	var memberDefaultRate int64
	if err := tx.QueryRowContext(ctx, `
		SELECT default_billable_rate_cents
		FROM workspace_members
		WHERE id = ? AND workspace_id = ?
	`, memberID, workspaceID).Scan(&memberDefaultRate); err != nil {
		return false, 0, 0, err
	}

	var pmRatePtr *int64
	var pmRateNull sql.NullInt64
	err = tx.QueryRowContext(ctx, `
		SELECT hourly_rate_override_cents
		FROM project_members
		WHERE project_id = ? AND member_id = ? AND deleted_at IS NULL
	`, projectID, memberID).Scan(&pmRateNull)
	if err == nil && pmRateNull.Valid {
		v := pmRateNull.Int64
		pmRatePtr = &v
	} else if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return false, 0, 0, err
	}

	billable, billableRate := domain.ResolveBillableRate(domain.RateInput{
		ProjectBillable:        projBillable == 1,
		ProjectRateMethod:      domain.RateMethod(rateMethod),
		ProjectHourlyRateCents: projRate,
		ProjectTaskBillable:    ptBillable,
		ProjectTaskRateCents:   ptRatePtr,
		TaskDefaultRateCents:   taskDefaultRate,
		ProjectMemberRateCents: pmRatePtr,
		MemberDefaultRateCents: memberDefaultRate,
	})

	rows, err := tx.QueryContext(ctx, `
		SELECT effective_from, rate_cents
		FROM member_cost_rates
		WHERE workspace_id = ? AND member_id = ? AND deleted_at IS NULL
	`, workspaceID, memberID)
	if err != nil {
		return false, 0, 0, err
	}
	defer rows.Close()

	var history []domain.CostRatePoint
	for rows.Next() {
		var pt domain.CostRatePoint
		if err := rows.Scan(&pt.EffectiveFrom, &pt.RateCents); err != nil {
			return false, 0, 0, err
		}
		history = append(history, pt)
	}
	costRate := domain.ResolveCostRate(history, entryDate)
	return billable, billableRate, costRate, nil
}
