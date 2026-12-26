-- The rules that live in the database, tried on a real Postgres after every migration
-- has run. `make test-db` stops at the first one that does not hold.

reset client_min_messages;
create schema test;
create table test.held (rule text);

-- Runs a statement as one of the roles and says what happened. "authenticated" is
-- somebody signed in to the app, "anon" has only the key that ships inside it, and
-- "service_role" is the backend.
create function test.run(who text, statement text) returns text language plpgsql as $$
declare
  n bigint;
begin
  perform set_config(
    'request.jwt.claim.sub',
    case who when 'authenticated' then '00000000-0000-0000-0000-000000000001' else '' end,
    true
  );
  execute format('set local role %I', who);
  execute statement;
  get diagnostics n = row_count;
  reset role;
  return n || ' row(s)';
exception
  when insufficient_privilege or unique_violation or check_violation then
    return 'refused';
end $$;

create function test.holds(rule text, got text, want text) returns void language plpgsql as $$
begin
  if got is distinct from want then
    raise exception 'BROKEN: %. Got "%", expected "%".', rule, got, want;
  end if;
  insert into test.held values (rule);
end $$;

insert into auth.users (id) values
  ('00000000-0000-0000-0000-000000000001'),
  ('00000000-0000-0000-0000-000000000002');
insert into public.users (id) select id from auth.users on conflict do nothing;


-- F12. Nothing in the database is open to the app's own key.
do $$
declare
  who text;
  t   text;
  f   regprocedure;
begin
  foreach who in array array['anon', 'authenticated'] loop
    for t in select tablename from pg_tables where schemaname = 'public' loop
      perform test.holds(who || ' cannot read ' || t,
        test.run(who, format('select 1 from public.%I', t)), 'refused');
      perform test.holds(who || ' cannot change ' || t,
        test.run(who, format('delete from public.%I', t)), 'refused');
    end loop;
    for f in select oid from pg_proc where pronamespace = 'public'::regnamespace and prosecdef loop
      perform test.holds(who || ' cannot call ' || f,
        has_function_privilege(who, f, 'execute')::text, 'false');
    end loop;
  end loop;
end $$;


-- F4. One purchase adds its credits once, also after the account is gone.
do $$
declare
  me     uuid := '00000000-0000-0000-0000-000000000001';
  other  uuid := '00000000-0000-0000-0000-000000000002';
  pay    text := 'select public.grant_user_credits(%L, ''tx-1'', ''tm_credits_20_499'', 20, null, ''app_store'', now())';
  credit text := 'select credit_balance::text from public.users where id = $1';
  has    text;
begin
  perform test.run('service_role', format(pay, me));
  perform test.run('service_role', format(pay, me));
  execute credit into has using me;
  perform test.holds('the same purchase twice adds 20 once', has, '20');

  perform test.holds('one credit can be spent',
    (select public.consume_user_credit(me, 1))::text, 'true');
  perform test.holds('more than there is cannot',
    (select public.consume_user_credit(me, 20))::text, 'false');

  delete from auth.users where id = me;
  perform test.holds('the purchase outlives the account, without its owner',
    (select count(*)::text from public.credit_pack_purchases where user_id is null), '1');
  perform test.run('service_role', format(pay, other));
  execute credit into has using other;
  perform test.holds('and still cannot be used again', has, '0');

  insert into auth.users (id) values (me);
  insert into public.users (id) values (me) on conflict do nothing;
end $$;


-- F7. One request id makes one look. The statements are like the ones the backend sends
-- (api/services/generation_requests.py), which writes its own time into started_at.
do $$
declare
  me     uuid := '00000000-0000-0000-0000-000000000001';
  other  uuid := '00000000-0000-0000-0000-000000000002';
  claim  text := format('insert into public.generation_requests (user_id, client_request_id)
                         values (%L, ''r-1'') on conflict (user_id, client_request_id) do nothing', me);
  take   text := 'update public.generation_requests set started_at = now()
                  where client_request_id = ''r-1'' and started_at < now() - interval ''2 minutes''';
  look   text := 'insert into public.generations (user_id, result_image_path, client_request_id)
                  values (%L, ''look.png'', %L)';
begin
  perform test.holds('the first copy gets the claim', test.run('service_role', claim), '1 row(s)');
  perform test.holds('the second one does not', test.run('service_role', claim), '0 row(s)');
  perform test.holds('a fresh claim is not taken over', test.run('service_role', take), '0 row(s)');
  update public.generation_requests set started_at = now() - interval '3 minutes';
  perform test.holds('an old one is', test.run('service_role', take), '1 row(s)');

  perform test.holds('the look is saved', test.run('service_role', format(look, me, 'r-1')), '1 row(s)');
  perform test.holds('a second one for the same id is not',
    test.run('service_role', format(look, me, 'r-1')), 'refused');
  perform test.holds('somebody else may use the same id',
    test.run('service_role', format(look, other, 'r-1')), '1 row(s)');
end $$;


-- A selfie that is sent again replaces the first one, and only in the user's own folder.
do $$
declare
  photo  text := 'insert into storage.objects (bucket_id, name) values (''user_uploads'', %L)
                  on conflict (bucket_id, name) do update set name = excluded.name';
  mine   text := '00000000-0000-0000-0000-000000000001/selfie.jpg';
  theirs text := '00000000-0000-0000-0000-000000000002/selfie.jpg';
begin
  perform test.holds('a selfie can be uploaded', test.run('authenticated', format(photo, mine)), '1 row(s)');
  perform test.holds('and sent again', test.run('authenticated', format(photo, mine)), '1 row(s)');
  perform test.holds('not into the folder of somebody else',
    test.run('authenticated', format(photo, theirs)), 'refused');
  perform test.holds('and not without signing in', test.run('anon', format(photo, mine)), 'refused');
end $$;


-- A look in the library has its photo. A deleted one keeps none.
do $$
begin
  perform test.holds('a look in the library cannot lose its photo', test.run('service_role',
    'update public.generations set result_image_path = null'), 'refused');
  perform test.holds('a deleted one can', test.run('service_role',
    'update public.generations set deleted_at = now(), result_image_path = null'), '2 row(s)');
end $$;


-- The survey pays once.
do $$
declare
  me uuid := '00000000-0000-0000-0000-000000000001';
begin
  perform test.holds('the first survey pays',
    (select granted || ' ' || reason from public.grant_feedback_bonus(me, '{}', null, 10)), '10 granted');
  perform test.holds('the second does not',
    (select granted || ' ' || reason from public.grant_feedback_bonus(me, '{}', null, 10)), '0 already_submitted');
end $$;


do $$
begin
  raise notice '% rules hold', (select count(*) from test.held);
end $$;
