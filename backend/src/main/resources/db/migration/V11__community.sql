-- Comunidade: publicações curtas, respostas (um nível), curtidas, seguir pessoas e denúncias.
-- Bloqueios continuam em fionova.user_blocks, os mesmos dos comentários.
create table if not exists fionova.community_posts (
  id bigint generated always as identity primary key,
  author_id text not null,
  body text not null check (char_length(body) between 1 and 500),
  parent_id bigint references fionova.community_posts(id) on delete cascade,
  created_at timestamptz not null default now(),
  hidden_at timestamptz
);
create index if not exists community_posts_roots
  on fionova.community_posts (id desc) where parent_id is null;
create index if not exists community_posts_replies on fionova.community_posts (parent_id, id);
create index if not exists community_posts_author on fionova.community_posts (author_id, id desc);

create table if not exists fionova.community_likes (
  post_id bigint not null references fionova.community_posts(id) on delete cascade,
  user_id text not null,
  primary key (post_id, user_id)
);
create index if not exists community_likes_user on fionova.community_likes (user_id);

create table if not exists fionova.community_follows (
  follower_id text not null,
  followed_id text not null,
  created_at timestamptz not null default now(),
  primary key (follower_id, followed_id),
  check (follower_id <> followed_id)
);
create index if not exists community_follows_followed on fionova.community_follows (followed_id);

create table if not exists fionova.community_reports (
  id bigint generated always as identity primary key,
  post_id bigint not null references fionova.community_posts(id) on delete cascade,
  reporter_id text not null,
  reason text not null check (reason in ('spam', 'ofensivo', 'assedio', 'outro')),
  created_at timestamptz not null default now(),
  resolved_at timestamptz,
  unique (post_id, reporter_id)
);
create index if not exists community_reports_reporter on fionova.community_reports (reporter_id);

alter table fionova.community_posts enable row level security;
alter table fionova.community_likes enable row level security;
alter table fionova.community_follows enable row level security;
alter table fionova.community_reports enable row level security;
revoke all on fionova.community_posts, fionova.community_likes, fionova.community_follows,
  fionova.community_reports from public;

do $$
declare r text;
begin
  foreach r in array array['anon', 'authenticated'] loop
    if exists (select 1 from pg_roles where rolname = r) then
      execute format('revoke all on fionova.community_posts, fionova.community_likes, '
        || 'fionova.community_follows, fionova.community_reports from %I', r);
    end if;
  end loop;
end $$;
