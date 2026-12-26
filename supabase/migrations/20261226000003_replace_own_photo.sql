-- The app uploads a selfie with "upsert". When the answer gets lost, it sends the photo
-- once more under the same name. Replacing a file needs a policy for update, and there
-- was none, so the second try was refused and the look failed.
create policy "user_uploads own folder update"
  on storage.objects for update to authenticated
  using (
    bucket_id = 'user_uploads'
    and auth.uid()::text = (storage.foldername(name))[1]
  )
  with check (
    bucket_id = 'user_uploads'
    and auth.uid()::text = (storage.foldername(name))[1]
  );
