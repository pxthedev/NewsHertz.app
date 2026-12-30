-- Teto mensal de narrações: marca o pedido que gerou um áudio novo (ouvir um já pronto não conta).
alter table fionova.audio_usage add column if not exists narrated boolean not null default false;
