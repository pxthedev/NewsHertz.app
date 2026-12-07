-- Áudio-notícia: roteiro de locução escrito pela IA a partir da matéria e o áudio narrado (WAV).
-- Gerado uma vez por matéria; content_hash muda quando o texto, o modelo ou a voz mudam.
create table if not exists fionova.article_audio (
  article_id text primary key check (length(article_id) between 1 and 100),
  content_hash text not null,
  status text not null check (status in ('generating', 'ready', 'failed')),
  script text,
  audio bytea,
  duration_seconds integer,
  error text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table fionova.article_audio enable row level security;
revoke all on fionova.article_audio from public;
