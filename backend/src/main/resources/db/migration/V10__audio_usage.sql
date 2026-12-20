-- Cota diária da áudio-notícia: uma linha por pessoa, dia (UTC) e matéria. Ouvir de novo a mesma
-- matéria no mesmo dia não gasta outra vez.
create table if not exists fionova.audio_usage (
  user_id text not null check (length(user_id) between 1 and 200),
  day date not null,
  article_id text not null check (length(article_id) between 1 and 100),
  created_at timestamptz not null default now(),
  primary key (user_id, day, article_id)
);
alter table fionova.audio_usage enable row level security;
revoke all on fionova.audio_usage from public;
create index if not exists audio_usage_day on fionova.audio_usage (day);
