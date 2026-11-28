-- Partner Network safety fixes (apply to the isolated test project only until approved).
--
-- 1. partner_complete_registration() previously UPDATED an existing profile from the
--    caller's Auth user_metadata on every login. user_metadata is editable by the user,
--    so a verified partner could change state/district/service and silently add new
--    service areas, bypassing Admin verification. Registration now only CREATES a
--    profile when none exists; an existing profile is returned untouched.
-- 2. The AFTER INSERT routing trigger ran in the same transaction as the public enquiry
--    insert, so any routing/notification error rolled back the customer's enquiry.
--    Routing is now wrapped in a sub-transaction: on error the lead is kept as 'new'
--    (Admin can retry) and a warning is logged.

create or replace function public.partner_complete_registration(
  p_partner_type text,
  p_business_name text,
  p_owner_name text,
  p_phone text,
  p_state text,
  p_district text,
  p_service_code text
) returns text
language plpgsql
security invoker
set search_path = pg_catalog
as $$
declare
  v_user_id uuid := auth.uid();
  v_email text := lower(trim(coalesce(auth.jwt() ->> 'email', '')));
  v_phone text := regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g');
  v_service_name text;
  v_account_status text;
begin
  if v_user_id is null then
    raise exception 'Authentication required';
  end if;

  if v_email = ''
    or p_partner_type is null
    or p_partner_type not in ('csc_vle','existing_business','new_business','cyber_cafe','consultant','other')
    or length(trim(coalesce(p_business_name,''))) not between 2 and 120
    or length(trim(coalesce(p_owner_name,''))) not between 2 and 80
    or v_phone !~ '^[6-9][0-9]{9}$'
    or length(trim(coalesce(p_state,''))) not between 2 and 60
    or length(trim(coalesce(p_district,''))) not between 2 and 60 then
    raise exception 'Please provide valid partner profile details';
  end if;

  v_service_name := case p_service_code
    when 'govt_form_assistance' then 'Government form assistance'
    when 'pan_tax_gst' then 'PAN / Tax / GST services'
    when 'business_registration' then 'Business registration'
    when 'insurance_vehicle' then 'Insurance / Vehicle services'
    when 'digital_documentation' then 'Digital documentation'
    when 'multiple_services' then 'Multiple services'
    else null
  end;

  if v_service_name is null then
    raise exception 'Unsupported primary service';
  end if;

  -- Create only. If a profile already exists nothing is overwritten.
  insert into partner_network.partner_profiles (
    user_id, partner_type, business_name, owner_name, email, phone, state, district
  ) values (
    v_user_id, p_partner_type, trim(p_business_name), trim(p_owner_name),
    v_email, v_phone, trim(p_state), trim(p_district)
  )
  on conflict (user_id) do nothing
  returning account_status into v_account_status;

  if v_account_status is null then
    select p.account_status into v_account_status
    from partner_network.partner_profiles p
    where p.user_id = v_user_id;
    return v_account_status;
  end if;

  insert into partner_network.partner_services (partner_id, service_code, service_name)
  values (v_user_id, p_service_code, v_service_name)
  on conflict (partner_id, service_code) do nothing;

  insert into partner_network.partner_service_areas (partner_id, state, district)
  values (v_user_id, trim(p_state), trim(p_district))
  on conflict (partner_id, state, district) do nothing;

  return v_account_status;
end;
$$;

revoke all on function public.partner_complete_registration(text,text,text,text,text,text,text) from public, anon;
grant execute on function public.partner_complete_registration(text,text,text,text,text,text,text) to authenticated;
comment on function public.partner_complete_registration(text,text,text,text,text,text,text) is
  'Creates the signed-in partner profile and primary service/area once; an existing profile is never modified. Never activates or verifies the account.';

create or replace function partner_network.route_customer_lead_after_insert()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog
as $$
begin
  begin
    perform partner_network.route_new_customer_lead(new.id);
  exception when others then
    -- Never lose a consented customer enquiry because matching failed.
    -- The lead stays 'new' and can be retried by Admin.
    raise warning 'partner lead routing failed for lead %: %', new.id, sqlerrm;
  end;
  return new;
end;
$$;

revoke all on function partner_network.route_customer_lead_after_insert() from public, anon, authenticated, service_role;
