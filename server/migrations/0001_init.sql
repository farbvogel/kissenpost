-- Kissenpost Relay: nur Chiffretext und zufällige IDs. Keine Namen, keine IPs.

create table devices (
    id uuid primary key,
    identity_key bytea not null,
    platform text not null check (platform in ('ios', 'android', 'macos', 'windows')),
    push_token text,
    created_at timestamptz not null default now()
);

create table keypackages (
    id bigserial primary key,
    device_id uuid not null references devices on delete cascade,
    kp bytea not null
);
create index keypackages_device on keypackages (device_id, id);

create table groups (
    id uuid primary key,
    epoch bigint not null default 0,
    created_at timestamptz not null default now()
);

-- admin = Gerät der gepflegten Person (darf einladen, aufnehmen, entfernen)
create table group_members (
    group_id uuid not null references groups on delete cascade,
    device_id uuid not null references devices on delete cascade,
    expires_at timestamptz,
    admin boolean not null default false,
    primary key (group_id, device_id)
);
create index group_members_device on group_members (device_id);

create table messages (
    seq bigserial,
    group_id uuid not null references groups on delete cascade,
    epoch bigint not null,
    kind text not null check (kind in ('app', 'commit', 'welcome')),
    priority text not null check (priority in ('urgent', 'normal')),
    ciphertext bytea not null,
    sender uuid,
    recipient uuid,
    created_at timestamptz not null default now(),
    primary key (group_id, seq)
);
create index messages_created on messages (created_at);

create table invites (
    id uuid primary key,
    group_id uuid not null references groups on delete cascade,
    created_by uuid not null references devices on delete cascade,
    tag bytea not null unique,
    expires_at timestamptz not null,
    used boolean not null default false,
    revoked boolean not null default false
);

create table invite_requests (
    invite_id uuid not null references invites on delete cascade,
    payload bytea not null,
    created_at timestamptz not null default now()
);

create table blobs (
    id uuid primary key,
    group_id uuid not null references groups on delete cascade,
    size bigint not null,
    created_at timestamptz not null default now()
);

create table backups (
    id bytea primary key,
    data bytea not null,
    updated_at timestamptz not null default now()
);
