begin;

create schema recipe_household_private;
revoke all on schema recipe_household_private from public, anon, authenticated;
grant usage on schema recipe_household_private to authenticated;

create table public.recipe_households (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  name text not null check (
    pg_catalog.char_length(name) between 1 and 60
    and name = pg_catalog.btrim(name)
    and name !~ '[[:cntrl:]]'
  ),
  created_at timestamptz not null default pg_catalog.now()
);

create table public.recipe_household_members (
  household_id uuid not null references public.recipe_households(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  joined_at timestamptz not null default pg_catalog.now(),
  primary key (household_id, user_id)
);

create index recipe_household_members_by_user
  on public.recipe_household_members (user_id, household_id);

create table recipe_household_private.invites (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  household_id uuid not null references public.recipe_households(id) on delete cascade,
  issued_by uuid not null references auth.users(id) on delete cascade,
  token_hash bytea not null unique,
  expires_at timestamptz not null,
  consumed_at timestamptz,
  revoked_at timestamptz
);
create index recipe_household_invites_by_household
  on recipe_household_private.invites (household_id, issued_by);

alter table public.recipe_households enable row level security;
alter table public.recipe_household_members enable row level security;
alter table recipe_household_private.invites enable row level security;
revoke all on table public.recipe_households, public.recipe_household_members,
  recipe_household_private.invites from public, anon, authenticated;
grant select on public.recipe_households, public.recipe_household_members to authenticated;

-- Permanent users only, even if the project later turns on anonymous Auth.
create function recipe_household_private.actor()
returns uuid
language sql stable security definer set search_path = ''
as $$
  select u.id from auth.users u
  where u.id = (select auth.uid()) and u.is_anonymous is false;
$$;

-- Access checks use only the authenticated actor. The policy helper is outside
-- PostgREST's exposed schemas and avoids recursive membership policies.
create function recipe_household_private.visible_households()
returns setof uuid
language sql stable security definer set search_path = ''
as $$
  select m.household_id from public.recipe_household_members m
  where m.user_id = (select recipe_household_private.actor());
$$;

create policy recipe_households_member_select on public.recipe_households
  for select to authenticated
  using (id in (select recipe_household_private.visible_households()));
create policy recipe_household_members_member_select on public.recipe_household_members
  for select to authenticated
  using (household_id in (select recipe_household_private.visible_households()));

-- Membership changes and invitation consumption all take the same household
-- lock, then recheck authorization. Do not use an earlier policy read to write.
create function recipe_household_private.lock_for_member(target uuid)
returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare
  caller_id uuid := recipe_household_private.actor();
begin
  if caller_id is null then
    raise exception using errcode = '42501', message = 'Sign-in required';
  end if;
  -- Avoid locking an unrelated household even briefly.
  if not exists (
    select 1 from public.recipe_household_members m
    where m.household_id = target and m.user_id = caller_id
  ) then
    raise exception using errcode = '42501', message = 'Household not available';
  end if;
  perform 1 from public.recipe_households h where h.id = target for update;
  if not found or not exists (
    select 1 from public.recipe_household_members m
    where m.household_id = target and m.user_id = caller_id
  ) then
    raise exception using errcode = '42501', message = 'Household not available';
  end if;
  return caller_id;
end;
$$;

create function recipe_household_private.create_household(household_name text)
returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare
  caller_id uuid := recipe_household_private.actor();
  created_id uuid;
begin
  if caller_id is null then
    raise exception using errcode = '42501', message = 'Sign-in required';
  end if;
  insert into public.recipe_households (name)
    values (pg_catalog.btrim(household_name)) returning id into created_id;
  insert into public.recipe_household_members (household_id, user_id)
    values (created_id, caller_id);
  return created_id;
end;
$$;

create function recipe_household_private.rename_household(target uuid, household_name text)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  perform recipe_household_private.lock_for_member(target);
  update public.recipe_households h
    set name = pg_catalog.btrim(household_name) where h.id = target;
end;
$$;

create function recipe_household_private.issue_invite(target uuid)
returns table (invite_id uuid, code text, expires_at timestamptz)
language plpgsql volatile security definer set search_path = ''
as $$
declare
  caller_id uuid := recipe_household_private.lock_for_member(target);
  secret_code text := pg_catalog.replace(pg_catalog.gen_random_uuid()::text ||
    pg_catalog.gen_random_uuid()::text, '-', '');
  deadline timestamptz := pg_catalog.clock_timestamp() + interval '24 hours';
  new_id uuid;
begin
  if (select count(*) from recipe_household_private.invites i
      where i.household_id = target and i.consumed_at is null
        and i.revoked_at is null and i.expires_at > pg_catalog.clock_timestamp()) >= 10 then
    raise exception using errcode = '22023', message = 'Too many pending invites';
  end if;
  insert into recipe_household_private.invites (household_id, issued_by, token_hash, expires_at)
    values (target, caller_id, pg_catalog.sha256(pg_catalog.convert_to(secret_code, 'UTF8')), deadline)
    returning id into new_id;
  return query select new_id, secret_code, deadline;
end;
$$;

create function recipe_household_private.revoke_invite(target uuid, target_invite uuid)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  perform recipe_household_private.lock_for_member(target);
  update recipe_household_private.invites i set revoked_at = pg_catalog.clock_timestamp()
    where i.id = target_invite and i.household_id = target
      and i.consumed_at is null and i.revoked_at is null;
end;
$$;

create function recipe_household_private.accept_invite(invite_code text)
returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare
  caller_id uuid := recipe_household_private.actor();
  fingerprint bytea;
  target uuid;
  eligible_id uuid;
begin
  if caller_id is null then
    raise exception using errcode = '42501', message = 'Sign-in required';
  end if;
  if invite_code is null or pg_catalog.octet_length(invite_code) <> 64
     or invite_code !~ '^[0-9a-f]{64}$' then
    raise exception using errcode = '22023', message = 'Invite not available';
  end if;
  fingerprint := pg_catalog.sha256(pg_catalog.convert_to(invite_code, 'UTF8'));
  select i.household_id into target from recipe_household_private.invites i
    where i.token_hash = fingerprint;
  if target is null then
    raise exception using errcode = '22023', message = 'Invite not available';
  end if;
  perform 1 from public.recipe_households h where h.id = target for update;
  if not found then
    raise exception using errcode = '22023', message = 'Invite not available';
  end if;
  select i.id into eligible_id from recipe_household_private.invites i
    where i.household_id = target and i.token_hash = fingerprint
      and i.consumed_at is null and i.revoked_at is null
      and i.expires_at > pg_catalog.clock_timestamp()
      and exists (
        select 1 from public.recipe_household_members m
        where m.household_id = target and m.user_id = i.issued_by
      );
  if eligible_id is null then
    raise exception using errcode = '22023', message = 'Invite not available';
  end if;
  -- Existing members do not burn an active invite. After a successful join,
  -- the token stays spent even if that member leaves.
  if not exists (
    select 1 from public.recipe_household_members m
    where m.household_id = target and m.user_id = caller_id
  ) then
    insert into public.recipe_household_members (household_id, user_id)
      values (target, caller_id);
    update recipe_household_private.invites
      set consumed_at = pg_catalog.clock_timestamp() where id = eligible_id;
  end if;
  return target;
end;
$$;

create function recipe_household_private.leave_household(target uuid)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  caller_id uuid := recipe_household_private.lock_for_member(target);
begin
  if not exists (
    select 1 from public.recipe_household_members m
    where m.household_id = target and m.user_id <> caller_id
  ) then
    raise exception using errcode = '22023', message = 'The last member cannot leave';
  end if;
  update recipe_household_private.invites i set revoked_at = pg_catalog.clock_timestamp()
    where i.household_id = target and i.issued_by = caller_id
      and i.consumed_at is null and i.revoked_at is null;
  delete from public.recipe_household_members m
    where m.household_id = target and m.user_id = caller_id;
end;
$$;

revoke all on all functions in schema recipe_household_private
  from public, anon, authenticated;
grant execute on function recipe_household_private.visible_households(),
  recipe_household_private.create_household(text),
  recipe_household_private.rename_household(uuid, text),
  recipe_household_private.issue_invite(uuid),
  recipe_household_private.revoke_invite(uuid, uuid),
  recipe_household_private.accept_invite(text),
  recipe_household_private.leave_household(uuid)
  to authenticated;

-- Expose only invoker entry points via PostgREST. Never expose the private schema.
create function public.recipe_create_household(household_name text)
returns uuid language sql security invoker set search_path = ''
as $$ select recipe_household_private.create_household(household_name); $$;

create function public.recipe_rename_household(target uuid, household_name text)
returns void language sql security invoker set search_path = ''
as $$ select recipe_household_private.rename_household(target, household_name); $$;

create function public.recipe_issue_household_invite(target uuid)
returns table (invite_id uuid, code text, expires_at timestamptz)
language sql security invoker set search_path = ''
as $$ select * from recipe_household_private.issue_invite(target); $$;

create function public.recipe_revoke_household_invite(target uuid, target_invite uuid)
returns void language sql security invoker set search_path = ''
as $$ select recipe_household_private.revoke_invite(target, target_invite); $$;

create function public.recipe_accept_household_invite(invite_code text)
returns uuid language sql security invoker set search_path = ''
as $$ select recipe_household_private.accept_invite(invite_code); $$;

create function public.recipe_leave_household(target uuid)
returns void language sql security invoker set search_path = ''
as $$ select recipe_household_private.leave_household(target); $$;

revoke all on function public.recipe_create_household(text),
  public.recipe_rename_household(uuid, text), public.recipe_issue_household_invite(uuid),
  public.recipe_revoke_household_invite(uuid, uuid), public.recipe_accept_household_invite(text),
  public.recipe_leave_household(uuid) from public, anon, authenticated;
grant execute on function public.recipe_create_household(text),
  public.recipe_rename_household(uuid, text), public.recipe_issue_household_invite(uuid),
  public.recipe_revoke_household_invite(uuid, uuid), public.recipe_accept_household_invite(text),
  public.recipe_leave_household(uuid) to authenticated;

commit;
