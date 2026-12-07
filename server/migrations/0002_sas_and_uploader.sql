-- Sicherheitsnummer per Commit-Reveal: Antwort der gepflegten Person und Offenlegung des beitretenden Geräts.
alter table invites add column reply bytea;
alter table invite_requests add column kind text not null default 'join' check (kind in ('join', 'reveal'));

-- Wer eine Datei hochgeladen hat, darf sie löschen (sonst nur Admins).
alter table blobs add column uploader uuid references devices on delete set null;

create index backups_updated on backups (updated_at);
