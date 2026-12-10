import Foundation
import GRDB

public final class TallyDatabase: Sendable {
    public let queue: DatabaseQueue

    public init(path: String) throws {
        var config = Configuration()
        config.foreignKeysEnabled = true
        self.queue = try DatabaseQueue(path: path, configuration: config)
        try Self.migrator.migrate(queue)
    }

    public static func inMemory() throws -> TallyDatabase {
        try TallyDatabase(path: ":memory:")
    }

    public static func defaultAppSupportURL(appGroupID: String? = nil) throws -> URL {
        let baseDir: URL
        if let appGroupID,
           let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            baseDir = groupURL.appendingPathComponent("Tally", isDirectory: true)
        } else {
            let appSupport = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            baseDir = appSupport.appendingPathComponent("Tally", isDirectory: true)
        }
        try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        return baseDir.appendingPathComponent("tally.sqlite")
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1_initial") { db in
            try db.create(table: "workspaces") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                t.column("connection_mode", .text).notNull().defaults(to: "local")
                t.column("server_url", .text)
                t.column("current_member_id", .text).notNull().defaults(to: "local-owner")
                t.column("current_role", .text).notNull().defaults(to: "admin")
                t.column("timer_mode", .text).notNull().defaults(to: "duration")
                t.column("week_start_day", .integer).notNull().defaults(to: 1)
                t.column("approvals_enabled", .boolean).notNull().defaults(to: false)
                t.column("default_currency", .text).notNull().defaults(to: "USD")
                t.column("idle_threshold_minutes", .integer).notNull().defaults(to: 15)
                t.column("invoice_prefix", .text).notNull().defaults(to: "INV-")
                t.column("next_invoice_number", .integer).notNull().defaults(to: 1)
                t.column("business_profile_json", .text).notNull().defaults(to: "{}")
                t.column("last_sync_seq", .integer).notNull().defaults(to: 0)
                t.column("updated_at", .text).notNull()
            }

            try db.create(table: "workspace_members") { t in
                t.column("id", .text).primaryKey()
                t.column("workspace_id", .text).notNull().references("workspaces", onDelete: .cascade)
                t.column("user_id", .text).notNull()
                t.column("display_name", .text).notNull()
                t.column("email", .text).notNull().defaults(to: "")
                t.column("role", .text).notNull().defaults(to: "member")
                t.column("default_billable_rate_cents", .integer).notNull().defaults(to: 0)
                t.column("active", .boolean).notNull().defaults(to: true)
                t.column("sync_seq", .integer).notNull().defaults(to: 0)
                t.column("deleted_at", .text)
            }

            try db.create(table: "member_cost_rates") { t in
                t.column("id", .text).primaryKey()
                t.column("workspace_id", .text).notNull().references("workspaces", onDelete: .cascade)
                t.column("member_id", .text).notNull()
                t.column("rate_cents", .integer).notNull()
                t.column("effective_from", .text).notNull()
                t.column("sync_seq", .integer).notNull().defaults(to: 0)
                t.column("deleted_at", .text)
            }

            try db.create(table: "clients") { t in
                t.column("id", .text).primaryKey()
                t.column("workspace_id", .text).notNull().references("workspaces", onDelete: .cascade)
                t.column("name", .text).notNull()
                t.column("address", .text).notNull().defaults(to: "")
                t.column("email", .text).notNull().defaults(to: "")
                t.column("currency", .text).notNull().defaults(to: "USD")
                t.column("default_rounding", .text).notNull().defaults(to: "none")
                t.column("archived", .boolean).notNull().defaults(to: false)
                t.column("sync_seq", .integer).notNull().defaults(to: 0)
                t.column("deleted_at", .text)
            }

            try db.create(table: "projects") { t in
                t.column("id", .text).primaryKey()
                t.column("workspace_id", .text).notNull().references("workspaces", onDelete: .cascade)
                t.column("client_id", .text).notNull().references("clients")
                t.column("name", .text).notNull()
                t.column("code", .text).notNull().defaults(to: "")
                t.column("billable", .boolean).notNull().defaults(to: true)
                t.column("rate_method", .text).notNull().defaults(to: "project")
                t.column("hourly_rate_cents", .integer).notNull().defaults(to: 0)
                t.column("archived", .boolean).notNull().defaults(to: false)
                t.column("sync_seq", .integer).notNull().defaults(to: 0)
                t.column("deleted_at", .text)
            }

            try db.create(table: "tasks") { t in
                t.column("id", .text).primaryKey()
                t.column("workspace_id", .text).notNull().references("workspaces", onDelete: .cascade)
                t.column("name", .text).notNull()
                t.column("default_billable", .boolean).notNull().defaults(to: true)
                t.column("default_hourly_rate_cents", .integer).notNull().defaults(to: 0)
                t.column("archived", .boolean).notNull().defaults(to: false)
                t.column("sync_seq", .integer).notNull().defaults(to: 0)
                t.column("deleted_at", .text)
            }

            try db.create(table: "project_tasks") { t in
                t.column("id", .text).primaryKey()
                t.column("workspace_id", .text).notNull().references("workspaces", onDelete: .cascade)
                t.column("project_id", .text).notNull().references("projects", onDelete: .cascade)
                t.column("task_id", .text).notNull().references("tasks", onDelete: .cascade)
                t.column("billable", .boolean).notNull().defaults(to: true)
                t.column("hourly_rate_cents", .integer)
                t.column("sync_seq", .integer).notNull().defaults(to: 0)
                t.column("deleted_at", .text)
            }

            try db.create(table: "project_members") { t in
                t.column("id", .text).primaryKey()
                t.column("workspace_id", .text).notNull().references("workspaces", onDelete: .cascade)
                t.column("project_id", .text).notNull().references("projects", onDelete: .cascade)
                t.column("member_id", .text).notNull()
                t.column("hourly_rate_override_cents", .integer)
                t.column("sync_seq", .integer).notNull().defaults(to: 0)
                t.column("deleted_at", .text)
            }

            try db.create(table: "invoices") { t in
                t.column("id", .text).primaryKey()
                t.column("workspace_id", .text).notNull().references("workspaces", onDelete: .cascade)
                t.column("client_id", .text).notNull().references("clients")
                t.column("invoice_number", .text).notNull()
                t.column("status", .text).notNull().defaults(to: "draft")
                t.column("issue_date", .text).notNull()
                t.column("due_date", .text).notNull()
                t.column("currency", .text).notNull().defaults(to: "USD")
                t.column("grouping_mode", .text).notNull().defaults(to: "task")
                t.column("rounding_mode", .text).notNull().defaults(to: "none")
                t.column("tax_percent_bps", .integer).notNull().defaults(to: 0)
                t.column("discount_percent_bps", .integer).notNull().defaults(to: 0)
                t.column("subtotal_cents", .integer).notNull().defaults(to: 0)
                t.column("tax_cents", .integer).notNull().defaults(to: 0)
                t.column("total_cents", .integer).notNull().defaults(to: 0)
                t.column("notes", .text).notNull().defaults(to: "")
                t.column("sent_at", .text)
                t.column("paid_at", .text)
                t.column("sync_seq", .integer).notNull().defaults(to: 0)
                t.column("deleted_at", .text)
            }

            try db.create(table: "invoice_line_items") { t in
                t.column("id", .text).primaryKey()
                t.column("workspace_id", .text).notNull().references("workspaces", onDelete: .cascade)
                t.column("invoice_id", .text).notNull().references("invoices", onDelete: .cascade)
                t.column("sort_order", .integer).notNull().defaults(to: 0)
                t.column("description", .text).notNull()
                t.column("quantity_minutes", .integer).notNull().defaults(to: 0)
                t.column("unit_rate_cents", .integer).notNull().defaults(to: 0)
                t.column("amount_cents", .integer).notNull().defaults(to: 0)
                t.column("sync_seq", .integer).notNull().defaults(to: 0)
            }

            try db.create(table: "time_entries") { t in
                t.column("id", .text).primaryKey()
                t.column("workspace_id", .text).notNull().references("workspaces", onDelete: .cascade)
                t.column("member_id", .text).notNull()
                t.column("project_id", .text).notNull().references("projects")
                t.column("task_id", .text).notNull().references("tasks")
                t.column("entry_date", .text).notNull()
                t.column("notes", .text).notNull().defaults(to: "")
                t.column("billable", .boolean).notNull().defaults(to: true)
                t.column("billable_rate_cents", .integer).notNull().defaults(to: 0)
                t.column("cost_rate_cents", .integer).notNull().defaults(to: 0)
                t.column("invoice_id", .text)
                t.column("locked_reason", .text).notNull().defaults(to: "none")
                t.column("sync_seq", .integer).notNull().defaults(to: 0)
                t.column("deleted_at", .text)
            }

            try db.create(table: "time_segments") { t in
                t.column("id", .text).primaryKey()
                t.column("workspace_id", .text).notNull().references("workspaces", onDelete: .cascade)
                t.column("time_entry_id", .text).notNull().references("time_entries", onDelete: .cascade)
                t.column("started_at", .text).notNull()
                t.column("ended_at", .text)
                t.column("source", .text).notNull().defaults(to: "macos")
                t.column("sync_seq", .integer).notNull().defaults(to: 0)
                t.column("deleted_at", .text)
            }

            try db.create(table: "timesheet_weeks") { t in
                t.column("id", .text).primaryKey()
                t.column("workspace_id", .text).notNull().references("workspaces", onDelete: .cascade)
                t.column("member_id", .text).notNull()
                t.column("week_start_date", .text).notNull()
                t.column("status", .text).notNull().defaults(to: "open")
                t.column("submitted_at", .text)
                t.column("reviewed_by", .text)
                t.column("reviewed_at", .text)
                t.column("return_note", .text).notNull().defaults(to: "")
                t.column("sync_seq", .integer).notNull().defaults(to: 0)
            }

            try db.create(table: "pending_mutations") { t in
                t.column("id", .text).primaryKey()
                t.column("workspace_id", .text).notNull().references("workspaces", onDelete: .cascade)
                t.column("mutation_type", .text).notNull()
                t.column("entity_id", .text).notNull()
                t.column("payload_json", .text).notNull()
                t.column("created_at", .text).notNull()
                t.column("attempts", .integer).notNull().defaults(to: 0)
                t.column("last_error", .text)
            }
            try db.create(index: "idx_pending_mutations_ws", on: "pending_mutations", columns: ["workspace_id", "created_at"])
        }
        migrator.registerMigration("v2_entry_non_billable") { db in
            try db.alter(table: "time_entries") { t in
                t.add(column: "non_billable", .boolean).notNull().defaults(to: false)
            }
        }
        migrator.registerMigration("v3_entry_created_at") { db in
            try db.alter(table: "time_entries") { t in
                t.add(column: "created_at", .text).notNull().defaults(to: "")
            }
            try db.execute(sql: """
                UPDATE time_entries SET created_at = COALESCE(
                    (SELECT MIN(started_at) FROM time_segments WHERE time_entry_id = time_entries.id AND deleted_at IS NULL), ''
                )
                """)
        }
        return migrator
    }
}
