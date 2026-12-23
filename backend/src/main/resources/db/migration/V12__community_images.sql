-- Fotos das publicações da Comunidade: até 4 por publicação, já reduzidas e sem metadados.
-- A foto some junto com a publicação (e com a conta de quem publicou).
create table if not exists fionova.community_images (
  id uuid primary key default gen_random_uuid(),
  post_id bigint not null references fionova.community_posts(id) on delete cascade,
  position smallint not null check (position between 0 and 3),
  width integer not null check (width > 0),
  height integer not null check (height > 0),
  data bytea not null,
  unique (post_id, position)
);

-- Uma publicação pode ser só de fotos, sem texto.
alter table fionova.community_posts drop constraint if exists community_posts_body_check;
alter table fionova.community_posts
  add constraint community_posts_body_check check (char_length(body) <= 500);

alter table fionova.community_images enable row level security;
revoke all on fionova.community_images from public;

do $$
declare r text;
begin
  foreach r in array array['anon', 'authenticated'] loop
    if exists (select 1 from pg_roles where rolname = r) then
      execute format('revoke all on fionova.community_images from %I', r);
    end if;
  end loop;
end $$;
