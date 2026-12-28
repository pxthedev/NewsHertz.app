-- Avisos da Comunidade: resposta, curtida e novo seguidor. O texto não fica guardado: é montado na
-- leitura, então some junto com a publicação apagada, oculta ou de quem foi bloqueado.
create table if not exists fionova.community_notifications (
  id bigint generated always as identity primary key,
  user_id text not null,
  actor_id text not null,
  type text not null check (type in ('reply', 'like', 'follow')),
  post_id bigint references fionova.community_posts(id) on delete cascade,
  created_at timestamptz not null default now(),
  read_at timestamptz,
  pushed_at timestamptz,
  check (user_id <> actor_id),
  check ((type = 'follow') = (post_id is null))
);
-- Curtir de novo ou voltar a seguir não avisa outra vez.
create unique index if not exists community_notifications_once
  on fionova.community_notifications (user_id, actor_id, type, coalesce(post_id, 0));
create index if not exists community_notifications_user
  on fionova.community_notifications (user_id, created_at desc);
create index if not exists community_notifications_actor
  on fionova.community_notifications (actor_id);
create index if not exists community_notifications_post
  on fionova.community_notifications (post_id);
create index if not exists community_notifications_push
  on fionova.community_notifications (created_at) where pushed_at is null and read_at is null;

-- Matéria em debate na publicação. Sem chave estrangeira: a publicação continua se a matéria sair.
alter table fionova.community_posts add column if not exists article_id text
  check (length(article_id) between 1 and 100);
create index if not exists community_posts_article
  on fionova.community_posts (article_id, id desc)
  where article_id is not null and parent_id is null;

alter table fionova.community_notifications enable row level security;
revoke all on fionova.community_notifications from public;

do $$
declare r text;
begin
  foreach r in array array['anon', 'authenticated'] loop
    if exists (select 1 from pg_roles where rolname = r) then
      execute format('revoke all on fionova.community_notifications from %I', r);
    end if;
  end loop;
end $$;
