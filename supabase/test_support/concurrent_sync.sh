#!/usr/bin/env bash
set -euo pipefail

psql_ci() {
  docker exec -i "$POSTGRES_CONTAINER" psql -U postgres -d postgres \
    -XqAt -v ON_ERROR_STOP=1 "$@"
}

alice='40000000-0000-4000-a000-000000000001'
bob='40000000-0000-4000-a000-000000000002'
record='40000000-0000-4000-a000-000000000003'
home="$(psql_ci -v alice="$alice" -v bob="$bob" -v item="$record" <<'SQL'
insert into auth.users (id) values (:'alice'), (:'bob');
set role authenticated;
select set_config('request.jwt.claim.sub', :'alice', false) as actor \gset
select public.recipe_create_household('Concurrent sync fixture') as household \gset
select code from public.recipe_issue_household_invite(:'household') \gset
select status from public.recipe_apply_household_change(
  :'household', 'pantry_item', :'item', gen_random_uuid(), 0, 'put',
  '{"name":"Sample jar","quantity":2,"unit":"jars"}'
) \gset
select set_config('request.jwt.claim.sub', :'bob', false) as actor \gset
select public.recipe_accept_household_invite(:'code');
SQL
)"
[[ "$home" =~ ^[0-9a-f-]{36}$ ]]

scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT

edit() {
  psql_ci -v identity="$1" -v quantity="$2" -v home="$home" -v item="$record" <<'SQL'
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', :'identity', true) as actor \gset
select status from public.recipe_apply_household_change(
  :'home', 'pantry_item', :'item', gen_random_uuid(), 1, 'put',
  jsonb_build_object('name', 'Sample jar', 'quantity', :'quantity'::numeric, 'unit', 'jars')
);
select pg_sleep(2);
commit;
SQL
}

edit "$alice" 3 >"$scratch/alice.out" &
p1=$!
edit "$bob" 4 >"$scratch/bob.out" &
p2=$!
wait "$p1"
wait "$p2"
[[ "$(grep -hx 'applied' "$scratch/"*.out | wc -l)" == 1 ]]
[[ "$(grep -hx 'conflict' "$scratch/"*.out | wc -l)" == 1 ]]
result="$(psql_ci -v home="$home" <<'SQL'
select array_agg(change_cursor order by change_cursor) from public.recipe_household_changes
where household_id = :'home';
SQL
)"
[[ "$result" == '{1,2}' ]]
echo "One concurrent edit applied, one conflicted, and the journal was not duplicated."
