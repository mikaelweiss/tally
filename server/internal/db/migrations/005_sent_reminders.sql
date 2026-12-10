CREATE TABLE sent_reminders (
    segment_id TEXT NOT NULL,
    device_token TEXT NOT NULL,
    PRIMARY KEY (segment_id, device_token)
);
