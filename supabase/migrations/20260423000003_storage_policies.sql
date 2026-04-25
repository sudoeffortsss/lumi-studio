-- storage_policies.sql
-- Row-level security for the two storage buckets. Clients upload their
-- own selfies to user_uploads/{user_id}/...; the backend writes after-
-- makeup images to generations/{user_id}/... via service_role (bypasses
-- RLS) and serves them back through 1-hr signed URLs (also service_role).
--
-- Without these policies, supabase.storage.upload() fails with
-- "new row violates row-level security policy (statusCode 403)".

-- ──────────────────────────────────────────────────────────
-- user_uploads — clients write + read their own folder only.
-- Path format enforced by Flutter: '{auth.uid}/{filename}'.
-- ──────────────────────────────────────────────────────────
create policy "user_uploads own folder insert"
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'user_uploads'
    and auth.uid()::text = (storage.foldername(name))[1]
  );

create policy "user_uploads own folder read"
  on storage.objects for select to authenticated
  using (
    bucket_id = 'user_uploads'
    and auth.uid()::text = (storage.foldername(name))[1]
  );

create policy "user_uploads own folder delete"
  on storage.objects for delete to authenticated
  using (
    bucket_id = 'user_uploads'
    and auth.uid()::text = (storage.foldername(name))[1]
  );

-- ──────────────────────────────────────────────────────────
-- generations — clients may read their own files (for refreshing
-- signed URLs that haven't expired yet). Writes and deletes happen
-- exclusively through the backend service role.
-- ──────────────────────────────────────────────────────────
create policy "generations own folder read"
  on storage.objects for select to authenticated
  using (
    bucket_id = 'generations'
    and auth.uid()::text = (storage.foldername(name))[1]
  );
