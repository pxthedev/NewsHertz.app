-- Playlist de áudio-notícias (aba Salvos): o que cada pessoa guardou para ouvir. O áudio em si fica
-- em article_audio, um por matéria, e serve a todas as playlists.
create table if not exists fionova.user_audio_playlist (
  user_id text not null check (length(user_id) between 1 and 200),
  article_id text not null check (length(article_id) between 1 and 100),
  added_at timestamptz not null default now(),
  primary key (user_id, article_id)
);
alter table fionova.user_audio_playlist enable row level security;
revoke all on fionova.user_audio_playlist from public;

-- Forma de gerar com que o áudio foi feito. Um áudio pronto na versão atual vale para sempre: não é
-- narrado de novo quando o texto da matéria, o modelo ou a voz mudam.
alter table fionova.article_audio add column if not exists version text;
