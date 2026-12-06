-- =====================================================================
--  SPECKTACULAR: Supabase database setup
--
--  1. Change the teacher PIN on the line marked  >>> CHANGE THIS <<<
--     (at least 6 characters; you can change it later in the game).
--  2. Supabase dashboard -> SQL Editor -> New query -> paste ALL of this -> Run.
--
--  Safe to run again: it never deletes data and never changes an existing PIN.
--
--  Security design: the game uses the public "anon" key. Students and the
--  browser can NOT read or write the tables directly (row level security is on
--  with no policies). Everything goes through the functions below, which check
--  the student's login token or the teacher PIN. PINs are stored as bcrypt hashes.
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

-- ---------- tables ----------
create table if not exists public.spk_students (
  id            uuid primary key default gen_random_uuid(),
  name          text not null,
  pin_hash      text not null,
  token         uuid not null default gen_random_uuid(),
  data          jsonb not null default '{}'::jsonb,
  failed_logins int not null default 0,
  locked_until  timestamptz,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create unique index if not exists spk_students_name_lower on public.spk_students (lower(name));

create table if not exists public.spk_hof (
  student_id uuid primary key references public.spk_students(id) on delete cascade,
  entry      jsonb not null,
  created_at timestamptz not null default now()
);

create table if not exists public.spk_settings (
  id               int primary key default 1 check (id = 1),
  teacher_pin_hash text not null,
  word_text        text,
  inactive_sets    jsonb not null default '[]'::jsonb,
  failed_logins    int not null default 0,
  locked_until     timestamptz
);

alter table public.spk_students enable row level security;
alter table public.spk_hof      enable row level security;
alter table public.spk_settings enable row level security;
revoke all on table public.spk_students, public.spk_hof, public.spk_settings from anon, authenticated;

insert into public.spk_settings (id, teacher_pin_hash)
values (1, extensions.crypt('change-me-2027', extensions.gen_salt('bf')))   -- >>> CHANGE THIS <<<
on conflict (id) do nothing;

-- ---------- internal helpers (not callable from the browser) ----------
create or replace function public.spk_teacher_ok(p_pin text) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare
  s public.spk_settings;
  v_fails int;
begin
  select * into s from public.spk_settings where id = 1 for update;
  if not found then return 'NOT_SET_UP'; end if;
  if s.locked_until is not null and s.locked_until > now() then return 'LOCKED'; end if;
  if p_pin is null or crypt(p_pin, s.teacher_pin_hash) <> s.teacher_pin_hash then
    v_fails := case when s.locked_until is not null then 1 else s.failed_logins + 1 end;
    update public.spk_settings
       set failed_logins = v_fails,
           locked_until  = case when v_fails >= 5 then now() + interval '10 minutes' end
     where id = 1;
    return 'BAD_PIN';
  end if;
  if s.failed_logins > 0 or s.locked_until is not null then
    update public.spk_settings set failed_logins = 0, locked_until = null where id = 1;
  end if;
  return 'OK';
end $$;

create or replace function public.spk_sync_hof(p_id uuid, p_data jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(p_data->>'done', 'false') = 'true' and jsonb_typeof(p_data->'hof') = 'object' then
    insert into public.spk_hof (student_id, entry) values (p_id, p_data->'hof')
    on conflict (student_id) do update set entry = excluded.entry;
  else
    delete from public.spk_hof where student_id = p_id;
  end if;
end $$;

create or replace function public.spk_bad_data(p_data jsonb) returns boolean
language sql immutable as $$
  select jsonb_typeof(p_data) is distinct from 'object' or pg_column_size(p_data) > 300000
$$;

-- ---------- student functions ----------
create or replace function public.spk_signup(p_name text, p_pin text, p_data jsonb) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  v_name  text := btrim(coalesce(p_name, ''));
  v_id    uuid;
  v_token uuid;
begin
  if length(v_name) < 1 or length(v_name) > 24 then return jsonb_build_object('error', 'BAD_NAME'); end if;
  if coalesce(p_pin, '') !~ '^[0-9]{4}$' then return jsonb_build_object('error', 'BAD_PIN_FORMAT'); end if;
  if public.spk_bad_data(p_data) then return jsonb_build_object('error', 'BAD_DATA'); end if;
  begin
    insert into public.spk_students (name, pin_hash, data)
    values (v_name, crypt(p_pin, gen_salt('bf')), p_data)
    returning id, token into v_id, v_token;
  exception when unique_violation then
    return jsonb_build_object('error', 'NAME_TAKEN');
  end;
  update public.spk_students
     set data = jsonb_set(jsonb_set(data, '{id}', to_jsonb(v_id::text)), '{name}', to_jsonb(v_name))
   where id = v_id;
  return jsonb_build_object('id', v_id, 'token', v_token);
end $$;

create or replace function public.spk_login(p_name text, p_pin text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  s public.spk_students;
  v_fails int;
begin
  select * into s from public.spk_students where lower(name) = lower(btrim(coalesce(p_name, ''))) for update;
  if not found then return jsonb_build_object('error', 'NO_SUCH_PLAYER'); end if;
  if s.locked_until is not null and s.locked_until > now() then return jsonb_build_object('error', 'LOCKED'); end if;
  if crypt(coalesce(p_pin, ''), s.pin_hash) <> s.pin_hash then
    v_fails := case when s.locked_until is not null then 1 else s.failed_logins + 1 end;
    update public.spk_students
       set failed_logins = v_fails,
           locked_until  = case when v_fails >= 8 then now() + interval '5 minutes' end
     where id = s.id;
    return jsonb_build_object('error', 'BAD_PIN');
  end if;
  if s.failed_logins > 0 or s.locked_until is not null then
    update public.spk_students set failed_logins = 0, locked_until = null where id = s.id;
  end if;
  return jsonb_build_object('id', s.id, 'token', s.token, 'name', s.name, 'data', s.data);
end $$;

create or replace function public.spk_load(p_id uuid, p_token uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare s public.spk_students;
begin
  select * into s from public.spk_students where id = p_id and token = p_token;
  if not found then return jsonb_build_object('error', 'BAD_TOKEN'); end if;
  return jsonb_build_object('name', s.name, 'data', s.data, 'updated_at', s.updated_at);
end $$;

create or replace function public.spk_save(p_id uuid, p_token uuid, p_data jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if public.spk_bad_data(p_data) then return jsonb_build_object('error', 'BAD_DATA'); end if;
  update public.spk_students
     set data = jsonb_set(p_data, '{name}', to_jsonb(name)), updated_at = now()
   where id = p_id and token = p_token;
  if not found then return jsonb_build_object('error', 'BAD_TOKEN'); end if;
  perform public.spk_sync_hof(p_id, p_data);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.spk_hof_list() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(h.entry || jsonb_build_object('name', s.name, 'pid', s.id) order by h.created_at desc), '[]'::jsonb)
  from (select * from public.spk_hof order by created_at desc limit 500) h
  join public.spk_students s on s.id = h.student_id
$$;

create or replace function public.spk_get_settings() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(
    (select jsonb_build_object('word_text', word_text, 'inactive_sets', inactive_sets) from public.spk_settings where id = 1),
    '{}'::jsonb)
$$;

-- ---------- teacher functions (all need the teacher PIN) ----------
create or replace function public.spk_teacher_login(p_pin text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v text := public.spk_teacher_ok(p_pin);
begin
  if v <> 'OK' then return jsonb_build_object('error', v); end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.spk_teacher_students(p_pin text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v text := public.spk_teacher_ok(p_pin);
begin
  if v <> 'OK' then return jsonb_build_object('error', v); end if;
  return jsonb_build_object('students', coalesce((
    select jsonb_agg(jsonb_build_object('id', id, 'name', name, 'data', data, 'updated_at', updated_at,
                                        'locked', coalesce(locked_until > now(), false)) order by lower(name))
    from public.spk_students), '[]'::jsonb));
end $$;

create or replace function public.spk_teacher_update_student(p_pin text, p_id uuid, p_data jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v text := public.spk_teacher_ok(p_pin);
begin
  if v <> 'OK' then return jsonb_build_object('error', v); end if;
  if public.spk_bad_data(p_data) then return jsonb_build_object('error', 'BAD_DATA'); end if;
  update public.spk_students
     set data = jsonb_set(p_data, '{name}', to_jsonb(name)), updated_at = now()
   where id = p_id;
  if not found then return jsonb_build_object('error', 'NO_SUCH_PLAYER'); end if;
  perform public.spk_sync_hof(p_id, p_data);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.spk_teacher_delete_student(p_pin text, p_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v text := public.spk_teacher_ok(p_pin);
begin
  if v <> 'OK' then return jsonb_build_object('error', v); end if;
  delete from public.spk_students where id = p_id;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.spk_teacher_set_student_pin(p_pin text, p_id uuid, p_new_pin text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare v text := public.spk_teacher_ok(p_pin);
begin
  if v <> 'OK' then return jsonb_build_object('error', v); end if;
  if coalesce(p_new_pin, '') !~ '^[0-9]{4}$' then return jsonb_build_object('error', 'BAD_PIN_FORMAT'); end if;
  update public.spk_students
     set pin_hash = crypt(p_new_pin, gen_salt('bf')), failed_logins = 0, locked_until = null
   where id = p_id;
  if not found then return jsonb_build_object('error', 'NO_SUCH_PLAYER'); end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.spk_teacher_save_settings(p_pin text, p_word_text text, p_inactive_sets jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v text := public.spk_teacher_ok(p_pin);
begin
  if v <> 'OK' then return jsonb_build_object('error', v); end if;
  if length(coalesce(p_word_text, '')) > 500000 then return jsonb_build_object('error', 'BAD_DATA'); end if;
  update public.spk_settings
     set word_text = p_word_text,
         inactive_sets = case when jsonb_typeof(p_inactive_sets) = 'array' then p_inactive_sets else '[]'::jsonb end
   where id = 1;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.spk_teacher_set_pin(p_pin text, p_new_pin text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare v text := public.spk_teacher_ok(p_pin);
begin
  if v <> 'OK' then return jsonb_build_object('error', v); end if;
  if length(coalesce(p_new_pin, '')) < 6 or length(p_new_pin) > 60 then return jsonb_build_object('error', 'BAD_PIN_FORMAT'); end if;
  update public.spk_settings set teacher_pin_hash = crypt(p_new_pin, gen_salt('bf')) where id = 1;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.spk_teacher_clear_hof(p_pin text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v text := public.spk_teacher_ok(p_pin);
begin
  if v <> 'OK' then return jsonb_build_object('error', v); end if;
  delete from public.spk_hof where true;
  return jsonb_build_object('ok', true);
end $$;

-- ---------- permissions ----------
revoke execute on function public.spk_teacher_ok(text)           from public, anon, authenticated;
revoke execute on function public.spk_sync_hof(uuid, jsonb)      from public, anon, authenticated;
revoke execute on function public.spk_bad_data(jsonb)            from public, anon, authenticated;

grant execute on function
  public.spk_signup(text, text, jsonb),
  public.spk_login(text, text),
  public.spk_load(uuid, uuid),
  public.spk_save(uuid, uuid, jsonb),
  public.spk_hof_list(),
  public.spk_get_settings(),
  public.spk_teacher_login(text),
  public.spk_teacher_students(text),
  public.spk_teacher_update_student(text, uuid, jsonb),
  public.spk_teacher_delete_student(text, uuid),
  public.spk_teacher_set_student_pin(text, uuid, text),
  public.spk_teacher_save_settings(text, text, jsonb),
  public.spk_teacher_set_pin(text, text),
  public.spk_teacher_clear_hof(text)
to anon, authenticated;

notify pgrst, 'reload schema';
