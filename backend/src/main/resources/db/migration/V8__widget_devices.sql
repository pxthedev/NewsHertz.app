-- Widget de sequência do iPhone: liga o identificador do aparelho (identifierForVendor, o mesmo no
-- app e na extensão do widget) à conta que leu. Guardado como hash; o widget consulta sem login.
create table if not exists fionova.widget_devices (
  owner_id text not null default '',
  id text not null check (length(id) between 1 and 1500 and position('/' in id) = 0),
  data jsonb not null check (jsonb_typeof(data) = 'object'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (owner_id, id)
);
alter table fionova.widget_devices enable row level security;
revoke all on fionova.widget_devices from public;
create index if not exists widget_devices_user on fionova.widget_devices ((data->>'userId'));
