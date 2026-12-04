begin;
set local plpgsql.check_asserts = on;
insert into auth.users (id, is_anonymous) values
  ('30000000-0000-4000-a000-000000000001', false),
  ('30000000-0000-4000-a000-000000000002', false),
  ('30000000-0000-4000-a000-000000000003', false),
  ('30000000-0000-4000-a000-000000000004', true);

do $test$
declare
  alice constant uuid := '30000000-0000-4000-a000-000000000001';
  bob constant uuid := '30000000-0000-4000-a000-000000000002';
  outsider constant uuid := '30000000-0000-4000-a000-000000000003';
  anonymous_user constant uuid := '30000000-0000-4000-a000-000000000004';
  saved_item constant uuid := '30000000-0000-4000-a000-000000000005';
  first_op constant uuid := '30000000-0000-4000-a000-000000000006';
  changed_op constant uuid := '30000000-0000-4000-a000-000000000007';
  removed_op constant uuid := '30000000-0000-4000-a000-000000000008';
  before_recipe constant jsonb := '{"title":"Sample toast","ingredients":["bread"],"steps":["Toast."]}';
  after_recipe constant jsonb := '{"title":"Sample crunch","ingredients":["bread"],"steps":["Toast."]}';
  pantry constant jsonb := '{"name":"Example product","quantity":2,"unit":"jars"}';
  home uuid;
  other_home uuid;
  code text;
  result record;
  old_payload jsonb;
begin
  execute 'set local role authenticated';
  perform pg_catalog.set_config('request.jwt.claim.sub', alice::text, true);
  home := public.recipe_create_household('Sync test home');
  select i.code into code from public.recipe_issue_household_invite(home) i;
  select * into result from public.recipe_apply_household_change(
    home, 'recipe', saved_item, first_op, 0, 'put', before_recipe
  );
  assert result.status = 'applied' and result.revision = 1 and result.change_cursor = 1;
  assert (select changed_by from public.recipe_household_records where household_id = home) = alice;

  perform pg_catalog.set_config('request.jwt.claim.sub', bob::text, true);
  assert not exists (select 1 from public.recipe_household_records where household_id = home);
  assert public.recipe_accept_household_invite(code) = home;
  assert (select payload from public.recipe_household_records where household_id = home) = before_recipe;
  select * into result from public.recipe_apply_household_change(
    home, 'recipe', saved_item, changed_op, 1, 'put', after_recipe
  );
  assert result.status = 'applied' and result.revision = 2 and result.change_cursor = 2;

  perform pg_catalog.set_config('request.jwt.claim.sub', alice::text, true);
  select * into result from public.recipe_apply_household_change(
    home, 'recipe', saved_item, pg_catalog.gen_random_uuid(), 1, 'put', before_recipe
  );
  assert result.status = 'conflict' and result.revision = 2 and result.change_cursor = 2;
  assert (select payload from public.recipe_household_records where household_id = home) = after_recipe;
  select * into result from public.recipe_apply_household_change(
    home, 'recipe', saved_item, first_op, 0, 'put', before_recipe
  );
  assert result.status = 'replayed' and result.revision = 1 and result.change_cursor = 1;
  assert (select count(*) from public.recipe_household_changes where household_id = home) = 2;
  begin
    perform public.recipe_apply_household_change(home, 'recipe', saved_item, first_op, 0, 'put', after_recipe);
    raise exception 'operation ID reused with different payload';
  exception when invalid_parameter_value then null;
  end;

  begin
    perform public.recipe_apply_household_change(home, 'recipe', saved_item, pg_catalog.gen_random_uuid(), 2,
      'put', after_recipe || '{"photo":"not supported"}'::jsonb);
    raise exception 'file field accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.recipe_apply_household_change(home, 'pantry_item', saved_item, pg_catalog.gen_random_uuid(), 0,
      'put', '{"name":"Example","quantity":"2","unit":"jar"}');
    raise exception 'invalid numeric shape accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    update public.recipe_household_records set revision = 10 where household_id = home;
    raise exception 'direct record mutation allowed';
  exception when insufficient_privilege then null;
  end;
  begin
    delete from public.recipe_household_changes where household_id = home;
    raise exception 'direct history deletion allowed';
  exception when insufficient_privilege then null;
  end;

  select * into result from public.recipe_apply_household_change(
    home, 'recipe', saved_item, removed_op, 2, 'delete', null
  );
  assert result.status = 'applied' and result.revision = 3 and result.change_cursor = 3;
  assert (select deleted and payload is null from public.recipe_household_records where household_id = home);
  select payload into old_payload from public.recipe_household_changes
    where household_id = home and revision = 2;
  assert old_payload = after_recipe;
  select * into result from public.recipe_apply_household_change(
    home, 'recipe', saved_item, pg_catalog.gen_random_uuid(), 3, 'put', old_payload
  );
  assert result.status = 'applied' and result.revision = 4;
  assert (select array_agg(change_cursor order by change_cursor)
    from public.recipe_household_changes where household_id = home and change_cursor > 1)
    = array[2,3,4]::bigint[];

  perform pg_catalog.set_config('request.jwt.claim.sub', outsider::text, true);
  other_home := public.recipe_create_household('Unrelated sync home');
  select * into result from public.recipe_apply_household_change(
    other_home, 'pantry_item', saved_item, first_op, 0, 'put', pantry
  );
  assert result.status = 'applied' and result.change_cursor = 1,
    'cursor in another household must be independent';
  assert (select count(*) from public.recipe_household_records) = 1;
  assert (select count(*) from public.recipe_household_changes) = 1;
  begin
    perform public.recipe_apply_household_change(home, 'recipe', saved_item,
      pg_catalog.gen_random_uuid(), 4, 'put', before_recipe);
    raise exception 'outsider can update known record';
  exception when insufficient_privilege then null;
  end;
  perform pg_catalog.set_config('request.jwt.claim.sub', anonymous_user::text, true);
  assert not exists (select 1 from public.recipe_household_records);
  assert not exists (select 1 from public.recipe_household_changes);
  begin
    perform public.recipe_apply_household_change(home, 'recipe', saved_item,
      pg_catalog.gen_random_uuid(), 4, 'put', before_recipe);
    raise exception 'anonymous Auth user can write records';
  exception when insufficient_privilege then null;
  end;
  execute 'set local role anon';
  begin
    perform 1 from public.recipe_household_changes;
    raise exception 'signed-out role can read household history';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.recipe_apply_household_change(home, 'recipe', saved_item,
      pg_catalog.gen_random_uuid(), 4, 'put', before_recipe);
    raise exception 'signed-out role can write records';
  exception when insufficient_privilege then null;
  end;
  execute 'reset role';
end;
$test$;

rollback;
