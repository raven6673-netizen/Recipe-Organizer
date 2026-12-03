#!/usr/bin/env bash
# CI against the disposable container. No live Supabase credentials.
set -euo pipefail

psql_ci() {
  docker exec -i "$POSTGRES_CONTAINER" psql -U postgres -d postgres \
    -XqAt -v ON_ERROR_STOP=1 "$@"
}

issuer='20000000-0000-4000-a000-000000000001'
first='20000000-0000-4000-a000-000000000002'
second='20000000-0000-4000-a000-000000000003'
code="$(psql_ci -v issuer="$issuer" -v first="$first" -v second="$second" <<'SQL'
insert into auth.users (id) values (:'issuer'), (:'first'), (:'second');
set role authenticated;
select set_config('request.jwt.claim.sub', :'issuer', false) as actor \gset
select public.recipe_create_household('Concurrent invite fixture') as household_id \gset
select code from public.recipe_issue_household_invite(:'household_id');
SQL
)"
[[ "$code" =~ ^[0-9a-f]{64}$ ]]

scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT

redeem() {
  psql_ci -v identity="$1" -v invite_code="$code" <<'SQL'
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', :'identity', true) as actor \gset
select public.recipe_accept_household_invite(:'invite_code');
-- Hold the winning transaction open long enough for the other caller to contend.
select pg_sleep(2);
commit;
SQL
}

redeem "$first" >"$scratch/first.out" 2>"$scratch/first.err" &
pid_first=$!
redeem "$second" >"$scratch/second.out" 2>"$scratch/second.err" &
pid_second=$!
winners=0
for pid in "$pid_first" "$pid_second"; do
  if wait "$pid"; then winners=$((winners + 1)); fi
done
if [[ "$winners" != 1 ]] ||
   ! grep -q 'Invite not available' "$scratch/first.err" "$scratch/second.err"; then
  echo "Expected one successful redemption and one already-used denial" >&2
  exit 1
fi
members="$(psql_ci <<'SQL'
select count(*) from public.recipe_household_members;
SQL
)"
[[ "$members" == 2 ]]
echo "Exactly one concurrent redemption succeeded."
