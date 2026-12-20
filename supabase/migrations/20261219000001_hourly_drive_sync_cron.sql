-- Hourly automatic Google Drive catalog sync via pg_cron + pg_net.
-- Replace YOUR_PROJECT_REF and YOUR_CRON_SYNC_SECRET before running in Supabase SQL Editor.

create extension if not exists pg_cron;
create extension if not exists pg_net;

-- Remove existing schedule if re-running
select cron.unschedule('hourly-drive-catalog-sync')
where exists (
  select 1 from cron.job where jobname = 'hourly-drive-catalog-sync'
);

select cron.schedule(
  'hourly-drive-catalog-sync',
  '0 * * * *',
  $$
  select net.http_post(
    url := 'https://YOUR_PROJECT_REF.supabase.co/functions/v1/sync-drive-catalog',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-cron-secret', 'YOUR_CRON_SYNC_SECRET'
    ),
    body := '{"action":"sync"}'::jsonb
  );
  $$
);
