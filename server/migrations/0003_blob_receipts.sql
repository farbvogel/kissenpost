-- Dateien (Bilder, Sprachnachrichten, Dokumente) liegen nur auf den Endgeräten.
-- Der Server ist Zwischenstation: Jedes Gerät bestätigt den Empfang, danach wird gelöscht.
create table blob_receipts (
    blob_id uuid not null references blobs on delete cascade,
    device_id uuid not null references devices on delete cascade,
    primary key (blob_id, device_id)
);
create index blobs_created on blobs (created_at);
