ALTER TABLE time_entries ADD COLUMN created_at TEXT NOT NULL DEFAULT '';
UPDATE time_entries SET created_at = COALESCE(
    (SELECT MIN(started_at) FROM time_segments WHERE time_entry_id = time_entries.id AND deleted_at IS NULL),
    updated_at
);
