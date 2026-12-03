-- Executed in a disposable PostgreSQL database using synthetic identities.
begin;
set local plpgsql.check_asserts = on;
insert into auth.users (id, is_anonymous) values
  ('10000000-0000-4000-a000-000000000001', false),
  ('10000000-0000-4000-a000-000000000002', false),
  ('10000000-0000-4000-a000-000000000003', false),
  ('10000000-0000-4000-a000-000000000004', true);

do $test$
declare
  alice constant uuid := '10000000-0000-4000-a000-000000000001';
  bob constant uuid := '10000000-0000-4000-a000-000000000002';
  other_user constant uuid := '10000000-0000-4000-a000-000000000003';
  anonymous_session constant uuid := '10000000-0000-4000-a000-000000000004';
  family uuid;
  another uuid;
  first_code text;
  revoked_id uuid;
  revoked_code text;
  expired_id uuid;
  expired_code text;
  cancelled_when_leaving text;
begin
  execute 'set local role anon';
  begin
    perform public.recipe_create_household('Denied');
    raise exception 'anon can create households';
  exception when insufficient_privilege then null;
  end;
  begin
    perform id from public.recipe_households;
    raise exception 'anon can read households';
  exception when insufficient_privilege then null;
  end;

  execute 'set local role authenticated';
  perform pg_catalog.set_config('request.jwt.claim.sub', '', true);
  assert not exists (select 1 from public.recipe_households), 'missing JWT is denied';
  begin
    perform public.recipe_create_household('Denied');
    raise exception 'authenticated without identity can create a household';
  exception when insufficient_privilege then null;
  end;
  perform pg_catalog.set_config('request.jwt.claim.sub', anonymous_session::text, true);
  begin
    perform public.recipe_create_household('Denied');
    raise exception 'Supabase anonymous Auth user can create a household';
  exception when insufficient_privilege then null;
  end;

  perform pg_catalog.set_config('request.jwt.claim.sub', alice::text, true);
  family := public.recipe_create_household('  Sample kitchen  ');
  assert (select name from public.recipe_households where id = family) = 'Sample kitchen';
  assert (select count(*) from public.recipe_household_members) = 1;
  begin
    update public.recipe_households set name = 'Bypass' where id = family;
    raise exception 'member can bypass mutation API';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.recipe_household_members (household_id, user_id) values (family, bob);
    raise exception 'member can insert membership directly';
  exception when insufficient_privilege then null;
  end;
  begin
    delete from public.recipe_household_members where household_id = family;
    raise exception 'member can delete membership directly';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.recipe_leave_household(family);
    raise exception 'last member can leave';
  exception when invalid_parameter_value then null;
  end;
  select i.code into first_code from public.recipe_issue_household_invite(family) i;
  assert first_code ~ '^[0-9a-f]{64}$', 'unexpected code shape';
  assert public.recipe_accept_household_invite(first_code) = family,
    'existing member should not spend their own invite';
  begin
    perform token_hash from recipe_household_private.invites;
    raise exception 'member can read private invite hashes';
  exception when insufficient_privilege then null;
  end;

  perform pg_catalog.set_config('request.jwt.claim.sub', other_user::text, true);
  another := public.recipe_create_household('Unrelated kitchen');
  assert (select count(*) from public.recipe_households) = 1;
  assert not exists (select 1 from public.recipe_household_members where household_id = family);
  begin
    perform public.recipe_rename_household(family, 'Denied');
    raise exception 'outsider renamed household';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.recipe_issue_household_invite(family);
    raise exception 'outsider issued an invite';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.recipe_revoke_household_invite(family, pg_catalog.gen_random_uuid());
    raise exception 'outsider revoked an invite';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.recipe_leave_household(family);
    raise exception 'outsider called leave on another household';
  exception when insufficient_privilege then null;
  end;

  perform pg_catalog.set_config('request.jwt.claim.sub', anonymous_session::text, true);
  assert (select count(*) from public.recipe_households) = 0;
  begin
    perform public.recipe_accept_household_invite(first_code);
    raise exception 'Supabase anonymous Auth user redeemed a valid invite';
  exception when insufficient_privilege then null;
  end;

  perform pg_catalog.set_config('request.jwt.claim.sub', bob::text, true);
  assert (select count(*) from public.recipe_households) = 0;
  assert public.recipe_accept_household_invite(first_code) = family;
  assert (select count(*) from public.recipe_household_members where household_id = family) = 2;
  assert not exists (select 1 from public.recipe_households where id = another);
  perform public.recipe_rename_household(family, 'Renamed by second member');
  assert (select name from public.recipe_households where id = family) =
    'Renamed by second member', 'members have equal access';
  select i.invite_id, i.code into revoked_id, revoked_code
    from public.recipe_issue_household_invite(family) i;
  select i.invite_id, i.code into expired_id, expired_code
    from public.recipe_issue_household_invite(family) i;
  select i.code into cancelled_when_leaving
    from public.recipe_issue_household_invite(family) i;

  perform pg_catalog.set_config('request.jwt.claim.sub', alice::text, true);
  perform public.recipe_revoke_household_invite(family, revoked_id);
  -- Expiry fixture uses privileged access, never an app API.
  execute 'reset role';
  update recipe_household_private.invites set expires_at = pg_catalog.now() - interval '1 minute'
    where id = expired_id;
  execute 'set local role authenticated';

  perform pg_catalog.set_config('request.jwt.claim.sub', bob::text, true);
  perform public.recipe_leave_household(family);
  assert (select count(*) from public.recipe_households) = 0;
  assert (select count(*) from public.recipe_household_members) = 0;
  begin
    perform public.recipe_accept_household_invite(first_code);
    raise exception 'spent invite restored membership';
  exception when invalid_parameter_value then null;
  end;

  perform pg_catalog.set_config('request.jwt.claim.sub', other_user::text, true);
  begin
    perform public.recipe_accept_household_invite(first_code);
    raise exception 'used invite was reusable';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.recipe_accept_household_invite(revoked_code);
    raise exception 'revoked invite was accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.recipe_accept_household_invite(expired_code);
    raise exception 'expired invite was accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.recipe_accept_household_invite(cancelled_when_leaving);
    raise exception 'invite remained valid after issuer left';
  exception when invalid_parameter_value then null;
  end;
  assert (select count(*) from public.recipe_households) = 1;
  execute 'reset role';
  assert (select count(*) from public.recipe_households) = 2;
end;
$test$;

rollback;
