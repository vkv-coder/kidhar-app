-- Daily audit 2026-12-16: stf_admin_set_active() (the company admin's own
-- "Approve"/"Deactivate" action for staff awaiting approval) flips
-- stf_profiles.active, but never told the staff member they were approved -
-- they'd only find out by trying to log in again and no longer seeing the
-- "awaiting admin approval" message. Mirrors the exact gap already fixed on
-- this app's company-approval path (migration_company_approval_email.sql),
-- reusing the same shared telegram-notify relay's sendEmail action.
--
-- Scoped to the true pending->approved transition (p_active=true while the
-- row was previously inactive) so repeatedly toggling an already-active
-- staffer, or deactivating someone, never sends a stray "approved" email.
-- Push wasn't a viable channel here: a pending staff member is signed out
-- immediately on login (see auth.js login()) before the app ever registers
-- a push subscription, so push_endpoint is always null for anyone this
-- would need to reach. Email is available the same way the company-approval
-- email already gets it - a plain auth.users join, no schema change needed.

create or replace function stf_admin_set_active(p_profile_id uuid, p_active boolean)
returns void
language plpgsql security definer
set search_path = public
as $$
declare
  v_was_active boolean;
  v_name text;
  v_email text;
begin
  if not stf_is_admin() then raise exception 'Not authorized.'; end if;
  if not exists(select 1 from stf_profiles where id = p_profile_id and company_id = stf_my_company_id()) then
    raise exception 'Staff member not found in your company.';
  end if;

  select active, name into v_was_active, v_name from stf_profiles where id = p_profile_id;

  update stf_profiles set active = p_active where id = p_profile_id;

  if p_active and not v_was_active then
    select u.email::text into v_email from auth.users u where u.id = p_profile_id;
    if v_email is not null then
      perform net.http_post(
        url := 'https://telegram-notify.unigoods2026.workers.dev/',
        headers := '{"Content-Type":"application/json"}'::jsonb,
        body := jsonb_build_object(
          'action','sendEmail','to',v_email,'subject','You are approved on Kidhar',
          'html','<p>Good news - <b>'||coalesce(v_name,'you')||'</b> is now approved on Kidhar.</p><p>You can log in now and start checking in.</p>'
        )
      );
    end if;
  end if;
end;
$$;

revoke all on function stf_admin_set_active(uuid,boolean) from public;
grant execute on function stf_admin_set_active(uuid,boolean) to authenticated;
