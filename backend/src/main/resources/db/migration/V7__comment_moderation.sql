-- Moderação de comentários (diretriz 1.2 da App Store): denúncia, bloqueio entre usuários e
-- ocultação automática. Ids de usuário são texto, como fionova.users.id e article_comments.author_id.
alter table fionova.article_comments add column if not exists hidden_at timestamptz;

create table if not exists fionova.comment_reports (
  id bigserial primary key,
  comment_id bigint not null references fionova.article_comments(id) on delete cascade,
  reporter_id text not null,
  reason text not null check (reason in ('spam', 'ofensivo', 'assedio', 'outro')),
  details text check (details is null or char_length(details) <= 500),
  created_at timestamptz not null default now(),
  resolved_at timestamptz,
  unique (comment_id, reporter_id)
);
create index if not exists comment_reports_open
  on fionova.comment_reports (comment_id) where resolved_at is null;
create index if not exists comment_reports_reporter on fionova.comment_reports (reporter_id);
alter table fionova.comment_reports enable row level security;
revoke all on fionova.comment_reports from public;

create table if not exists fionova.user_blocks (
  blocker_id text not null,
  blocked_id text not null,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id)
);
create index if not exists user_blocks_blocked on fionova.user_blocks (blocked_id);
alter table fionova.user_blocks enable row level security;
revoke all on fionova.user_blocks from public;

-- Exclusão de conta apaga os comentários e curtidas da pessoa.
create index if not exists article_comments_author on fionova.article_comments (author_id);
create index if not exists article_comment_likes_user on fionova.article_comment_likes (user_id);

do $$
begin
  if exists (select 1 from pg_roles where rolname = 'anon') then
    revoke all on fionova.comment_reports, fionova.user_blocks from anon;
  end if;
  if exists (select 1 from pg_roles where rolname = 'authenticated') then
    revoke all on fionova.comment_reports, fionova.user_blocks from authenticated;
  end if;
end $$;
