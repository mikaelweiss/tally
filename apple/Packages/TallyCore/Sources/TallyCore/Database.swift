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

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1_initial") { db in
            try db.create(table: "workspaces") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                t.column("connection_mode", .text).notNull().defaults(to: "local")
                t.column("server_url", .text)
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
        return migrator
    }
}
