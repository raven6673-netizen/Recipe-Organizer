begin;

-- Text-only development contract. No client upload or file storage is connected.
create table public.recipe_household_records (
  household_id uuid not null references public.recipe_households(id) on delete cascade,
  record_kind text not null check (record_kind in ('recipe', 'pantry_item')),
  record_id uuid not null,
  revision bigint not null check (revision > 0),
  change_cursor bigint not null check (change_cursor > 0),
  payload jsonb,
  deleted boolean not null,
  changed_by uuid not null,
  changed_at timestamptz not null,
  check (deleted = (payload is null)),
  primary key (household_id, record_kind, record_id)
);

create table public.recipe_household_changes (
  household_id uuid not null references public.recipe_households(id) on delete cascade,
  change_cursor bigint not null check (change_cursor > 0),
  record_kind text not null check (record_kind in ('recipe', 'pantry_item')),
  record_id uuid not null,
  revision bigint not null check (revision > 0),
  operation text not null check (operation in ('put', 'delete')),
  payload jsonb,
  changed_by uuid not null,
  changed_at timestamptz not null,
  operation_id uuid not null,
  check ((operation = 'delete') = (payload is null)),
  primary key (household_id, change_cursor),
  unique (household_id, changed_by, operation_id),
  unique (household_id, record_kind, record_id, revision)
);

alter table public.recipe_household_records enable row level security;
alter table public.recipe_household_changes enable row level security;
revoke all on public.recipe_household_records, public.recipe_household_changes
  from public, anon, authenticated;
grant select on public.recipe_household_records, public.recipe_household_changes
  to authenticated;
create policy recipe_household_records_member_select on public.recipe_household_records
  for select to authenticated using (
    household_id in (select recipe_household_private.visible_households())
  );
create policy recipe_household_changes_member_select on public.recipe_household_changes
  for select to authenticated using (
    household_id in (select recipe_household_private.visible_households())
  );

create function recipe_household_private.validate_sync_payload(kind text, candidate jsonb)
returns boolean
language plpgsql immutable security invoker set search_path = ''
as $$
begin
  if candidate is null or pg_catalog.jsonb_typeof(candidate) <> 'object'
    or pg_catalog.octet_length(candidate::text) > 65536 then
    return false;
  end if;

  if kind = 'recipe' then
    if exists (
      select 1 from pg_catalog.jsonb_object_keys(candidate) keys(key)
      where keys.key not in ('title', 'ingredients', 'steps')
    ) or pg_catalog.jsonb_typeof(candidate -> 'title') is distinct from 'string'
      or pg_catalog.char_length(pg_catalog.btrim(candidate ->> 'title')) not between 1 and 160
      or pg_catalog.jsonb_typeof(candidate -> 'ingredients') is distinct from 'array'
      or pg_catalog.jsonb_typeof(candidate -> 'steps') is distinct from 'array' then
      return false;
    end if;
    if pg_catalog.jsonb_array_length(candidate -> 'ingredients') > 150
      or pg_catalog.jsonb_array_length(candidate -> 'steps') > 150 then
      return false;
    end if;
    return not exists (
      select 1 from pg_catalog.jsonb_array_elements(
        (candidate -> 'ingredients') || (candidate -> 'steps')
      ) entries(line)
      where pg_catalog.jsonb_typeof(entries.line) <> 'string'
         or pg_catalog.char_length(entries.line #>> '{}') > 4000
    );
  end if;

  if kind = 'pantry_item' then
    if exists (
      select 1 from pg_catalog.jsonb_object_keys(candidate) keys(key)
      where keys.key not in ('name', 'quantity', 'unit')
    ) or pg_catalog.jsonb_typeof(candidate -> 'name') is distinct from 'string'
      or pg_catalog.char_length(pg_catalog.btrim(candidate ->> 'name')) not between 1 and 160
      or pg_catalog.jsonb_typeof(candidate -> 'quantity') is distinct from 'number'
      or pg_catalog.jsonb_typeof(candidate -> 'unit') is distinct from 'string'
      or pg_catalog.char_length(candidate ->> 'unit') > 40 then
      return false;
    end if;
    return (candidate ->> 'quantity')::numeric between 0 and 1000000000;
  end if;

  return false;
end;
$$;

create function recipe_household_private.apply_sync_change(
  target uuid, kind text, item uuid, op_id uuid, expected_revision bigint,
  action text, new_payload jsonb
)
returns table (status text, revision bigint, change_cursor bigint)
language plpgsql volatile security definer set search_path = ''
as $$
declare
  caller_id uuid := recipe_household_private.lock_for_member(target);
  prior public.recipe_household_changes%rowtype;
  current_record public.recipe_household_records%rowtype;
  current_revision bigint;
  next_revision bigint;
  next_cursor bigint;
  change_time timestamptz;
begin
  if item is null or op_id is null or expected_revision is null
    or expected_revision < 0 or kind is null or kind not in ('recipe', 'pantry_item')
    or action is null or action not in ('put', 'delete') then
    raise exception using errcode = '22023', message = 'Invalid sync operation';
  end if;
  if (action = 'delete' and (new_payload is not null or expected_revision = 0))
    or (action = 'put' and not recipe_household_private.validate_sync_payload(kind, new_payload)) then
    raise exception using errcode = '22023', message = 'Invalid sync payload';
  end if;

  -- The household membership helper locks this household before any reads.
  -- The record and journal commit together; later writes cannot publish a
  -- greater cursor while this write is still uncommitted.
  select c.* into prior from public.recipe_household_changes c
    where c.household_id = target and c.changed_by = caller_id and c.operation_id = op_id;
  if found then
    if prior.record_kind <> kind or prior.record_id <> item
      or prior.revision - 1 <> expected_revision or prior.operation <> action
      or prior.payload is distinct from new_payload then
      raise exception using errcode = '22023', message = 'Operation ID was already used';
    end if;
    return query select 'replayed'::text, prior.revision, prior.change_cursor;
    return;
  end if;

  select r.* into current_record from public.recipe_household_records r
    where r.household_id = target and r.record_kind = kind and r.record_id = item;
  current_revision := coalesce(current_record.revision, 0);
  if current_revision <> expected_revision
    or (action = 'delete' and current_record.deleted) then
    return query select 'conflict'::text, current_revision,
      coalesce(current_record.change_cursor, 0);
    return;
  end if;

  next_revision := current_revision + 1;
  select coalesce(max(c.change_cursor), 0) + 1 into next_cursor
    from public.recipe_household_changes c where c.household_id = target;
  change_time := pg_catalog.clock_timestamp();

  insert into public.recipe_household_records (
    household_id, record_kind, record_id, revision, change_cursor,
    payload, deleted, changed_by, changed_at
  ) values (
    target, kind, item, next_revision, next_cursor,
    new_payload, action = 'delete', caller_id, change_time
  )
  on conflict (household_id, record_kind, record_id) do update
    set revision = excluded.revision, change_cursor = excluded.change_cursor,
        payload = excluded.payload, deleted = excluded.deleted,
        changed_by = excluded.changed_by, changed_at = excluded.changed_at;

  insert into public.recipe_household_changes (
    household_id, change_cursor, record_kind, record_id, revision,
    operation, payload, changed_by, changed_at, operation_id
  ) values (
    target, next_cursor, kind, item, next_revision,
    action, new_payload, caller_id, change_time, op_id
  );
  return query select 'applied'::text, next_revision, next_cursor;
end;
$$;

revoke all on function recipe_household_private.validate_sync_payload(text, jsonb),
  recipe_household_private.apply_sync_change(uuid, text, uuid, uuid, bigint, text, jsonb)
  from public, anon, authenticated;
grant execute on function
  recipe_household_private.apply_sync_change(uuid, text, uuid, uuid, bigint, text, jsonb)
  to authenticated;

create function public.recipe_apply_household_change(
  target uuid, kind text, item uuid, op_id uuid, expected_revision bigint,
  action text, new_payload jsonb
)
returns table (status text, revision bigint, change_cursor bigint)
language sql security invoker set search_path = ''
as $$
  select * from recipe_household_private.apply_sync_change(
    target, kind, item, op_id, expected_revision, action, new_payload
  );
$$;

revoke all on function
  public.recipe_apply_household_change(uuid, text, uuid, uuid, bigint, text, jsonb)
  from public, anon, authenticated;
grant execute on function
  public.recipe_apply_household_change(uuid, text, uuid, uuid, bigint, text, jsonb)
  to authenticated;

commit;
