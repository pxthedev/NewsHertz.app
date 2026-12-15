-- Rumores de tecnologia coletados no X (Twitter). Viram "furo" quando uma matéria sobre o mesmo
-- assunto sai depois do post.
create table if not exists fionova.rumors (
  owner_id text not null default '',
  id text not null check (length(id) between 1 and 1500 and position('/' in id) = 0),
  data jsonb not null check (jsonb_typeof(data) = 'object'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (owner_id, id)
);
alter table fionova.rumors enable row level security;
revoke all on fionova.rumors from public;
create index if not exists rumors_status_posted
  on fionova.rumors ((data->>'status'), (data->>'postedAt') desc, id desc);
create index if not exists rumors_posted on fionova.rumors ((data->>'postedAt') desc, id desc);
