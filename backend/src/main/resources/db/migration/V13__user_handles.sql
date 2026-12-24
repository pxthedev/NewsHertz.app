-- @ de cada pessoa (users.data.handle), único, e o nome sem acentos, para a pesquisa de perfis.
-- São colunas geradas: acompanham o perfil sozinhas e a pesquisa não precisa abrir o jsonb, que
-- carrega a foto.
alter table fionova.users
  add column if not exists handle text generated always as (data->>'handle') stored,
  add column if not exists search_name text generated always as (
    -- Maiúsculas acentuadas também entram: lower() só as troca em alguns idiomas do banco.
    lower(translate(left(data->>'name', 100),
      'áàâãäåéèêëíìîïóòôõöúùûüçñÁÀÂÃÄÅÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇÑ',
      'aaaaaaeeeeiiiiooooouuuucnaaaaaaeeeeiiiiooooouuuucn'))) stored;

create unique index if not exists users_handle
  on fionova.users (handle) where owner_id = '' and handle is not null;
