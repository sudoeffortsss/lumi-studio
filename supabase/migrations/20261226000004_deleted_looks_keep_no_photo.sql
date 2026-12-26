-- Deleting a look now deletes its photos. The row stays, with the photo columns
-- empty, so the finished photo's path has to be allowed to be empty. A look that is
-- still in the library must have one.
--
-- Apply this before the backend that deletes the photos. Without it that backend
-- removes them and then cannot save the row.
alter table public.generations
  alter column result_image_path drop not null;

alter table public.generations
  add constraint generations_live_look_has_photo
  check (deleted_at is not null or result_image_path is not null);
