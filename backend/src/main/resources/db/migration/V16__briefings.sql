-- Briefing do Bip. Cada matéria vira um trecho narrado uma vez só e serve a todos os briefings do
-- dia; o briefing da pessoa é a lista dos trechos dela.
create table if not exists fionova.briefing_segments (
  id text primary key check (length(id) between 1 and 120),
  status text not null check (status in ('generating', 'ready', 'failed')),
  script text,
  pcm bytea,
  sample_rate integer,
  error text,
  updated_at timestamptz not null default now()
);
create table if not exists fionova.briefings (
  id uuid primary key default gen_random_uuid(),
  user_id text not null check (length(user_id) between 1 and 200),
  day date not null,
  plan text not null,
  article_ids text[] not null,
  -- Trechos que entraram no áudio, na ordem. Preenchido quando fica pronto e não muda mais.
  ready_ids text[],
  requested_at timestamptz,
  notified_at timestamptz,
  created_at timestamptz not null default now(),
  unique (user_id, day)
);
create index if not exists briefings_requested on fionova.briefings (requested_at);

alter table fionova.briefing_segments enable row level security;
alter table fionova.briefings enable row level security;
revoke all on fionova.briefing_segments, fionova.briefings from public;

do $$
declare r text;
begin
  foreach r in array array['anon', 'authenticated'] loop
    if exists (select 1 from pg_roles where rolname = r) then
      execute format('revoke all on fionova.briefing_segments, fionova.briefings from %I', r);
    end if;
  end loop;
end $$;
