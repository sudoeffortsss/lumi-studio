#!/bin/bash
# The rules about money, with many connections at the same moment. rules.sql cannot try that,
# because it is one connection. `make test-db` runs this after it, both ways:
#
#   supabase/tests/at_once.sh             has to pass
#   supabase/tests/at_once.sh careless    first rewrites the three functions as "look, then
#                                         write", and has to fail. A check that cannot fail
#                                         proves nothing.
#
# psql finds the server through PGHOST, PGPORT and PGUSER. Run it from the top of the repository.
set -euo pipefail
export PGOPTIONS='-c client_min_messages=warning'
db=lumi_at_once
users=40    # accounts
copies=20   # of every request, all at the same moment
pack=20     # credits in the pack each account buys
looks=30    # asked for by one account, all at the same moment

ask() { psql -X -q -At -v ON_ERROR_STOP=1 -d "$db" -c "$1"; }
together() { tr '\n' '\0' | xargs -0 -P "$1" -I{} psql -X -q -At -d "$db" -c {}; } # a connection for each line

psql -X -q -d postgres -c "drop database if exists $db" -c "create database $db"
cat supabase/tests/platform.sql supabase/migrations/*.sql | psql -X -q -o /dev/null -v ON_ERROR_STOP=1 -d "$db"

if [ "${1:-}" = careless ]; then
  rewrite() { # <function> <text that stands there> <text to put there>
    ask "do \$do\$ declare f text; begin
      select pg_get_functiondef(oid) into strict f from pg_proc where proname = '$1';
      if position('$2' in f) = 0 then raise '$1 has no \"$2\"'; end if;
      execute replace(f, '$2', '$3');
    end \$do\$"
  }
  rewrite grant_feedback_bonus 'for update' ''
  ask 'alter table public.credit_pack_purchases drop constraint credit_pack_purchases_rc_transaction_id_key'
  rewrite grant_user_credits 'on conflict (rc_transaction_id) do nothing' ''
  rewrite grant_user_credits 'insert into public.credit_pack_purchases' \
    'if exists (select from public.credit_pack_purchases where rc_transaction_id = p_rc_transaction_id)
       then return 0; end if;
     insert into public.credit_pack_purchases'
  rewrite consume_user_credit 'and credit_balance >= p_count' ''
  rewrite consume_user_credit 'update public.users' \
    'if (select credit_balance from public.users where id = p_user_id) < p_count
       then return false; end if;
     update public.users'
fi

wrong=0
expect() { if [ "$2" = "$3" ]; then echo "ok     $1: $2"; else echo "WRONG  $1: $2, expected $3"; wrong=1; fi; }
ask "insert into auth.users (id) select gen_random_uuid() from generate_series(1, $users);
     insert into public.users (id) select id from auth.users on conflict do nothing"
ids=$(ask 'select id from public.users')

# Everybody sends the survey 20 times. It pays once.
said=$(for id in $ids; do for _ in $(seq $copies); do
  echo "select granted from public.grant_feedback_bonus('$id', '{}', null, 10)"
done; done | together $copies)
expect "rewards for $((users * copies)) surveys from $users accounts" "$(grep -c '^10$' <<< "$said" || true)" $users
expect "free looks per account, fewest and most" \
  "$(ask 'select min(feedback_bonus_gens), max(feedback_bonus_gens) from public.users')" '10|10'

# One purchase each, reported 20 times: by the app, by the store and by retries.
for id in $ids; do for _ in $(seq $copies); do
  echo "select public.grant_user_credits('$id', 'tx-$id', 'tm_credits_20_499', $pack, null, 'app_store', now())"
done; done | together $copies > /dev/null
expect "lines in the ledger for $((users * copies)) reports" "$(ask 'select count(*) from public.credit_pack_purchases')" $users
expect "credits per account, fewest and most" \
  "$(ask 'select min(credit_balance), max(credit_balance) from public.users')" "$pack|$pack"

# 30 looks, paid for from 20 credits.
one=$(head -1 <<< "$ids")
said=$(for _ in $(seq $looks); do echo "select public.consume_user_credit('$one', 1)"; done | together $looks)
expect "looks paid for, of $looks" "$(grep -c '^t$' <<< "$said" || true)" $pack
expect 'credits left' "$(ask "select credit_balance from public.users where id = '$one'")" 0

psql -X -q -d postgres -c "drop database $db"
exit $wrong
