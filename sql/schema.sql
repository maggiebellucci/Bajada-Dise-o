-- =====================================================================
-- BAJADAS DE DISEÑO — esquema completo para Supabase
-- =====================================================================
-- Pegar TODO este archivo en Supabase → SQL Editor → New query → Run.
-- Es seguro correrlo más de una vez (usa IF NOT EXISTS / OR REPLACE
-- donde es posible), salvo que se indique lo contrario.
-- =====================================================================


-- ---------------------------------------------------------------------
-- 0) Extensiones
-- ---------------------------------------------------------------------
create extension if not exists pgcrypto;   -- gen_random_uuid()


-- ---------------------------------------------------------------------
-- 1) PERFILES (rol de cada usuario)
-- ---------------------------------------------------------------------
-- Un perfil se crea SOLO. Cuando alguien entra por primera vez con el
-- magic link, un trigger sobre auth.users crea su fila acá con
-- rol = 'pendiente'. Un admin tiene que asignarle un rol real desde la
-- pestaña "Usuarios" del panel de admin (o directo en Table Editor) para
-- que pueda usar el sistema. Este "on/off" manual es a propósito: evita
-- que cualquiera que sepa el link se autoasigne acceso.

create table if not exists profiles (
  id          uuid primary key references auth.users (id) on delete cascade,
  email       text not null,
  nombre      text not null default '',
  rol         text not null default 'pendiente'
              check (rol in ('pendiente', 'admin', 'account_manager', 'disenadora')),
  activo      boolean not null default true,
  creado_en   timestamptz not null default now()
);

comment on table profiles is 'Un perfil por usuario de auth.users. rol=pendiente hasta que un admin lo asigna.';

-- Función auxiliar: rol del usuario que está haciendo la consulta.
-- security definer + search_path fijo para que las policies puedan
-- usarla sin que cada una tenga que volver a filtrar por RLS (si no,
-- se generaría una referencia circular al leer profiles desde una
-- policy de profiles).
create or replace function rol_actual()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select rol from profiles where id = auth.uid() and activo = true;
$$;

create or replace function es_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(rol_actual() = 'admin', false);
$$;

-- Crea el perfil automáticamente cuando alguien se registra (primer
-- magic link). No le da ningún rol operativo todavía.
create or replace function handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, email, nombre)
  values (new.id, new.email, coalesce(new.raw_user_meta_data->>'nombre', split_part(new.email, '@', 1)))
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function handle_new_user();

-- Un usuario puede editar su propio nombre. Nadie (ni él mismo) puede
-- cambiar su propio rol o activo salvo un admin: lo garantiza este
-- trigger, no la policy de UPDATE (que sólo controla QUÉ FILA se puede
-- tocar, no QUÉ COLUMNA).
create or replace function guardia_profiles_update()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  -- auth.uid() es NULL cuando la consulta corre fuera de una sesión de
  -- usuario autenticado (SQL Editor de Supabase, o el service_role key):
  -- eso ya es acceso total a la base, así que no aplicamos el guardia.
  -- Para cualquier sesión autenticada normal, solo un admin puede tocar
  -- rol/activo (ni siquiera el propio dueño de la fila).
  if auth.uid() is not null and not es_admin() then
    if new.rol is distinct from old.rol or new.activo is distinct from old.activo then
      raise exception 'Solo un admin puede cambiar el rol o el estado activo de un usuario';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_guardia_profiles_update on profiles;
create trigger trg_guardia_profiles_update
  before update on profiles
  for each row execute function guardia_profiles_update();

alter table profiles enable row level security;

drop policy if exists profiles_select on profiles;
create policy profiles_select on profiles
  for select
  to authenticated
  using (true); -- todos necesitan ver nombres para asignar/mostrar autoría

drop policy if exists profiles_update on profiles;
create policy profiles_update on profiles
  for update
  to authenticated
  using (id = auth.uid() or es_admin())
  with check (id = auth.uid() or es_admin());

-- No hay policy de INSERT/DELETE: los perfiles solo se crean por el
-- trigger (que corre como security definer y no pasa por RLS).


-- ---------------------------------------------------------------------
-- 2) VOCABULARIOS CONTROLADOS: marcas y tipos de pieza
-- ---------------------------------------------------------------------
create table if not exists marcas (
  id       uuid primary key default gen_random_uuid(),
  nombre   text not null unique,
  rubro    text not null default 'otro' check (rubro in ('gastronomica', 'inmobiliaria', 'otro')),
  activa   boolean not null default true
);

create table if not exists tipos_pieza (
  id       uuid primary key default gen_random_uuid(),
  nombre   text not null unique,
  activo   boolean not null default true
);

alter table marcas enable row level security;
alter table tipos_pieza enable row level security;

drop policy if exists marcas_select on marcas;
create policy marcas_select on marcas for select to authenticated using (true);
drop policy if exists marcas_admin_write on marcas;
create policy marcas_admin_write on marcas for all to authenticated
  using (es_admin()) with check (es_admin());

drop policy if exists tipos_pieza_select on tipos_pieza;
create policy tipos_pieza_select on tipos_pieza for select to authenticated using (true);
drop policy if exists tipos_pieza_admin_write on tipos_pieza;
create policy tipos_pieza_admin_write on tipos_pieza for all to authenticated
  using (es_admin()) with check (es_admin());

-- Semillas de ejemplo — borralas o cambialas desde la pestaña
-- "Marcas y tipos" del panel de admin una vez que el sistema esté andando.
insert into marcas (nombre, rubro) values
  ('Marca gastronómica 1', 'gastronomica'),
  ('Marca inmobiliaria 1', 'inmobiliaria')
on conflict (nombre) do nothing;

insert into tipos_pieza (nombre) values
  ('Posteo feed'), ('Carrusel'), ('Reel / Video'), ('Story'), ('Pieza para imprimir'), ('Otro')
on conflict (nombre) do nothing;


-- ---------------------------------------------------------------------
-- 3) PEDIDOS
-- ---------------------------------------------------------------------
create table if not exists pedidos (
  id              uuid primary key default gen_random_uuid(),
  marca_id        uuid not null references marcas (id),
  campana         text not null default '',
  tipo_pieza_id   uuid not null references tipos_pieza (id),
  formatos        text[] not null default '{}'
                  check (formatos <@ array['feed', 'story', 'reel', 'print']),
  copy            text not null default '',
  brief           text not null,
  prioridad       text not null default 'normal' check (prioridad in ('baja', 'normal', 'alta')),
  fecha_necesidad date not null,
  creado_por      uuid not null references profiles (id),
  asignado_a      uuid references profiles (id),
  estado          text not null default 'pendiente_de_asignar'
                  check (estado in (
                    'pendiente_de_asignar', 'asignado', 'en_proceso',
                    'en_revision', 'cambios_pedidos', 'aprobado', 'entregado'
                  )),
  ronda_actual    int not null default 1 check (ronda_actual >= 1),
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now(),
  entregado_en    timestamptz
);

create index if not exists idx_pedidos_asignado_a on pedidos (asignado_a);
create index if not exists idx_pedidos_creado_por on pedidos (creado_por);
create index if not exists idx_pedidos_estado on pedidos (estado);
create index if not exists idx_pedidos_fecha_necesidad on pedidos (fecha_necesidad);

comment on table pedidos is 'Un pedido de diseño. El estado avanza a través de una máquina de estados validada por trg_pedidos_transiciones.';

-- ----- Máquina de estados / permisos por rol -----
-- La policy de RLS (más abajo) sólo decide qué FILAS puede llegar a
-- tocar cada rol. Este trigger decide, fila por fila, si la
-- transición concreta (estado viejo -> estado nuevo, quién puede
-- reasignar, qué columnas puede tocar cada rol) es válida. Separar
-- ambas cosas es el patrón recomendado en Postgres/Supabase para
-- reglas de negocio finas: RLS no tiene acceso cómodo a OLD vs NEW.
create or replace function enforce_pedido_transicion()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  actor      uuid := auth.uid();
  actor_rol  text := rol_actual();
begin
  -- Marca automáticamente la fecha de entrega la primera vez que
  -- el estado pasa a 'entregado', sin importar quién lo hizo.
  if new.estado = 'entregado' and old.estado is distinct from 'entregado' and new.entregado_en is null then
    new.entregado_en := now();
  end if;

  -- Sesión sin JWT (SQL Editor / service_role key) = acceso total, ya
  -- confiable por definición: no aplicamos la máquina de estados.
  if actor is null then
    new.actualizado_en := now();
    return new;
  end if;

  if actor_rol = 'admin' then
    new.actualizado_en := now();
    return new; -- el admin puede editar y reasignar libremente
  end if;

  if actor_rol = 'disenadora' then

    if old.estado = 'pendiente_de_asignar' and new.estado = 'asignado' then
      if new.asignado_a is distinct from actor then
        raise exception 'Solo podés tomar el pedido para vos misma';
      end if;

    elsif old.asignado_a = actor then
      if new.asignado_a is distinct from old.asignado_a then
        raise exception 'No podés reasignar el pedido a otra persona';
      end if;
      if not (
        (old.estado = 'asignado'        and new.estado = 'en_proceso') or
        (old.estado = 'en_proceso'      and new.estado = 'en_revision') or
        (old.estado = 'cambios_pedidos' and new.estado in ('en_proceso', 'en_revision')) or
        (old.estado = new.estado)
      ) then
        raise exception 'Transición de estado no permitida para diseñadora: % -> %', old.estado, new.estado;
      end if;
      if new.ronda_actual < old.ronda_actual then
        raise exception 'No se puede retroceder de ronda';
      end if;

    else
      raise exception 'No tenés permiso para modificar este pedido';
    end if;

    if new.marca_id is distinct from old.marca_id
       or new.tipo_pieza_id is distinct from old.tipo_pieza_id
       or new.brief is distinct from old.brief
       or new.creado_por is distinct from old.creado_por
       or new.fecha_necesidad is distinct from old.fecha_necesidad
       or new.prioridad is distinct from old.prioridad then
      raise exception 'La diseñadora no puede editar el brief original del pedido';
    end if;

  elsif actor_rol = 'account_manager' then

    if old.creado_por is distinct from actor then
      raise exception 'Solo podés modificar pedidos que creaste vos';
    end if;
    if new.asignado_a is distinct from old.asignado_a then
      raise exception 'El account manager no reasigna pedidos (lo hace la diseñadora al tomarlo, o un admin)';
    end if;

    if old.estado = new.estado then
      null; -- editar campos del brief mientras no cambia de estado: permitido
    elsif old.estado = 'en_revision' and new.estado = 'aprobado' then
      if old.asignado_a = actor then
        raise exception 'No podés aprobar un pedido que vos mismo ejecutaste';
      end if;
    elsif old.estado = 'en_revision' and new.estado = 'cambios_pedidos' then
      if new.ronda_actual <> old.ronda_actual + 1 then
        raise exception 'Al pedir cambios la ronda tiene que avanzar exactamente en 1';
      end if;
    elsif old.estado = 'aprobado' and new.estado = 'entregado' then
      null;
    else
      raise exception 'Transición de estado no permitida para account manager: % -> %', old.estado, new.estado;
    end if;

  else
    raise exception 'Tu usuario todavía no tiene un rol asignado, o no tiene permiso para modificar pedidos';
  end if;

  new.actualizado_en := now();
  return new;
end;
$$;

drop trigger if exists trg_pedidos_transicion on pedidos;
create trigger trg_pedidos_transicion
  before update on pedidos
  for each row execute function enforce_pedido_transicion();

alter table pedidos enable row level security;

drop policy if exists pedidos_select on pedidos;
create policy pedidos_select on pedidos
  for select to authenticated
  using (
    es_admin()
    or creado_por = auth.uid()
    or asignado_a = auth.uid()
    or estado = 'pendiente_de_asignar'
  );

drop policy if exists pedidos_insert on pedidos;
create policy pedidos_insert on pedidos
  for insert to authenticated
  with check (
    creado_por = auth.uid()
    and rol_actual() in ('account_manager', 'admin')
  );

drop policy if exists pedidos_update on pedidos;
create policy pedidos_update on pedidos
  for update to authenticated
  using (
    es_admin()
    or creado_por = auth.uid()
    or asignado_a = auth.uid()
    or estado = 'pendiente_de_asignar'
  )
  with check (
    es_admin()
    or creado_por = auth.uid()
    or asignado_a = auth.uid()
  );

drop policy if exists pedidos_delete on pedidos;
create policy pedidos_delete on pedidos
  for delete to authenticated
  using (es_admin());


-- ---------------------------------------------------------------------
-- 4) Helper compartido: ¿puede este usuario ver este pedido?
--    (lo usan adjuntos, comentarios y las policies de Storage)
-- ---------------------------------------------------------------------
create or replace function puede_ver_pedido(p_pedido_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from pedidos p
    where p.id = p_pedido_id
      and (
        es_admin()
        or p.creado_por = auth.uid()
        or p.asignado_a = auth.uid()
        or p.estado = 'pendiente_de_asignar'
      )
  );
$$;


-- ---------------------------------------------------------------------
-- 5) ADJUNTOS
-- ---------------------------------------------------------------------
create table if not exists adjuntos (
  id          uuid primary key default gen_random_uuid(),
  pedido_id   uuid not null references pedidos (id) on delete cascade,
  ronda       int not null,
  tipo        text not null check (tipo in ('referencia', 'propuesta', 'final')),
  es_link     boolean not null default false,
  url         text not null,   -- path dentro del bucket 'adjuntos' si es_link=false, o el link externo si es_link=true
  nombre      text not null default '',
  subido_por  uuid not null references profiles (id),
  creado_en   timestamptz not null default now()
);

create index if not exists idx_adjuntos_pedido on adjuntos (pedido_id, ronda);

alter table adjuntos enable row level security;

drop policy if exists adjuntos_select on adjuntos;
create policy adjuntos_select on adjuntos
  for select to authenticated
  using (puede_ver_pedido(pedido_id));

drop policy if exists adjuntos_insert on adjuntos;
create policy adjuntos_insert on adjuntos
  for insert to authenticated
  with check (
    subido_por = auth.uid()
    and puede_ver_pedido(pedido_id)
    and (
      es_admin()
      or (
        rol_actual() = 'account_manager' and tipo = 'referencia'
        and exists (select 1 from pedidos p where p.id = pedido_id and p.creado_por = auth.uid())
      )
      or (
        rol_actual() = 'disenadora' and tipo in ('propuesta', 'final')
        and exists (select 1 from pedidos p where p.id = pedido_id and p.asignado_a = auth.uid())
      )
    )
  );

drop policy if exists adjuntos_delete on adjuntos;
create policy adjuntos_delete on adjuntos
  for delete to authenticated
  using (subido_por = auth.uid() or es_admin());


-- ---------------------------------------------------------------------
-- 6) COMENTARIOS
-- ---------------------------------------------------------------------
create table if not exists comentarios (
  id         uuid primary key default gen_random_uuid(),
  pedido_id  uuid not null references pedidos (id) on delete cascade,
  ronda      int not null,
  autor      uuid not null references profiles (id),
  texto      text not null,
  creado_en  timestamptz not null default now()
);

create index if not exists idx_comentarios_pedido on comentarios (pedido_id, ronda);

alter table comentarios enable row level security;

drop policy if exists comentarios_select on comentarios;
create policy comentarios_select on comentarios
  for select to authenticated
  using (puede_ver_pedido(pedido_id));

drop policy if exists comentarios_insert on comentarios;
create policy comentarios_insert on comentarios
  for insert to authenticated
  with check (autor = auth.uid() and puede_ver_pedido(pedido_id));


-- ---------------------------------------------------------------------
-- 7) REALTIME
-- ---------------------------------------------------------------------
-- Agrega las tablas a la publicación que usa Supabase Realtime, sin
-- error si ya estaban agregadas (por si se corre el script de nuevo).
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'pedidos'
  ) then
    alter publication supabase_realtime add table pedidos;
  end if;
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'adjuntos'
  ) then
    alter publication supabase_realtime add table adjuntos;
  end if;
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'comentarios'
  ) then
    alter publication supabase_realtime add table comentarios;
  end if;
end $$;


-- ---------------------------------------------------------------------
-- 8) STORAGE — bucket privado 'adjuntos' + políticas
-- ---------------------------------------------------------------------
-- Convención de carpetas dentro del bucket: {pedido_id}/{ronda}/{archivo}
-- Así storage.foldername(name) nos da el pedido_id para chequear permisos
-- con la misma función puede_ver_pedido() que usan las tablas.
--
-- allowed_mime_types bloquea video/* a nivel bucket (además del chequeo
-- que hace el frontend antes de intentar subir).

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'adjuntos', 'adjuntos', false, 10485760,
  array[
    'image/png', 'image/jpeg', 'image/webp', 'image/gif',
    'application/pdf',
    'application/msword',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'text/plain'
  ]
)
on conflict (id) do update set
  public = excluded.public,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists storage_adjuntos_select on storage.objects;
create policy storage_adjuntos_select on storage.objects
  for select to authenticated
  using (
    bucket_id = 'adjuntos'
    and puede_ver_pedido((storage.foldername(name))[1]::uuid)
  );

drop policy if exists storage_adjuntos_insert on storage.objects;
create policy storage_adjuntos_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'adjuntos'
    and puede_ver_pedido((storage.foldername(name))[1]::uuid)
  );

drop policy if exists storage_adjuntos_delete on storage.objects;
create policy storage_adjuntos_delete on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'adjuntos'
    and (owner = auth.uid() or es_admin())
  );


-- ---------------------------------------------------------------------
-- Fin. Si todo corrió sin errores, seguí con los pasos de configuración
-- numerados de la guía (DEPLOY.md).
-- ---------------------------------------------------------------------
