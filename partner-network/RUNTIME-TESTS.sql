-- Partner Network runtime tests.
-- Run ONLY in the isolated test project (sarkarisewa-partner-test), never in production.
-- Everything runs inside one DO block with synthetic users/leads and ends by raising an
-- exception on purpose, so nothing is left behind. Success is an error whose message
-- starts with "ALL_PASSED". Any message starting with "FAIL" names the failing check.

do $test$
declare
  a uuid := '00000000-0000-4000-8000-0000000000a1';
  b uuid := '00000000-0000-4000-8000-0000000000b2';
  c uuid := '00000000-0000-4000-8000-0000000000c3';
  ca text; cb text; cc text;
  v_log text := '';
  v_n integer; v_txt text; v_json jsonb; v_lead uuid; v_asg uuid; v_note uuid; v_ok boolean; i integer;
begin
  ca := jsonb_build_object('sub',a::text,'email','partner-a@test.invalid','role','authenticated')::text;
  cb := jsonb_build_object('sub',b::text,'email','partner-b@test.invalid','role','authenticated')::text;
  cc := jsonb_build_object('sub',c::text,'email','admin-c@test.invalid','role','authenticated')::text;

  insert into auth.users (id, email, aud, role, instance_id) values
    (a,'partner-a@test.invalid','authenticated','authenticated','00000000-0000-0000-0000-000000000000'),
    (b,'partner-b@test.invalid','authenticated','authenticated','00000000-0000-0000-0000-000000000000'),
    (c,'admin-c@test.invalid','authenticated','authenticated','00000000-0000-0000-0000-000000000000');

  -- S1 registration: two partners in different districts, 10 free leads each
  perform set_config('request.jwt.claims', ca, true); execute 'set local role authenticated';
  v_txt := public.partner_complete_registration('csc_vle','Test Centre A','Owner A','9876543210','Maharashtra','Nagpur','govt_form_assistance');
  execute 'reset role';
  if v_txt is distinct from 'pending' then raise exception 'FAIL S1a: expected pending, got %', v_txt; end if;
  perform set_config('request.jwt.claims', cb, true); execute 'set local role authenticated';
  v_txt := public.partner_complete_registration('cyber_cafe','Test Cafe B','Owner B','9876543211','Maharashtra','Pune','govt_form_assistance');
  execute 'reset role';
  select count(*) into v_n from partner_network.partner_entitlements
   where partner_id in (a,b) and free_leads_granted = 10 and free_leads_used = 0;
  if v_n <> 2 then raise exception 'FAIL S1b: each partner must start with 10 free leads (got % rows)', v_n; end if;
  v_log := v_log || 'S1 ok; ';

  -- S2 pending partner cannot open the dashboard
  perform set_config('request.jwt.claims', ca, true); execute 'set local role authenticated';
  v_ok := false;
  begin perform public.partner_get_dashboard_data(); exception when others then v_ok := true; end;
  execute 'reset role';
  if not v_ok then raise exception 'FAIL S2: pending partner could read dashboard data'; end if;
  v_log := v_log || 'S2 ok; ';

  -- S3 admin authorization
  insert into partner_network.admin_memberships (user_id, admin_role) values (c, 'owner');
  perform set_config('request.jwt.claims', ca, true); execute 'set local role authenticated';
  v_ok := false;
  begin perform public.partner_admin_get_overview(); exception when others then v_ok := true; end;
  if not v_ok then raise exception 'FAIL S3a: non-admin read the admin overview'; end if;
  v_ok := false;
  begin perform public.partner_admin_review_partner(a, 'approve', 'self'); exception when others then v_ok := true; end;
  if not v_ok then raise exception 'FAIL S3b: partner approved themselves'; end if;
  v_ok := false;
  begin insert into partner_network.admin_memberships (user_id, admin_role) values (a, 'owner'); exception when others then v_ok := true; end;
  execute 'reset role';
  if not v_ok then raise exception 'FAIL S3c: partner could insert an admin membership'; end if;
  perform set_config('request.jwt.claims', cc, true); execute 'set local role authenticated';
  perform public.partner_admin_review_partner(a, 'approve', 'test');
  perform public.partner_admin_review_partner(b, 'approve', 'test');
  execute 'reset role';
  select count(*) into v_n from partner_network.partner_profiles
   where user_id in (a,b) and account_status='active' and verification_status='verified';
  if v_n <> 2 then raise exception 'FAIL S3d: admin approval did not activate both partners'; end if;
  v_log := v_log || 'S3 ok; ';

  -- S4 public intake is service-role only; anon cannot read private tables
  execute 'set local role anon';
  v_ok := false;
  begin perform public.partner_submit_customer_lead('/t','govt_form_assistance','Government form assistance','Maharashtra','Nagpur','Anon Cust','9000000099','x',true,'t1'); exception when others then v_ok := true; end;
  execute 'reset role';
  if not v_ok then raise exception 'FAIL S4a: anon can call the intake RPC directly'; end if;
  perform set_config('request.jwt.claims', ca, true); execute 'set local role authenticated';
  v_ok := false;
  begin perform public.partner_submit_customer_lead('/t','govt_form_assistance','Government form assistance','Maharashtra','Nagpur','Auth Cust','9000000098','x',true,'t1'); exception when others then v_ok := true; end;
  execute 'reset role';
  if not v_ok then raise exception 'FAIL S4b: a signed-in user can call the intake RPC directly'; end if;
  execute 'set local role anon';
  v_ok := false;
  begin perform 1 from partner_network.customer_leads limit 1; exception when others then v_ok := true; end;
  execute 'reset role';
  if not v_ok then raise exception 'FAIL S4c: anon can read partner_network tables'; end if;
  v_log := v_log || 'S4 ok; ';

  -- S5 first lead is routed exclusively to the Nagpur partner
  execute 'set local role service_role';
  v_lead := public.partner_submit_customer_lead('/test','govt_form_assistance','Government form assistance','Maharashtra','Nagpur','Test Customer 1','9000000001','needs help',true,'test-v1');
  execute 'reset role';
  if v_lead is null then raise exception 'FAIL S5a: lead was not created'; end if;
  select x.id into v_asg from partner_network.lead_assignments x where x.lead_id = v_lead and x.partner_id = a;
  if v_asg is null then raise exception 'FAIL S5b: lead was not assigned to the Nagpur partner'; end if;
  select count(*) into v_n from partner_network.lead_assignments where lead_id = v_lead;
  if v_n <> 1 then raise exception 'FAIL S5c: assignment is not exclusive (% rows)', v_n; end if;
  v_log := v_log || 'S5 ok; ';

  -- S6 data isolation and notifications
  perform set_config('request.jwt.claims', cb, true); execute 'set local role authenticated';
  select count(*) into v_n from partner_network.lead_assignments;
  if v_n <> 0 then raise exception 'FAIL S6a: partner B sees % foreign assignments', v_n; end if;
  select count(*) into v_n from partner_network.customer_leads;
  if v_n <> 0 then raise exception 'FAIL S6b: partner B sees % foreign leads', v_n; end if;
  select count(*) into v_n from partner_network.partner_profiles;
  if v_n <> 1 then raise exception 'FAIL S6c: partner B sees % profiles (only own expected)', v_n; end if;
  v_ok := false;
  begin perform 1 from partner_network.partner_notifications limit 1; exception when others then v_ok := true; end;
  if not v_ok then raise exception 'FAIL S6d: partner B can read the notifications table directly'; end if;
  v_json := public.partner_get_dashboard_data();
  if jsonb_array_length(v_json->'leads') <> 0 then raise exception 'FAIL S6e: partner B dashboard shows leads'; end if;
  v_json := public.partner_get_notifications(30);
  if (v_json->>'unread_count')::int <> 0 then raise exception 'FAIL S6f: partner B has notifications'; end if;
  execute 'reset role';

  perform set_config('request.jwt.claims', ca, true); execute 'set local role authenticated';
  v_json := public.partner_get_dashboard_data();
  if jsonb_array_length(v_json->'leads') <> 1 or (v_json->'leads'->0->>'customer_phone') <> '9000000001' then
    raise exception 'FAIL S6g: partner A dashboard does not show the assigned lead';
  end if;
  v_json := public.partner_get_notifications(30);
  if (v_json->>'unread_count')::int <> 1 then raise exception 'FAIL S6h: partner A should have 1 unread notification'; end if;
  v_note := (v_json->'notifications'->0->>'id')::uuid;
  execute 'reset role';

  perform set_config('request.jwt.claims', cb, true); execute 'set local role authenticated';
  v_json := public.partner_mark_notification_read(v_note);
  execute 'reset role';
  if (v_json->>'success')::boolean then raise exception 'FAIL S6i: partner B marked partner A notification as read'; end if;
  perform set_config('request.jwt.claims', ca, true); execute 'set local role authenticated';
  v_json := public.partner_mark_notification_read(v_note);
  execute 'reset role';
  if not (v_json->>'success')::boolean then raise exception 'FAIL S6j: partner A could not mark own notification read'; end if;
  v_log := v_log || 'S6 ok; ';

  -- S7 lead status workflow
  perform set_config('request.jwt.claims', ca, true); execute 'set local role authenticated';
  v_ok := false;
  begin perform public.partner_update_lead_status(v_asg, 'completed', null); exception when others then v_ok := true; end;
  if not v_ok then raise exception 'FAIL S7a: offered -> completed was allowed'; end if;
  perform public.partner_update_lead_status(v_asg, 'accepted', null);
  perform public.partner_update_lead_status(v_asg, 'in_progress', null);
  execute 'reset role';
  perform set_config('request.jwt.claims', cb, true); execute 'set local role authenticated';
  v_ok := false;
  begin perform public.partner_update_lead_status(v_asg, 'completed', null); exception when others then v_ok := true; end;
  execute 'reset role';
  if not v_ok then raise exception 'FAIL S7b: partner B updated partner A assignment'; end if;
  perform set_config('request.jwt.claims', ca, true); execute 'set local role authenticated';
  perform public.partner_update_lead_status(v_asg, 'completed', null);
  execute 'reset role';
  select count(*) into v_n from partner_network.lead_status_history where assignment_id = v_asg;
  if v_n <> 4 then raise exception 'FAIL S7c: expected 4 history rows, got %', v_n; end if;
  select lead_status into v_txt from partner_network.customer_leads where id = v_lead;
  if v_txt <> 'completed' then raise exception 'FAIL S7d: lead status is %, expected completed', v_txt; end if;
  v_log := v_log || 'S7 ok; ';

  -- S8 free-lead quota: A (Nagpur) takes 10 leads, the 11th stays new; Pune lead goes to B
  execute 'set local role service_role';
  for i in 2..10 loop
    perform public.partner_submit_customer_lead('/test','govt_form_assistance','Government form assistance','Maharashtra','Nagpur','Test Customer '||i,'90000000'||lpad(i::text,2,'0'),null,true,'test-v1');
  end loop;
  execute 'reset role';
  select free_leads_used into v_n from partner_network.partner_entitlements where partner_id = a;
  if v_n <> 10 then raise exception 'FAIL S8a: partner A used % free leads, expected 10', v_n; end if;
  execute 'set local role service_role';
  v_lead := public.partner_submit_customer_lead('/test','govt_form_assistance','Government form assistance','Maharashtra','Nagpur','Test Customer 11','9000000011',null,true,'test-v1');
  execute 'reset role';
  select lead_status into v_txt from partner_network.customer_leads where id = v_lead;
  if v_txt <> 'new' then raise exception 'FAIL S8b: 11th lead should stay new (quota exhausted), got %', v_txt; end if;
  select count(*) into v_n from partner_network.lead_assignments where partner_id = a;
  if v_n <> 10 then raise exception 'FAIL S8c: partner A has % assignments, expected 10', v_n; end if;
  perform set_config('request.jwt.claims', cc, true); execute 'set local role authenticated';
  v_json := public.partner_admin_retry_lead(v_lead);
  execute 'reset role';
  if (v_json->>'assigned')::boolean then raise exception 'FAIL S8d: admin retry assigned a lead with no eligible partner'; end if;
  execute 'set local role service_role';
  v_lead := public.partner_submit_customer_lead('/test','govt_form_assistance','Government form assistance','Maharashtra','Pune','Test Customer 12','9000000012',null,true,'test-v1');
  execute 'reset role';
  select count(*) into v_n from partner_network.lead_assignments where lead_id = v_lead and partner_id = b;
  if v_n <> 1 then raise exception 'FAIL S8e: Pune lead was not assigned to the Pune partner'; end if;
  v_log := v_log || 'S8 ok; ';

  -- S9 registration cannot overwrite an existing verified profile
  perform set_config('request.jwt.claims', ca, true); execute 'set local role authenticated';
  v_txt := public.partner_complete_registration('csc_vle','Hacked Name','Owner A','9876543210','Gujarat','Surat','pan_tax_gst');
  execute 'reset role';
  if v_txt <> 'active' then raise exception 'FAIL S9a: expected active status back, got %', v_txt; end if;
  select count(*) into v_n from partner_network.partner_profiles where user_id = a and district = 'Nagpur' and business_name = 'Test Centre A';
  if v_n <> 1 then raise exception 'FAIL S9b: existing profile was overwritten'; end if;
  select count(*) into v_n from partner_network.partner_services where partner_id = a;
  if v_n <> 1 then raise exception 'FAIL S9c: a service was added without admin approval (% services)', v_n; end if;
  select count(*) into v_n from partner_network.partner_service_areas where partner_id = a;
  if v_n <> 1 then raise exception 'FAIL S9d: an area was added without admin approval (% areas)', v_n; end if;
  v_log := v_log || 'S9 ok; ';

  -- S10 suspended partner cannot update leads; reactivation works
  perform set_config('request.jwt.claims', cc, true); execute 'set local role authenticated';
  perform public.partner_admin_review_partner(b, 'suspend', 'test');
  execute 'reset role';
  select x.id into v_asg from partner_network.lead_assignments x where x.partner_id = b limit 1;
  perform set_config('request.jwt.claims', cb, true); execute 'set local role authenticated';
  v_ok := false;
  begin perform public.partner_update_lead_status(v_asg, 'accepted', null); exception when others then v_ok := true; end;
  execute 'reset role';
  if not v_ok then raise exception 'FAIL S10a: suspended partner updated a lead'; end if;
  perform set_config('request.jwt.claims', cc, true); execute 'set local role authenticated';
  perform public.partner_admin_review_partner(b, 'reactivate', 'test');
  execute 'reset role';
  select count(*) into v_n from partner_network.partner_profiles where user_id = b and account_status = 'active';
  if v_n <> 1 then raise exception 'FAIL S10b: reactivation failed'; end if;
  v_log := v_log || 'S10 ok; ';

  -- S11 a routing failure must never lose the customer enquiry
  execute 'create function partner_network.zz_fail() returns trigger language plpgsql as $f$ begin raise exception ''boom''; end $f$';
  execute 'create trigger zz_fail before insert on partner_network.lead_assignments for each row execute function partner_network.zz_fail()';
  execute 'set local role service_role';
  v_lead := public.partner_submit_customer_lead('/test','govt_form_assistance','Government form assistance','Maharashtra','Pune','Test Customer 13','9000000013',null,true,'test-v1');
  execute 'reset role';
  select lead_status into v_txt from partner_network.customer_leads where id = v_lead;
  if v_txt is distinct from 'new' then raise exception 'FAIL S11: lead lost or mis-stated after a routing error (status %)', v_txt; end if;
  v_log := v_log || 'S11 ok; ';

  raise exception 'ALL_PASSED: %', v_log;
end
$test$;
