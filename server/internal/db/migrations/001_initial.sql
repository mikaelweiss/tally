CREATE TABLE IF NOT EXISTS users (
    id TEXT PRIMARY KEY,
    email TEXT UNIQUE,
    display_name TEXT NOT NULL,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS sessions (
    token_hash TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    device_name TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL,
    expires_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS auth_otps (
    id TEXT PRIMARY KEY,
    email TEXT NOT NULL,
    code_hash TEXT NOT NULL,
    expires_at TEXT NOT NULL,
    consumed_at TEXT,
    created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_auth_otps_email ON auth_otps(email, created_at);

CREATE TABLE IF NOT EXISTS workspaces (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    timer_mode TEXT NOT NULL DEFAULT 'duration',
    week_start_day INTEGER NOT NULL DEFAULT 1,
    approvals_enabled INTEGER NOT NULL DEFAULT 0,
    default_currency TEXT NOT NULL DEFAULT 'USD',
    idle_threshold_minutes INTEGER NOT NULL DEFAULT 15,
    invoice_prefix TEXT NOT NULL DEFAULT 'INV-',
    next_invoice_number INTEGER NOT NULL DEFAULT 1,
    business_profile_json TEXT NOT NULL DEFAULT '{}',
    sync_seq INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS invite_codes (
    id TEXT PRIMARY KEY,
    workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    code_hash TEXT NOT NULL UNIQUE,
    role TEXT NOT NULL DEFAULT 'member',
    email TEXT,
    created_by TEXT NOT NULL REFERENCES users(id),
    expires_at TEXT NOT NULL,
    redeemed_at TEXT,
    redeemed_by TEXT REFERENCES users(id),
    created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS workspace_members (
    id TEXT PRIMARY KEY,
    workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    display_name TEXT NOT NULL,
    email TEXT NOT NULL DEFAULT '',
    role TEXT NOT NULL,
    default_billable_rate_cents INTEGER NOT NULL DEFAULT 0,
    active INTEGER NOT NULL DEFAULT 1,
    sync_seq INTEGER NOT NULL DEFAULT 0,
    updated_at TEXT NOT NULL,
    deleted_at TEXT,
    UNIQUE(workspace_id, user_id)
);
CREATE INDEX IF NOT EXISTS idx_workspace_members_sync ON workspace_members(workspace_id, sync_seq);

CREATE TABLE IF NOT EXISTS member_cost_rates (
    id TEXT PRIMARY KEY,
    workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    member_id TEXT NOT NULL REFERENCES workspace_members(id) ON DELETE CASCADE,
    rate_cents INTEGER NOT NULL,
    effective_from TEXT NOT NULL,
    sync_seq INTEGER NOT NULL DEFAULT 0,
    updated_at TEXT NOT NULL,
    deleted_at TEXT
);
CREATE INDEX IF NOT EXISTS idx_member_cost_rates_sync ON member_cost_rates(workspace_id, sync_seq);
CREATE INDEX IF NOT EXISTS idx_member_cost_rates_lookup ON member_cost_rates(member_id, effective_from);

CREATE TABLE IF NOT EXISTS clients (
    id TEXT PRIMARY KEY,
    workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    address TEXT NOT NULL DEFAULT '',
    email TEXT NOT NULL DEFAULT '',
    currency TEXT NOT NULL DEFAULT 'USD',
    default_rounding TEXT NOT NULL DEFAULT 'none',
    archived INTEGER NOT NULL DEFAULT 0,
    sync_seq INTEGER NOT NULL DEFAULT 0,
    updated_at TEXT NOT NULL,
    deleted_at TEXT
);
CREATE INDEX IF NOT EXISTS idx_clients_sync ON clients(workspace_id, sync_seq);

CREATE TABLE IF NOT EXISTS projects (
    id TEXT PRIMARY KEY,
    workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    client_id TEXT NOT NULL REFERENCES clients(id),
    name TEXT NOT NULL,
    code TEXT NOT NULL DEFAULT '',
    billable INTEGER NOT NULL DEFAULT 1,
    rate_method TEXT NOT NULL DEFAULT 'project',
    hourly_rate_cents INTEGER NOT NULL DEFAULT 0,
    budget_type TEXT NOT NULL DEFAULT 'none',
    budget_value INTEGER NOT NULL DEFAULT 0,
    archived INTEGER NOT NULL DEFAULT 0,
    sync_seq INTEGER NOT NULL DEFAULT 0,
    updated_at TEXT NOT NULL,
    deleted_at TEXT
);
CREATE INDEX IF NOT EXISTS idx_projects_sync ON projects(workspace_id, sync_seq);

CREATE TABLE IF NOT EXISTS tasks (
    id TEXT PRIMARY KEY,
    workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    default_billable INTEGER NOT NULL DEFAULT 1,
    default_hourly_rate_cents INTEGER NOT NULL DEFAULT 0,
    archived INTEGER NOT NULL DEFAULT 0,
    sync_seq INTEGER NOT NULL DEFAULT 0,
    updated_at TEXT NOT NULL,
    deleted_at TEXT
);
CREATE INDEX IF NOT EXISTS idx_tasks_sync ON tasks(workspace_id, sync_seq);

CREATE TABLE IF NOT EXISTS project_tasks (
    id TEXT PRIMARY KEY,
    workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
    task_id TEXT NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
    billable INTEGER NOT NULL DEFAULT 1,
    hourly_rate_cents INTEGER,
    sync_seq INTEGER NOT NULL DEFAULT 0,
    updated_at TEXT NOT NULL,
    deleted_at TEXT,
    UNIQUE(project_id, task_id)
);
CREATE INDEX IF NOT EXISTS idx_project_tasks_sync ON project_tasks(workspace_id, sync_seq);

CREATE TABLE IF NOT EXISTS project_members (
    id TEXT PRIMARY KEY,
    workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
    member_id TEXT NOT NULL REFERENCES workspace_members(id) ON DELETE CASCADE,
    hourly_rate_override_cents INTEGER,
    sync_seq INTEGER NOT NULL DEFAULT 0,
    updated_at TEXT NOT NULL,
    deleted_at TEXT,
    UNIQUE(project_id, member_id)
);
CREATE INDEX IF NOT EXISTS idx_project_members_sync ON project_members(workspace_id, sync_seq);

CREATE TABLE IF NOT EXISTS invoices (
    id TEXT PRIMARY KEY,
    workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    client_id TEXT NOT NULL REFERENCES clients(id),
    invoice_number TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'draft',
    issue_date TEXT NOT NULL,
    due_date TEXT NOT NULL,
    currency TEXT NOT NULL,
    grouping_mode TEXT NOT NULL,
    rounding_mode TEXT NOT NULL,
    tax_percent_bps INTEGER NOT NULL DEFAULT 0,
    discount_percent_bps INTEGER NOT NULL DEFAULT 0,
    subtotal_cents INTEGER NOT NULL DEFAULT 0,
    tax_cents INTEGER NOT NULL DEFAULT 0,
    total_cents INTEGER NOT NULL DEFAULT 0,
    notes TEXT NOT NULL DEFAULT '',
    client_snapshot_json TEXT NOT NULL DEFAULT '{}',
    business_snapshot_json TEXT NOT NULL DEFAULT '{}',
    sent_at TEXT,
    paid_at TEXT,
    sync_seq INTEGER NOT NULL DEFAULT 0,
    updated_at TEXT NOT NULL,
    deleted_at TEXT,
    UNIQUE(workspace_id, invoice_number)
);
CREATE INDEX IF NOT EXISTS idx_invoices_sync ON invoices(workspace_id, sync_seq);

CREATE TABLE IF NOT EXISTS invoice_line_items (
    id TEXT PRIMARY KEY,
    workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    invoice_id TEXT NOT NULL REFERENCES invoices(id) ON DELETE CASCADE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    description TEXT NOT NULL,
    quantity_minutes INTEGER NOT NULL DEFAULT 0,
    unit_rate_cents INTEGER NOT NULL DEFAULT 0,
    amount_cents INTEGER NOT NULL DEFAULT 0,
    sync_seq INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_invoice_line_items_sync ON invoice_line_items(workspace_id, sync_seq);

CREATE TABLE IF NOT EXISTS time_entries (
    id TEXT PRIMARY KEY,
    workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    member_id TEXT NOT NULL REFERENCES workspace_members(id),
    project_id TEXT NOT NULL REFERENCES projects(id),
    task_id TEXT NOT NULL REFERENCES tasks(id),
    entry_date TEXT NOT NULL,
    notes TEXT NOT NULL DEFAULT '',
    billable INTEGER NOT NULL DEFAULT 1,
    billable_rate_cents INTEGER NOT NULL DEFAULT 0,
    cost_rate_cents INTEGER NOT NULL DEFAULT 0,
    invoice_id TEXT REFERENCES invoices(id),
    locked_reason TEXT NOT NULL DEFAULT 'none',
    sync_seq INTEGER NOT NULL DEFAULT 0,
    updated_at TEXT NOT NULL,
    deleted_at TEXT
);
CREATE INDEX IF NOT EXISTS idx_time_entries_sync ON time_entries(workspace_id, sync_seq);
CREATE INDEX IF NOT EXISTS idx_time_entries_member_date ON time_entries(workspace_id, member_id, entry_date);
CREATE INDEX IF NOT EXISTS idx_time_entries_invoice ON time_entries(invoice_id);

CREATE TABLE IF NOT EXISTS time_segments (
    id TEXT PRIMARY KEY,
    workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    time_entry_id TEXT NOT NULL REFERENCES time_entries(id) ON DELETE CASCADE,
    started_at TEXT NOT NULL,
    ended_at TEXT,
    source TEXT NOT NULL DEFAULT 'macos',
    sync_seq INTEGER NOT NULL DEFAULT 0,
    updated_at TEXT NOT NULL,
    deleted_at TEXT
);
CREATE INDEX IF NOT EXISTS idx_time_segments_sync ON time_segments(workspace_id, sync_seq);
CREATE INDEX IF NOT EXISTS idx_time_segments_entry ON time_segments(time_entry_id);

CREATE TABLE IF NOT EXISTS timesheet_weeks (
    id TEXT PRIMARY KEY,
    workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    member_id TEXT NOT NULL REFERENCES workspace_members(id),
    week_start_date TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'open',
    submitted_at TEXT,
    reviewed_by TEXT REFERENCES workspace_members(id),
    reviewed_at TEXT,
    return_note TEXT NOT NULL DEFAULT '',
    sync_seq INTEGER NOT NULL DEFAULT 0,
    updated_at TEXT NOT NULL,
    UNIQUE(workspace_id, member_id, week_start_date)
);
CREATE INDEX IF NOT EXISTS idx_timesheet_weeks_sync ON timesheet_weeks(workspace_id, sync_seq);

CREATE TABLE IF NOT EXISTS push_devices (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    device_token TEXT NOT NULL UNIQUE,
    platform TEXT NOT NULL DEFAULT 'ios',
    forgotten_timer_minutes INTEGER NOT NULL DEFAULT 240,
    updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS processed_mutations (
    workspace_id TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    mutation_id TEXT NOT NULL,
    result_json TEXT NOT NULL,
    created_at TEXT NOT NULL,
    PRIMARY KEY (workspace_id, mutation_id)
);
